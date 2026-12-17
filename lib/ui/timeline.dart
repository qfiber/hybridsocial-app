import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/feed_db.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'post_card.dart';
import 'widgets.dart';

typedef PageLoader<T> = Future<ResultPage<T>> Function(String? maxId);

/// Names the place the posts below are read in (`home`, `public`,
/// `thread`), for the account's content filters. Without one, as on a profile
/// or in the bookmarks, nothing is filtered.
class FilterScope extends InheritedWidget {
  final String place;
  const FilterScope({super.key, required this.place, required super.child});
  static String? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<FilterScope>()?.place;
  @override
  bool updateShouldNotify(FilterScope old) => old.place != place;
}

/// How a [PagedList] keeps its rows in the local database: under [key],
/// with each row's id and JSON, parsed back with [decode].
class FeedStore<T> {
  final String key;
  final (String, Map<String, dynamic>)? Function(T item) encode;
  final T Function(Map<String, dynamic> json) decode;
  final String Function(T item) idOf;
  const FeedStore({required this.key, required this.encode, required this.decode, required this.idOf});
}

/// The rows of a run by one author that wait behind a "show more" button.
class FoldedRun {
  final String name;
  final ids = <String>[];
  FoldedRun(this.name);
}

/// [items] with the part of every author's run beyond the first [after] rows
/// replaced by one [FoldedRun], as on the web. Rows in [unfolded] stay: kept by
/// row and not by run, so a new row on top doesn't fold a run back up.
List<Object> foldRuns<T extends Object>(
  List<T> items, {
  required int after,
  required String Function(T) idOf,
  required ({String id, String name}) Function(T) authorOf,
  Set<String> unfolded = const {},
}) {
  if (after <= 0) return items;
  final rows = <Object>[];
  String? author;
  var length = 0;
  for (final item in items) {
    final by = authorOf(item);
    length = by.id == author ? length + 1 : 1;
    author = by.id;
    if (length <= after || unfolded.contains(idOf(item))) {
      rows.add(item);
      continue;
    }
    if (rows.last is! FoldedRun) rows.add(FoldedRun(by.name));
    (rows.last as FoldedRun).ids.add(idOf(item));
  }
  return rows;
}

/// Pull-to-refresh list that loads the next page near the end.
class PagedList<T extends Object> extends StatefulWidget {
  final PageLoader<T> load;
  final Widget Function(BuildContext, T item, void Function() remove) itemBuilder;
  final Widget? header;
  final void Function(List<T> items)? onLoaded;

  /// When set, the list starts from its stored copy at the stored scroll
  /// position, and newer rows wait behind a "new posts" button.
  final FeedStore<T>? store;

  /// Rows to show until the first page arrives, or instead of it without a
  /// connection.
  final List<T> initial;

  /// Shown when there is nothing at all (in place of the plain "empty").
  final Widget? empty;

  /// Tells rows apart, for those that arrive live.
  final String Function(T item)? idOf;

  /// After this many rows in a row by one author, the rest wait behind a
  /// button. 0 shows every row. Needs [idOf] and [authorOf].
  final int foldAfter;
  final ({String id, String name}) Function(T item)? authorOf;
  const PagedList({
    super.key,
    required this.load,
    required this.itemBuilder,
    this.header,
    this.onLoaded,
    this.store,
    this.initial = const [],
    this.empty,
    this.idOf,
    this.foldAfter = 0,
    this.authorOf,
  });

  @override
  State<PagedList<T>> createState() => PagedListState<T>();
}

class PagedListState<T extends Object> extends State<PagedList<T>> with WidgetsBindingObserver {
  final _items = <T>[];
  final _unfolded = <String>{};
  String? _next;
  bool _loading = false, _done = false;
  Object? _error;
  final _scroll = ScrollController();
  Timer? _saveTimer;

  /// Newer rows fetched while the reader is down the list.
  List<T> _pending = const [];

  /// True when [_pending] doesn't reach the stored rows (a gap), so taking
  /// them replaces the list instead of prepending.
  bool _pendingGap = false;

  FeedStore<T>? get _store => widget.store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 800) _more();
      if (_store != null) {
        _saveTimer?.cancel();
        _saveTimer = Timer(const Duration(milliseconds: 600), () => FeedDb.saveOffset(_store!.key, _scroll.offset));
      }
    });
    if (_restore()) return;
    _items.addAll(widget.initial);
    refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The OS may end the app from the background without dispose().
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) _save();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _save();
    _scroll.dispose();
    super.dispose();
  }

  /// Shows the stored copy, back at its scroll position, then looks for
  /// newer rows. False when there is nothing stored.
  bool _restore() {
    final st = _store;
    if (st == null) return false;
    final stored = FeedDb.load(st.key);
    if (stored == null || stored.items.isEmpty) return false;
    for (final j in stored.items) {
      try {
        _items.add(st.decode(j));
      } catch (_) {}
    }
    if (_items.isEmpty) return false;
    _next = stored.nextMaxId;
    _done = _next == null;
    _jumpTo(stored.offset);
    widget.onLoaded?.call(_items);
    _checkNew();
    return true;
  }

  /// Scrolls to [offset] once the list is laid out; rows below the fold are
  /// built lazily, so this may take a few frames to reach.
  void _jumpTo(double offset, [int tries = 8]) {
    if (offset <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(offset.clamp(0, max));
      if (offset > max && tries > 0) _jumpTo(offset, tries - 1);
    });
  }

  void _save() {
    final st = _store;
    if (st == null || _items.isEmpty) return;
    final rows = <(String, Map<String, dynamic>)>[];
    for (final it in _items) {
      final e = st.encode(it);
      if (e != null) rows.add(e);
    }
    FeedDb.save(st.key, rows, _next, _scroll.hasClients ? _scroll.offset : 0);
  }

  /// Fetches the newest page behind the stored rows. Rows already shown get
  /// their fresh counts; new ones wait for the reader (unless at the top).
  Future<void> _checkNew() async {
    final st = _store!;
    try {
      final page = await widget.load(null);
      if (!mounted || page.items.isEmpty) return;
      final index = {for (var i = 0; i < _items.length; i++) st.idOf(_items[i]): i};
      final fresh = <T>[];
      var overlap = false;
      for (final it in page.items) {
        final at = index[st.idOf(it)];
        if (at != null) {
          overlap = true;
          _items[at] = it;
        } else if (!overlap) {
          fresh.add(it);
        }
      }
      setState(() {
        _pending = fresh;
        _pendingGap = !overlap;
        if (!overlap) _pendingNext = page.nextMaxId;
      });
      final atTop = !_scroll.hasClients || _scroll.offset < 24;
      if (fresh.isNotEmpty && atTop) _takePending();
      _save();
    } on ApiException catch (e) {
      if (e.unauthorized && mounted) await context.read<AppState>().handleUnauthorized();
    } catch (_) {
      // Offline: the stored copy is what there is.
    }
  }

  String? _pendingNext;

  /// Live rows beyond [_livePending] were dropped, so taking them reloads.
  bool _overflow = false;
  static const _livePending = 30;

  /// Looks for newer rows, as when the live stream comes back after a gap.
  void checkNew() {
    if (_store != null && _items.isNotEmpty && !_loading) _checkNew();
  }

  /// A row that has just been made: on top when the reader is there, else it
  /// waits behind the "new posts" button.
  void addLive(T item) {
    final idOf = widget.idOf;
    if (idOf == null || (_items.isEmpty && _loading)) return;
    final id = idOf(item);
    if (_items.any((x) => idOf(x) == id) || _pending.any((x) => idOf(x) == id)) return;
    final atTop = !_scroll.hasClients || _scroll.offset < 24;
    setState(() {
      if (atTop && _pending.isEmpty) {
        _items.insert(0, item);
        if (_items.length == 1) _done = true;
      } else {
        if (_pending.length >= _livePending) _overflow = true;
        _pending = [item, ..._pending.take(_livePending - 1)];
      }
    });
    if (atTop) widget.onLoaded?.call(_items);
  }

  void removeLive(String id) {
    final idOf = widget.idOf;
    if (idOf == null) return;
    bool gone(T x) => idOf(x).split('@').first == id;
    if (!_items.any(gone) && !_pending.any(gone)) return;
    setState(() {
      _items.removeWhere(gone);
      _pending = [for (final x in _pending) if (!gone(x)) x];
    });
  }

  void _takePending() {
    if (_overflow) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
      refresh();
      return;
    }
    setState(() {
      if (_pendingGap) {
        _items
          ..clear()
          ..addAll(_pending);
        _next = _pendingNext;
        _done = _next == null;
      } else {
        _items.insertAll(0, _pending);
      }
      _pending = const [];
      _pendingGap = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    widget.onLoaded?.call(_items);
    _save();
  }

  void scrollToTop() {
    if (_pending.isNotEmpty) return _takePending();
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  Future<void> refresh() async {
    _next = null;
    _done = false;
    _pending = const [];
    _pendingGap = false;
    _overflow = false;
    await _fetch(reset: true);
  }

  Future<void> _more() async {
    if (_loading || _done || _error != null) return;
    await _fetch();
  }

  Future<void> _fetch({bool reset = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final before = _next;
      final page = await widget.load(reset ? null : _next);
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page.items);
        _next = page.nextMaxId;
        // An empty page, or a cursor that doesn't move, is the end too.
        _done = page.nextMaxId == null || page.items.isEmpty || (!reset && page.nextMaxId == before);
      });
      widget.onLoaded?.call(_items);
      _save();
    } on ApiException catch (e) {
      if (e.unauthorized && mounted) {
        final ok = await context.read<AppState>().handleUnauthorized();
        if (ok && mounted) return _fetch(reset: reset);
        if (mounted && !context.read<AppState>().guest) toast(context, S.of(context)('sessionExpired'));
      }
      if (mounted) setState(() => _error = e);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final head = widget.header;
    final extra = head == null ? 0 : 1;
    Widget body;
    if (_items.isEmpty && _loading) {
      body = ListView(controller: _scroll, children: [if (head != null) head, const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))]);
    } else if (_items.isEmpty && _error != null) {
      body = ListView(controller: _scroll, children: [if (head != null) head, Notice(icon: Icons.cloud_off, text: '${s('error')}\n$_error', onRetry: refresh)]);
    } else if (_items.isEmpty) {
      body = ListView(controller: _scroll, children: [if (head != null) head, widget.empty ?? Notice(icon: Icons.inbox_outlined, text: s('empty'))]);
    } else {
      final idOf = widget.idOf, authorOf = widget.authorOf;
      final rows = idOf == null || authorOf == null ? _items : foldRuns(_items, after: widget.foldAfter, idOf: idOf, authorOf: authorOf, unfolded: _unfolded);
      body = ListView.builder(
        controller: _scroll,
        // Build a screen or so ahead, so posts are ready before they show.
        scrollCacheExtent: const ScrollCacheExtent.pixels(1500),
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: rows.length + extra + 1,
        itemBuilder: (c, i) {
          if (head != null && i == 0) return head;
          final idx = i - extra;
          if (idx == rows.length) {
            if (_error != null) return Notice(icon: Icons.cloud_off, text: s('error'), onRetry: _next == null ? refresh : _fetch);
            if (_done) return const SizedBox(height: 24);
            // The end of the list is on screen: a short list never scrolls,
            // so ask for the next page from here, not only from scrolling.
            WidgetsBinding.instance.addPostFrameCallback((_) => _more());
            return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
          }
          final row = rows[idx];
          if (row is FoldedRun) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Center(
                child: OutlinedButton(
                  onPressed: () => setState(() => _unfolded.addAll(row.ids)),
                  child: Text(morePostsFrom(s, row.ids.length, row.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
            );
          }
          final item = row as T;
          return widget.itemBuilder(c, item, () => setState(() => _items.remove(item)));
        },
      );
    }
    final list = RefreshIndicator(onRefresh: refresh, child: ContentWidth(child: body));
    if (_pending.isEmpty) return list;
    return Stack(children: [
      list,
      PositionedDirectional(
        top: 8,
        start: 0,
        end: 0,
        child: Center(
          child: FilledButton.icon(
            onPressed: _takePending,
            icon: const Icon(Icons.arrow_upward, size: 18),
            label: Text(_pendingGap ? s('newPosts') : '${s('newPosts')} (${_pending.length})'),
          ),
        ),
      ),
    ]);
  }
}

/// A timeline of posts.
class PostList extends StatelessWidget {
  final PageLoader<Post> load;
  final Widget? header;
  final GlobalKey<PagedListState<Post>>? listKey;

  /// Feed name to keep in the local database ('home', 'local' …), or null.
  final String? storeAs;

  /// The place for content filters; see [FilterScope].
  final String? place;
  final Widget? empty;

  /// See [PagedList.foldAfter].
  final int foldAfter;
  const PostList({super.key, required this.load, this.header, this.listKey, this.storeAs, this.place, this.empty, this.foldAfter = 0});

  static String idOf(Post p) => p.boostedBy == null ? p.id : '${p.id}@${p.boostedBy!.id}';

  @override
  Widget build(BuildContext context) => place == null ? _list(context) : FilterScope(place: place!, child: _list(context));

  Widget _list(BuildContext context) => PagedList<Post>(
        key: listKey,
        idOf: idOf,
        foldAfter: foldAfter,
        authorOf: (p) => (id: p.account.id, name: p.account.displayName ?? p.account.handle),
        empty: empty,
        load: load,
        header: header,
        store: storeAs == null
            ? null
            : FeedStore<Post>(
                key: '${context.read<AppState>().active!.key}|$storeAs',
                encode: (p) {
                  final j = p.toCache();
                  // The row's own id (a boost's wrapper), which max_id pages by.
                  return j == null ? null : ('${j['id'] ?? p.id}', j);
                },
                decode: Post.fromJson,
                idOf: idOf,
              ),
        itemBuilder: (c, p, remove) => PostCard(key: ValueKey(p.id), post: p, onDeleted: remove),
      );
}

/// A hashtag's posts, with follow and mute as on the web's tag page.
class TagScreen extends StatefulWidget {
  final String tag;
  const TagScreen({super.key, required this.tag});
  @override
  State<TagScreen> createState() => _TagScreenState();
}

class _TagScreenState extends State<TagScreen> {
  /// Null until the server answers: the buttons wait, to never say the
  /// opposite of what is.
  bool? _following, _muted;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().api.tagStatus(widget.tag).then((st) {
      if (!mounted) return;
      setState(() {
        _following = st.following;
        _muted = st.muted;
      });
    }, onError: (Object e) => debugPrint('tag status: $e'));
  }

  Future<void> _run(Future<void> Function() call, VoidCallback done) async {
    setState(() => _busy = true);
    try {
      await call();
      if (mounted) setState(done);
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final following = _following, muted = _muted;
    return Scaffold(
      appBar: AppBar(title: Text('#${widget.tag}')),
      body: PostList(
        place: 'public',
        load: (m) => api.hashtag(widget.tag, maxId: m),
        header: following == null || muted == null
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Wrap(spacing: 8, children: [
                  FilterChip(
                    selected: following,
                    avatar: following ? null : const Icon(Icons.add, size: 18),
                    label: Text(following ? s('followingChip') : s('follow')),
                    onSelected: _busy ? null : (on) => _run(() => api.followTag(widget.tag, on), () => _following = on),
                  ),
                  FilterChip(
                    selected: muted,
                    showCheckmark: false,
                    avatar: Icon(muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, size: 18),
                    label: Text(muted ? s('unmuteTag') : s('muteTag')),
                    onSelected: _busy ? null : (on) => _run(() => api.muteTag(widget.tag, on), () => _muted = on),
                  ),
                ]),
              ),
      ),
    );
  }
}

class BookmarksScreen extends StatelessWidget {
  const BookmarksScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context)('bookmarks'))),
      body: PostList(load: (m) => api.timeline('bookmarks', maxId: m)),
    );
  }
}
