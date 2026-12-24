import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/branding.dart';
import '../core/live.dart';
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
        constraints: BoxConstraints(maxWidth: tabs.length > 3 ? 500 : 420),
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          // Only the sides: above and below, the space belongs to the pills so
          // each one is 48 points tall for a finger.
          padding: const EdgeInsets.symmetric(horizontal: 3),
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
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(i),
                  child: Padding(
                   padding: const EdgeInsets.symmetric(vertical: 3),
                   child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    constraints: const BoxConstraints(minHeight: 42),
                    alignment: Alignment.center,
                    padding: EdgeInsets.symmetric(horizontal: tabs.length > 3 ? 6 : 12, vertical: 8),
                    decoration: BoxDecoration(
                      gradient: i == index ? grad : null,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      // Four names leave a phone no room for icons.
                      if (tabs[i].icon != null && (tabs.length < 4 || MediaQuery.sizeOf(context).width >= 420)) ...[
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

  /// The only tab that shows [header]; null for all of them.
  final String? headerOn;

  /// Called whenever a tab asks for its newest posts.
  final VoidCallback? onReload;
  const TabbedFeed({super.key, required this.tabs, this.initial = 0, this.header, this.headerOn, this.onReload});
  @override
  State<TabbedFeed> createState() => TabbedFeedState();
}

/// The feeds the server streams: "latest" from the account's own stream, the
/// local and global ones from the public stream, open only while one shows.
class TabbedFeedState extends State<TabbedFeed> with WidgetsBindingObserver {
  late int _i = widget.initial;
  late final _keys = [for (final _ in widget.tabs) GlobalKey<PagedListState<Post>>()];
  late final _opened = <int>{widget.initial};

  final _subs = <StreamSubscription<Object?>>[];
  LiveStream? _public;
  bool _onScreen = true, _foreground = true;

  PagedListState<Post>? _list(String kind) {
    final i = widget.tabs.indexWhere((t) => t.kind == kind);
    return i < 0 ? null : _keys[i].currentState;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.tabs.any((t) => t.kind == 'home')) {
      final live = context.read<AppState>().live;
      _subs.add(live.events.listen((e) => _onEvent(e, const ['home'])));
      _subs.add(live.opened.listen((_) => _list('home')?.checkNew()));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onScreen = TickerMode.valuesOf(context).enabled;
    _syncPublic();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    _syncPublic();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      s.cancel();
    }
    _public?.stop();
    super.dispose();
  }

  void _syncPublic() {
    final kind = widget.tabs[_i].kind;
    final want = _onScreen && _foreground && (kind == 'local' || kind == 'global');
    if (!want) {
      _public?.stop();
      _public = null;
    } else if (_public == null) {
      final app = context.read<AppState>();
      _public = LiveStream(
        api: () => app.api,
        path: '/api/v1/streaming/public',
        onEvent: (e) => _onEvent(e, const ['local', 'global']),
        onOpen: () => _list(widget.tabs[_i].kind)?.checkNew(),
      )..start();
    }
  }

  void _onEvent(LiveEvent e, List<String> kinds) {
    if (e.name == 'delete') {
      for (final k in _keys) {
        k.currentState?.removeLive('${e.data}');
      }
      return;
    }
    if (e.name != 'update' || e.map.isEmpty) return;
    final Post p;
    try {
      p = Post.fromJson(e.map);
    } catch (_) {
      return;
    }
    if (p.parentId != null) return;
    for (final k in kinds) {
      // Local is this server's own accounts, whose names carry no server.
      if (k == 'local' && p.account.handle.contains('@')) continue;
      _list(k)?.addLive(p);
    }
  }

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
          _syncPublic();
        },
      ),
      Expanded(
        child: IndexedStack(index: _i, children: [
          for (var t = 0; t < widget.tabs.length; t++)
            _opened.contains(t)
                ? PostList(
                    listKey: _keys[t],
                    storeAs: widget.tabs[t].kind,
                    place: const ['home', 'foryou', 'top'].contains(widget.tabs[t].kind) ? 'home' : 'public',
                    header: widget.headerOn == null || widget.headerOn == widget.tabs[t].kind ? widget.header : null,
                    // Only there on the web too.
                    foldAfter: widget.tabs[t].kind == 'local' ? context.select<AppState, int>((a) => a.server?.foldRunsAfter ?? 0) : 0,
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
