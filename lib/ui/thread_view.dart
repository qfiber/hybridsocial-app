import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/thread.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'post_card.dart';

/// The replies under a post, nested with connector lines or flat, as the
/// account's `reply_layout` preference says (web: ThreadedReplies.svelte).
/// A sliver, so a long conversation is built as it scrolls.
class ThreadReplies extends StatefulWidget {
  final Post root;
  final List<Post> replies;
  final ValueChanged<Post> onRemoved;
  final VoidCallback? onReplied;

  /// Long-press on a reply, e.g. to answer it.
  final ValueChanged<Post>? onLongPress;

  /// Say which image a reply is about; not where all are about the same one.
  final bool showImages;
  const ThreadReplies({super.key, required this.root, required this.replies, required this.onRemoved, this.onReplied, this.onLongPress, this.showImages = true});

  @override
  State<ThreadReplies> createState() => _ThreadRepliesState();
}

class _ThreadRepliesState extends State<ThreadReplies> {
  final _expanded = <String, int>{};

  Widget _card(Post p, {String? replyTo}) {
    final card = PostCard(
      key: ValueKey('r${p.id}'),
      post: p,
      compact: true,
      showImage: widget.showImages,
      // Nesting (or [replyTo]) already says who is answered.
      replyToAcct: replyTo ?? '',
      onDeleted: () => widget.onRemoved(p),
      onReplied: widget.onReplied,
    );
    final hold = widget.onLongPress;
    return hold == null ? card : GestureDetector(onLongPress: () => hold(p), child: card);
  }

  @override
  Widget build(BuildContext context) {
    if (context.select<AppState, bool>((a) => a.caps.flatReplies)) {
      final flat = flatReplies(widget.replies, widget.root.account.id);
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverList.builder(itemCount: flat.length, itemBuilder: (_, i) => _card(flat[i].post, replyTo: flat[i].replyTo)),
      );
    }
    final rows = threadRows(widget.replies, expanded: _expanded);
    final line = Theme.of(context).colorScheme.outlineVariant;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final r = rows[i];
          final indent = r.depth.clamp(0, threadDepth) * _Lines.step;
          return CustomPaint(
            painter: _Lines(r, line, Directionality.of(context) == TextDirection.rtl),
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: indent),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _card(r.post),
                if (r.hidden > 0)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: FilledButton.tonalIcon(
                        onPressed: () => setState(() => _expanded[r.post.id] = (_expanded[r.post.id] ?? 0) + threadStep),
                        icon: const Icon(Symbols.forum, size: 18),
                        label: Text(moreReplies(S.of(context), r.hidden)),
                      ),
                    ),
                  ),
              ]),
            ),
          );
        },
      ),
    );
  }
}

/// The lines beside a reply: an elbow into it, down to its next sibling,
/// and past it for its ancestors' siblings. Deeper than [threadDepth] the
/// rows stay in the last column, without an elbow.
class _Lines extends CustomPainter {
  static const step = 14.0;
  final ThreadRow row;
  final Color color;
  final bool rtl;
  const _Lines(this.row, this.color, this.rtl);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    Offset at(double x, double y) => Offset(rtl ? size.width - x : x, y);
    double column(int depth) => (depth - 1) * step + step / 2;
    void down(int depth, double to) => canvas.drawLine(at(column(depth), 0), at(column(depth), to), paint);
    for (var d = 1; d < row.depth && d <= threadDepth; d++) {
      if (row.through[d]) down(d, size.height);
    }
    if (row.depth > 0 && row.depth <= threadDepth) {
      down(row.depth, row.more ? size.height : 24);
      canvas.drawLine(at(column(row.depth), 24), at(row.depth * step, 24), paint);
    }
  }

  @override
  bool shouldRepaint(_Lines old) => old.row != row || old.color != color || old.rtl != rtl;
}
