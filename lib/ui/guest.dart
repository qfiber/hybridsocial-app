import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/incoming.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'desktop.dart';
import 'explore_screen.dart';
import 'streams_screen.dart';
import 'web_icons.dart';
import 'welcome_screen.dart';
import 'widgets.dart';

/// For whatever only an account can do: true for a visitor, who is then shown
/// the server's card to sign in or sign up.
bool needsAccount(BuildContext context) {
  final app = context.read<AppState>();
  if (!app.guest) return false;
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ServerSheet(domain: app.active!.domain, why: S.of(context)('guestNeedsAccount')),
  );
  return true;
}

/// A look around a server before having an account there: its public feeds,
/// Streams and search, in the app's own pages.
class GuestShell extends StatefulWidget {
  const GuestShell({super.key});
  @override
  State<GuestShell> createState() => _GuestShellState();
}

class _GuestShellState extends State<GuestShell> {
  int _tab = 0;
  final _navs = [GlobalKey<NavigatorState>(), GlobalKey<NavigatorState>()];
  final _explore = GlobalKey<ExploreViewState>();
  final _streams = GlobalKey<StreamsViewState>();

  NavigatorState? get _nav => _navs[_tab].currentState;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _remindShared());
  }

  /// Something shared from another app waits for an account to post it.
  Future<void> _remindShared() async {
    if (await Incoming.waiting() && mounted) toast(context, S.of(context)('shareSignIn'));
  }

  void _select(int i) {
    if (i != _tab) return setState(() => _tab = i);
    if (_nav?.canPop() ?? false) return _nav!.popUntil((r) => r.isFirst);
    i == 0 ? _explore.currentState?.scrollToTop() : _streams.currentState?.scrollToTop();
  }

  void _backInside() {
    if (_nav?.canPop() ?? false) _nav!.maybePop();
  }

  void _back() {
    if (_nav?.canPop() ?? false) {
      _nav!.maybePop();
    } else if (_tab != 0) {
      setState(() => _tab = 0);
    } else {
      context.read<AppState>().leaveGuest();
    }
  }

  void _reload() {
    if (_nav?.canPop() ?? true) return;
    _tab == 0 ? _explore.currentState?.refresh() : _streams.currentState?.refresh();
  }

  void _search() {
    _navs[0].currentState?.popUntil((r) => r.isFirst);
    setState(() => _tab = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) => _explore.currentState?.openSearch());
  }

  Widget _root(BuildContext context, int i) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    final theme = app.server?.theme;
    final logo = Theme.of(context).brightness == Brightness.dark ? (theme?.darkLogoUrl ?? theme?.logoUrl) : theme?.logoUrl;
    final title = Text(app.server?.title ?? app.active?.domain ?? '', overflow: TextOverflow.ellipsis);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Symbols.close), tooltip: s('guestLeave'), onPressed: app.leaveGuest),
        title: logo == null ? title : NetImage(logo, height: 34, width: 170, fit: BoxFit.contain, alignment: AlignmentDirectional.centerStart, fallback: title),
        actions: [IconButton(icon: const Icon(Symbols.search), tooltip: s('search'), onPressed: _search)],
      ),
      body: i == 0 ? ExploreView(key: _explore) : StreamsView(key: _streams),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: PageKeys(
        keys: {
          const SingleActivator(LogicalKeyboardKey.f5): _reload,
          const SingleActivator(LogicalKeyboardKey.keyR, control: true): _reload,
          const SingleActivator(LogicalKeyboardKey.escape): _backInside,
        },
        child: Listener(
          onPointerDown: (e) {
            if (e.buttons & kBackMouseButton != 0) _backInside();
          },
          child: Scaffold(
            body: IndexedStack(index: _tab, children: [
              for (var i = 0; i < _navs.length; i++)
                TickerMode(
                  enabled: i == _tab,
                  child: HeroControllerScope.none(
                    child: Navigator(key: _navs[i], onGenerateInitialRoutes: (_, _) => [MaterialPageRoute(builder: (c) => _root(c, i))]),
                  ),
                ),
            ]),
            bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
                ? null
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    Material(
                      color: cs.surfaceContainerLow,
                      child: ContentWidth(
                        child: Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
                          child: Row(children: [
                            Expanded(child: Text(s('guestNote'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant))),
                            const SizedBox(width: 8),
                            FilledButton(onPressed: () => needsAccount(context), child: Text(s('guestJoin'))),
                          ]),
                        ),
                      ),
                    ),
                    SystemBars(
                      color: cs.surfaceContainerLowest,
                      child: NavigationBar(
                        height: 60,
                        selectedIndex: _tab,
                        onDestinationSelected: _select,
                        destinations: [
                          NavigationDestination(icon: const WebIcon(WebIcons.explore), label: s('explore'), tooltip: ''),
                          NavigationDestination(icon: const WebIcon(WebIcons.streams), label: s('streams'), tooltip: ''),
                        ],
                      ),
                    ),
                  ]),
          ),
        ),
      ),
    );
  }
}
