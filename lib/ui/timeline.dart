import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderSliverMultiBoxAdaptor;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/feed_db.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'live_area.dart';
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

/// Keeps a page's tabs at the top while its card scrolls away, also from one
/// tab to the next.
class PinnedTabs {
  final _card = GlobalKey(), _bar = GlobalKey();
  double _at = 0;

  /// Where the next tab's list opens: the card stays as far away as it was.
  double start = 0;

  Widget card(Widget child) => KeyedSubtree(key: _card, child: child);

  /// The tabs, which stay as far sideways as they were moved.
  Widget bar(Widget child) => KeyedSubtree(key: _bar, child: child);

  Widget watch(Widget child) => NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.depth == 0 && n.metrics.axis == Axis.vertical) _at = n.metrics.pixels;
          return false;
        },
        child: child,
      );

  /// Call before another tab is shown.
  void turn() => _at = start = _at.clamp(0, _card.currentContext?.size?.height ?? 0);

  /// [card], then [tabs] that stay, over the page's background.
  static List<Widget> slivers(BuildContext context, Widget? card, Widget tabs) => [
        if (card != null) SliverToBoxAdapter(child: card),
        PinnedHeaderSliver(child: Material(color: Theme.of(context).scaffoldBackgroundColor, child: tabs)),
      ];

  /// As tall as the screen at least, so a short page can keep the card away.
  static Widget rest(Widget child) => SliverLayoutBuilder(
        builder: (_, c) => SliverToBoxAdapter(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.viewportMainAxisExtent),
            child: Align(alignment: Alignment.topCenter, heightFactor: 1, child: child),
          ),
        ),
      );
}

/// A tab that isn't a list of posts, under the same card and tabs.
class PinnedPage extends StatefulWidget {
  final Widget card, tabs, child;
  final double startAt;
  const PinnedPage({super.key, required this.card, required this.tabs, required this.startAt, required this.child});
  @override
  State<PinnedPage> createState() => _PinnedPageState();
}

class _PinnedPageState extends State<PinnedPage> {
  late final _scroll = ScrollController(initialScrollOffset: widget.startAt, keepScrollOffset: false);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [...PinnedTabs.slivers(context, widget.card, widget.tabs), PinnedTabs.rest(widget.child)],
      );
}

/// Pull-to-refresh list that loads the next page near the end.
class PagedList<T extends Object> extends StatefulWidget {
  final PageLoader<T> load;
  final Widget Function(BuildContext, T item, void Function() remove) itemBuilder;
  final Widget? header;

  /// Under [header], and at the top once that is scrolled away. Not for a
  /// list with a [store].
  final Widget? pinned;

  /// Where a list without a [store] opens.
  final double startAt;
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
    this.pinned,
    this.startAt = 0,
    this.onLoaded,
    this.store,
    this.initial = const [],
    this.empty,
    this.idOf,
    this.foldAfter = 0,
    this.authorOf,
  }) : assert(pinned == null || store == null);

  @override
  State<PagedList<T>> createState() => PagedListState<T>();
}

class PagedListState<T extends Object> extends State<PagedList<T>> with WidgetsBindingObserver {
  final _items = <T>[];
  final _unfolded = <String>{};
  String? _next;
  bool _loading = false, _done = false;
  Object? _error;
  late final ScrollController _scroll;
  Timer? _saveTimer, _liveTimer;

  /// The row the list was opened at, by [PagedList.idOf]. The rows above it
  /// grow upwards from there, so none of them is built before it is needed.
  /// Null: the list starts at its top, as usual.
  String? _anchor;
  static const _below = ValueKey('below');
  final _aboveList = GlobalKey(), _belowList = GlobalKey();

  /// What each row of those two lists shows; null for the rest (the header).
  List<String?> _aboveIds = const [], _belowIds = const [];

  /// Live rows that are about to be shown together.
  final _arriving = <T>[];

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
    final at = _restore();
    _scroll = ScrollController(initialScrollOffset: at ?? widget.startAt, keepScrollOffset: false);
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 800) _more();
      if (_store != null) {
        _saveTimer?.cancel();
        _saveTimer = Timer(const Duration(milliseconds: 600), () {
          final (id, at) = _place();
          FeedDb.savePlace(_store!.key, id, at);
        });
      }
    });
    if (at != null) return;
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
    _liveTimer?.cancel();
    _save();
    _scroll.dispose();
    super.dispose();
  }

  /// Shows the stored copy where the reader was, then looks for newer rows.
  /// Returns the offset to open at, or null when there is nothing stored.
  double? _restore() {
    final st = _store;
    if (st == null) return null;
    final stored = FeedDb.load(st.key);
    if (stored == null || stored.items.isEmpty) return null;
    for (final j in stored.items) {
      try {
        _items.add(st.decode(j));
      } catch (_) {}
    }
    if (_items.isEmpty) return null;
    _next = stored.nextMaxId;
    _done = _next == null;
    final found = stored.topId != null && _items.any((x) => st.idOf(x) == stored.topId);
    if (found) _anchor = stored.topId;
    widget.onLoaded?.call(_items);
    _checkNew();
    final at = found || stored.topId == null ? stored.offset : 0.0;
    _last = (_anchor, at);
    return at;
  }

  /// The row at the top of the screen and how much of it is scrolled away; no
  /// row, and the offset from the top of the list, while that is the header.
  /// Once the list is being taken down, the last place that was seen.
  (String?, double) _place() {
    final view = _scroll.hasClients ? _scroll.position.context.notificationContext?.findRenderObject() : null;
    if (view is! RenderBox || !view.attached) return _last;
    RenderBox? top;
    String? id;
    var y = double.negativeInfinity;
    for (final (list, ids) in [(_aboveList, _aboveIds), (_belowList, _belowIds)]) {
      final sliver = list.currentContext?.findRenderObject();
      if (sliver is! RenderSliverMultiBoxAdaptor) continue;
      for (var row = sliver.firstChild; row != null; row = sliver.childAfter(row)) {
        final at = row.localToGlobal(Offset.zero, ancestor: view).dy;
        // The last row that starts at or above the top edge.
        if (at > .5 || at <= y) continue;
        (top, y, id) = (row, at, ids.elementAtOrNull(sliver.indexOf(row)));
      }
    }
    if (top == null || id == null) return _last = (null, _scroll.position.extentBefore);
    return _last = (id.startsWith('fold ') ? id.substring(5) : id, -y);
  }

  (String?, double) _last = (null, 0);

  bool get _atTop => !_scroll.hasClients || _scroll.position.extentBefore < 24;

  /// Starts the list at its first row again.
  void _toTop() {
    _anchor = null;
    _last = (null, 0);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// [row] is going: the list then hangs on the one after it.
  void _unanchor(T row) {
    final idOf = widget.idOf;
    if (idOf == null || _anchor == null || idOf(row) != _anchor) return;
    final at = _items.indexOf(row);
    final next = at + 1 < _items.length ? _items[at + 1] : null;
    if (next == null) return _toTop();
    _anchor = idOf(next);
  }

  void _save() {
    final st = _store;
    if (st == null || _items.isEmpty) return;
    final (id, at) = _place();
    FeedDb.save(st.key, [for (final it in _items) ?st.encode(it)], _next, topId: id, offset: at);
  }

  /// Fetches the newest page behind the stored rows. Rows already shown get
  /// their fresh counts; new ones wait for the reader (unless at the top).
  Future<void> _checkNew() async {
    final idOf = _store?.idOf ?? widget.idOf!;
    try {
      final page = await widget.load(null);
      if (!mounted || page.items.isEmpty) return;
      final index = {for (var i = 0; i < _items.length; i++) idOf(_items[i]): i};
      final fresh = <T>[];
      var overlap = false;
      for (final it in page.items) {
        final at = index[idOf(it)];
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
      if (fresh.isNotEmpty && _atTop) _takePending();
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
    if ((_store != null || widget.idOf != null) && _items.isNotEmpty && !_loading) _checkNew();
  }

  /// A row that has just been made: on top when the reader is there, else it
  /// waits behind the "new posts" button.
  void addLive(T item) {
    final idOf = widget.idOf;
    if (idOf == null || (_items.isEmpty && _loading)) return;
    final id = idOf(item);
    if ([_items, _pending, _arriving].any((l) => l.any((x) => idOf(x) == id))) return;
    _arriving.insert(0, item);
    // On a busy server several come within a moment: one change for them all.
    _liveTimer ??= Timer(const Duration(milliseconds: 250), _showArrived);
  }

  void _showArrived() {
    _liveTimer = null;
    final idOf = widget.idOf!;
    // A reload may have brought them meanwhile.
    final have = {for (final x in _items) idOf(x)};
    final rows = [for (final x in _arriving) if (!have.contains(idOf(x))) x];
    _arriving.clear();
    if (rows.isEmpty) return;
    final show = _atTop && _pending.isEmpty;
    setState(() {
      if (show) {
        if (_items.isEmpty) _done = true;
        _items.insertAll(0, rows);
        if (_anchor != null) _toTop();
      } else {
        final all = [...rows, ..._pending];
        if (all.length > _livePending) _overflow = true;
        _pending = all.take(_livePending).toList();
      }
    });
    if (show) widget.onLoaded?.call(_items);
  }

  void removeLive(String id) {
    final idOf = widget.idOf;
    if (idOf == null) return;
    bool gone(T x) => idOf(x).split('@').first == id;
    _arriving.removeWhere(gone);
    if (!_items.any(gone) && !_pending.any(gone)) return;
    setState(() {
      for (final x in _items.where(gone).toList()) {
        _unanchor(x);
        _items.remove(x);
      }
      _pending = [for (final x in _pending) if (!gone(x)) x];
    });
  }

  void _takePending() {
    if (_overflow) {
      setState(_toTop);
      refresh();
      return;
    }
    final gap = _pendingGap;
    setState(() {
      _toTop();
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
    widget.onLoaded?.call(_items);
    // The stored rows no longer lead to the next page. Otherwise saving waits
    // until the reader leaves.
    if (gap) _save();
  }

  void scrollToTop() {
    if (_pending.isNotEmpty) return _takePending();
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    // Far down, scrolling there would build every post on the way.
    if (p.extentBefore > 3 * p.viewportDimension) return setState(_toTop);
    _scroll.animateTo(p.minScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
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
        if (reset) {
          _items.clear();
          if (_anchor != null) _toTop();
        }
        _items.addAll(page.items);
        _next = page.nextMaxId;
        // An empty page, or a cursor that doesn't move, is the end too.
        _done = page.nextMaxId == null || page.items.isEmpty || (!reset && page.nextMaxId == before);
      });
      widget.onLoaded?.call(_items);
      final st = _store;
      if (st != null && !reset) {
        FeedDb.append(st.key, [for (final it in page.items) ?st.encode(it)], _next);
      } else {
        _save();
      }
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
    final head = widget.header, pinned = widget.pinned;
    final extra = head == null || pinned != null ? 0 : 1;
    // Nothing but [child] under the header.
    Widget alone(Widget child) => pinned == null
        ? ListView(controller: _scroll, children: [?head, child])
        : CustomScrollView(controller: _scroll, physics: const AlwaysScrollableScrollPhysics(), slivers: [...PinnedTabs.slivers(context, head, pinned), PinnedTabs.rest(child)]);
    Widget body;
    if (_items.isEmpty && _loading) {
      body = alone(const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())));
    } else if (_items.isEmpty && _error != null) {
      body = alone(Notice(icon: Icons.cloud_off, text: '${s('error')}\n${errorText(s, _error!)}', onRetry: refresh));
    } else if (_items.isEmpty) {
      body = alone(widget.empty ?? Notice(icon: Icons.inbox_outlined, text: s('empty')));
    } else {
      final idOf = widget.idOf, authorOf = widget.authorOf;
      final rows = idOf == null || authorOf == null ? _items : foldRuns(_items, after: widget.foldAfter, idOf: idOf, authorOf: authorOf, unfolded: _unfolded);
      // A row keeps its state when others come above it, so each has a name.
      final seen = <String>{};
      final ids = <String?>[
        for (final (i, row) in rows.indexed)
          if (idOf == null) null else if (row is FoldedRun) 'fold ${row.ids.first}' else if (idOf(row as T) case final id) seen.add(id) ? id : '$id $i',
      ];
      final anchor = _anchor;
      final start = anchor == null ? 0 : math.max(0, rows.indexWhere((r) => r is FoldedRun ? r.ids.contains(anchor) : idOf!(r as T) == anchor));

      Widget row(BuildContext c, int idx) {
        if (idx < 0) return head!;
        if (idx == rows.length) {
          if (_error != null) return Notice(icon: Icons.cloud_off, text: s('error'), onRetry: _next == null ? refresh : _fetch);
          if (_done) return const SizedBox(height: 24);
          // The end of the list is on screen: a short list never scrolls,
          // so ask for the next page from here, not only from scrolling.
          WidgetsBinding.instance.addPostFrameCallback((_) => _more());
          return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
        }
        final x = rows[idx];
        if (x is FoldedRun) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Center(
              child: OutlinedButton(
                onPressed: () => setState(() => _unfolded.addAll(x.ids)),
                child: Text(morePostsFrom(s, x.ids.length, x.name), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          );
        }
        final item = x as T;
        return widget.itemBuilder(c, item, () => setState(() {
          _unanchor(item);
          _items.remove(item);
        }));
      }

      // Above: what comes before [start], nearest first. Below: the rest.
      final above = anchor == null ? 0 : start + extra, first = anchor == null ? -extra : start;
      String? idAt(int idx) => idx < 0 ? null : ids.elementAtOrNull(idx);
      _aboveIds = [for (var i = 0; i < above; i++) idAt(start - 1 - i)];
      _belowIds = [for (var i = first; i < rows.length; i++) idAt(i)];
      SliverChildBuilderDelegate children(List<String?> names, int count, int Function(int i) at) {
        final places = {for (final (i, n) in names.indexed) ?n: i};
        return SliverChildBuilderDelegate(
          (c, i) {
            final name = names.elementAtOrNull(i);
            return name == null ? row(c, at(i)) : KeyedSubtree(key: ValueKey(name), child: row(c, at(i)));
          },
          childCount: count,
          findChildIndexCallback: (key) => key is ValueKey<String> ? places[key.value] : null,
        );
      }

      body = CustomScrollView(
        controller: _scroll,
        physics: pinned == null ? null : const AlwaysScrollableScrollPhysics(),
        center: pinned == null ? _below : null,
        // Build a screen or so ahead, so posts are ready before they show.
        scrollCacheExtent: const ScrollCacheExtent.pixels(1500),
        slivers: [
          if (pinned == null) SliverList(key: _aboveList, delegate: children(_aboveIds, above, (i) => start - 1 - i)) else ...PinnedTabs.slivers(context, head, pinned),
          SliverPadding(
            key: _below,
            padding: const EdgeInsets.only(bottom: 96),
            sliver: SliverList(key: _belowList, delegate: children(_belowIds, rows.length - first + 1, (i) => first + i)),
          ),
        ],
      );
    }
    final list = RefreshIndicator(onRefresh: refresh, child: ContentWidth(child: body));
    if (_pending.isEmpty) return list;
    return Stack(children: [
      list,
      PositionedDirectional(
        // Under the tabs, where they stay.
        top: pinned == null ? 8 : 64,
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
  final Widget? header, pinned;
  final double startAt;
  final GlobalKey<PagedListState<Post>>? listKey;

  /// Feed name to keep in the local database ('home', 'local' …), or null.
  final String? storeAs;

  /// The place for content filters; see [FilterScope].
  final String? place;
  final Widget? empty;

  /// See [PagedList.foldAfter].
  final int foldAfter;
  const PostList({super.key, required this.load, this.header, this.pinned, this.startAt = 0, this.listKey, this.storeAs, this.place, this.empty, this.foldAfter = 0});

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
        pinned: pinned,
        startAt: startAt,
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
  final _list = GlobalKey<PagedListState<Post>>();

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
      if (mounted) toast(context, errorText(S.of(context), e));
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
      body: LivePosts(
        // The server names them in small letters.
        path: '/api/v1/streaming/hashtag/${widget.tag.toLowerCase()}',
        list: _list,
        child: PostList(
        listKey: _list,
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
