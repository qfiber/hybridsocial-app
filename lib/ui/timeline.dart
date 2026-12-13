import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'post_card.dart';
import 'widgets.dart';

typedef PageLoader<T> = Future<ResultPage<T>> Function(String? maxId);

/// Pull-to-refresh list that loads the next page near the end.
class PagedList<T> extends StatefulWidget {
  final PageLoader<T> load;
  final Widget Function(BuildContext, T item, void Function() remove) itemBuilder;
  final Widget? header;
  final void Function(List<T> items)? onLoaded;
  const PagedList({super.key, required this.load, required this.itemBuilder, this.header, this.onLoaded});

  @override
  State<PagedList<T>> createState() => PagedListState<T>();
}

class PagedListState<T> extends State<PagedList<T>> {
  final _items = <T>[];
  String? _next;
  bool _loading = false, _done = false;
  Object? _error;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 800) _more();
    });
    refresh();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void scrollToTop() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  Future<void> refresh() async {
    _next = null;
    _done = false;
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
      final page = await widget.load(reset ? null : _next);
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page.items);
        _next = page.nextMaxId;
        _done = page.nextMaxId == null;
      });
      widget.onLoaded?.call(_items);
    } on ApiException catch (e) {
      if (e.unauthorized && mounted) {
        final ok = await context.read<AppState>().handleUnauthorized();
        if (ok && mounted) return _fetch(reset: reset);
        if (mounted) toast(context, S.of(context)('sessionExpired'));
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
      body = ListView(controller: _scroll, children: [if (head != null) head, Notice(icon: Icons.inbox_outlined, text: s('empty'))]);
    } else {
      body = ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: _items.length + extra + 1,
        itemBuilder: (c, i) {
          if (head != null && i == 0) return head;
          final idx = i - extra;
          if (idx == _items.length) {
            if (_error != null) return Notice(icon: Icons.cloud_off, text: s('error'), onRetry: _more);
            return _done ? const SizedBox(height: 24) : const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
          }
          final item = _items[idx];
          return widget.itemBuilder(c, item, () => setState(() => _items.remove(item)));
        },
      );
    }
    return RefreshIndicator(onRefresh: refresh, child: ContentWidth(child: body));
  }
}

/// A timeline of posts.
class PostList extends StatelessWidget {
  final PageLoader<Post> load;
  final Widget? header;
  final GlobalKey<PagedListState<Post>>? listKey;
  const PostList({super.key, required this.load, this.header, this.listKey});

  @override
  Widget build(BuildContext context) => PagedList<Post>(
        key: listKey,
        load: load,
        header: header,
        itemBuilder: (c, p, remove) => PostCard(key: ValueKey(p.id), post: p, onDeleted: remove),
      );
}

class TagScreen extends StatelessWidget {
  final String tag;
  const TagScreen({super.key, required this.tag});
  @override
  Widget build(BuildContext context) {
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text('#$tag')),
      body: PostList(load: (m) => api.hashtag(tag, maxId: m)),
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
