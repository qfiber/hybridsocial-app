import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/branding.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'timeline.dart';

/// One tab of a [TabbedFeed]: the feed kind passed to Api.timeline, its
/// label, and an optional leading icon.
typedef FeedTab = ({String kind, String label, IconData? icon});

/// The web's pill tab bar (frontend/src/lib/components/feed/FeedTabs.svelte):
/// a rounded track with equal segments; the active one sits on the brand
/// gradient with white text.
class FeedPills extends StatelessWidget {
  final List<FeedTab> tabs;
  final int index;
  final ValueChanged<int> onSelect;
  const FeedPills({super.key, required this.tabs, required this.index, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final grad = BrandExtras.of(context).gradient;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLowest,
            border: Border.all(color: cs.outlineVariant),
            borderRadius: BorderRadius.circular(99),
            boxShadow: const [BoxShadow(color: Color(0x08191C1D), blurRadius: 12, offset: Offset(0, 4))],
          ),
          child: Row(children: [
            for (var i = 0; i < tabs.length; i++)
              Expanded(
                child: GestureDetector(
                  onTap: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      gradient: i == index ? grad : null,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      if (tabs[i].icon != null) ...[
                        Icon(tabs[i].icon, size: 18, color: i == index ? Colors.white : cs.onSurfaceVariant),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          tabs[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: i == index ? Colors.white : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Feeds under a [FeedPills] bar. A tab's list is built the first time it
/// is opened and then kept (with its scroll position) while switching.
class TabbedFeed extends StatefulWidget {
  final List<FeedTab> tabs;
  final int initial;

  /// Shown above the posts of every tab, scrolling away with them.
  final Widget? header;

  /// Called whenever a tab asks for its newest posts.
  final VoidCallback? onReload;
  const TabbedFeed({super.key, required this.tabs, this.initial = 0, this.header, this.onReload});
  @override
  State<TabbedFeed> createState() => TabbedFeedState();
}

class TabbedFeedState extends State<TabbedFeed> {
  late int _i = widget.initial;
  late final _keys = [for (final _ in widget.tabs) GlobalKey<PagedListState<Post>>()];
  late final _opened = <int>{widget.initial};

  /// Back to the top of the open tab (or take its waiting new posts).
  void scrollToTop() => _keys[_i].currentState?.scrollToTop();
  Future<void> refresh() async => _keys[_i].currentState?.refresh();

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppState>().api;
    return Column(children: [
      FeedPills(
        tabs: widget.tabs,
        index: _i,
        onSelect: (i) {
          if (i == _i) return scrollToTop();
          setState(() {
            _i = i;
            _opened.add(i);
          });
        },
      ),
      Expanded(
        child: IndexedStack(index: _i, children: [
          for (var t = 0; t < widget.tabs.length; t++)
            _opened.contains(t)
                ? PostList(
                    listKey: _keys[t],
                    storeAs: widget.tabs[t].kind,
                    header: widget.header,
                    load: (m) {
                      if (m == null) widget.onReload?.call();
                      return api.timeline(widget.tabs[t].kind, maxId: m);
                    },
                  )
                : const SizedBox.shrink(),
        ]),
      ),
    ]);
  }
}
