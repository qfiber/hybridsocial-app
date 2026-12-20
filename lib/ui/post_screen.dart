import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/device_notes.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'live_area.dart';
import 'post_card.dart';
import 'thread_view.dart';
import 'timeline.dart' show FilterScope;
import 'widgets.dart';

/// A post with the conversation around it. A reply opens at itself, with what
/// it answers above (scroll up) and a bar leading back to the first post.
class PostScreen extends StatefulWidget {
  final String postId;
  final Post? initial;
  const PostScreen({super.key, required this.postId, this.initial});

  static const _name = 'post';

  static Route<void> route(String id, {Post? initial}) => MaterialPageRoute(
        settings: const RouteSettings(name: _name),
        builder: (_) => PostScreen(postId: id, initial: initial),
      );

  /// Opens the first post of the conversation in place of the replies opened
  /// on the way, so Back then leaves the conversation.
  static void openOriginal(BuildContext context, String id, {Post? initial}) =>
      Navigator.pushAndRemoveUntil(context, route(id, initial: initial), (r) => r.isFirst || r.settings.name != _name);

  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> {
  static const _center = ValueKey('opened post');
  Post? _post;
  List<Post> _before = [], _after = [];
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _post = widget.initial;
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>(), api = app.api;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final post = await api.getPost(widget.postId);
      if (mounted) setState(() => _post = post);
      SeenPosts.mark(app.active, post.id);
      final thread = await api.thread(post);
      if (!mounted) return;
      setState(() {
        _before = thread.ancestors;
        _after = thread.descendants;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The post alone, after its author edited it.
  Future<void> _edited() async {
    try {
      final post = await context.read<AppState>().api.getPost(widget.postId);
      if (mounted) setState(() => _post = post);
    } catch (e) {
      debugPrint('edited post: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final post = _post;
    final first = _before.firstOrNull;
    final rootId = post?.rootId ?? first?.id;
    return Scaffold(
      appBar: AppBar(title: Text(s('thread'))),
      body: LiveArea(path: context.read<AppState>().guest ? null : '/api/v1/streaming/post/${widget.postId}', onEvent: (e) => e.name == 'edit' ? _edited() : null, onReopen: _edited, child: Column(children: [
        if (rootId != null && rootId != widget.postId)
          _ThreadBar(onTap: () => PostScreen.openOriginal(context, rootId, initial: first?.id == rootId ? first : null)),
        Expanded(
          child: FilterScope(place: 'thread', child: RefreshIndicator(
            onRefresh: _load,
            child: ContentWidth(
              // Slivers before [center] grow upwards: what the post answers
              // can load without moving the post itself.
              child: CustomScrollView(center: _center, physics: const AlwaysScrollableScrollPhysics(), slivers: [
                SliverList.builder(
                  itemCount: _before.length,
                  itemBuilder: (_, i) {
                    final p = _before[_before.length - 1 - i];
                    return PostCard(key: ValueKey(p.id), post: p, onDeleted: () => setState(() => _before.remove(p)));
                  },
                ),
                SliverList.list(key: _center, children: [
                  if (post != null) PostCard(post: post, expanded: true, onDeleted: () => Navigator.pop(context), onReplied: _load),
                  // Reloading (after a reply) keeps the replies on screen.
                  if (_loading && _after.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                  if (_error != null) Notice(icon: Icons.cloud_off, text: '${s('error')}\n${errorText(s, _error!)}', onRetry: _load),
                ]),
                if (post != null && _after.isNotEmpty) ThreadReplies(root: post, replies: _after, onRemoved: (p) => setState(() => _after.remove(p))),
                const SliverToBoxAdapter(child: SizedBox(height: 80)),
              ]),
            ),
          )),
        ),
      ])),
    );
  }
}

/// Stays under the title on a reply's page: where you are, and the way back
/// to the post that started it.
class _ThreadBar extends StatelessWidget {
  final VoidCallback onTap;
  const _ThreadBar({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      child: ContentWidth(
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
          child: Row(children: [
            Icon(Symbols.forum, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(s('partOfThread'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis),
            ),
            TextButton.icon(onPressed: onTap, icon: const Icon(Symbols.vertical_align_top, size: 18), label: Text(s('originalPost'))),
          ]),
        ),
      ),
    );
  }
}
