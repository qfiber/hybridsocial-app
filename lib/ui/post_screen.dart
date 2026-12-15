import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'post_card.dart';
import 'thread_view.dart';
import 'widgets.dart';

/// A post with the conversation around it.
class PostScreen extends StatefulWidget {
  final String postId;
  final Post? initial;
  const PostScreen({super.key, required this.postId, this.initial});
  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> {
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
    final api = context.read<AppState>().api;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([api.getPost(widget.postId), api.context(widget.postId)]);
      final ctx = results[1] as ({List<Post> ancestors, List<Post> descendants});
      if (!mounted) return;
      setState(() {
        _post = results[0] as Post;
        _before = ctx.ancestors;
        _after = ctx.descendants;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s('thread'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ContentWidth(
          child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
            SliverList.list(children: [
              for (final p in _before) PostCard(key: ValueKey(p.id), post: p, onDeleted: () => setState(() => _before.remove(p))),
              if (_post != null) PostCard(post: _post!, expanded: true, onDeleted: () => Navigator.pop(context), onReplied: _load),
              // Reloading (after a reply) keeps the replies on screen.
              if (_loading && _after.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              if (_error != null) Notice(icon: Icons.cloud_off, text: '${s('error')}\n$_error', onRetry: _load),
            ]),
            if (_post != null && _after.isNotEmpty)
              ThreadReplies(root: _post!, replies: _after, onRemoved: (p) => setState(() => _after.remove(p))),
            const SliverToBoxAdapter(child: SizedBox(height: 80)),
          ]),
        ),
      ),
    );
  }
}
