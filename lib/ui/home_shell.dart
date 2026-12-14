import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'explore_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'settings_screen.dart';
import 'timeline.dart';
import 'widgets.dart';

/// Main screen after sign-in. Bottom bar on phones, side rail on wide
/// screens (desktop, tablets). The app bar carries the server's logo.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  final _homeKey = GlobalKey<PagedListState<Post>>();
  final _notifKey = GlobalKey<PagedListState<AppNotification>>();

  void _select(int i) {
    if (i == _tab) {
      if (i == 0) _homeKey.currentState?.scrollToTop();
      if (i == 2) _notifKey.currentState?.refresh();
      return;
    }
    setState(() => _tab = i);
  }

  Future<void> _compose() async {
    final posted = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const ComposeScreen(), fullscreenDialog: true));
    if (posted == true) _homeKey.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    final session = app.active!;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final logo = dark ? (app.server?.theme.darkLogoUrl ?? app.server?.theme.logoUrl) : app.server?.theme.logoUrl;
    final title = app.server?.title ?? session.domain;

    final destinations = [
      (Icons.home_outlined, Icons.home, s('home')),
      (Icons.explore_outlined, Icons.explore, s('explore')),
      (Icons.notifications_outlined, Icons.notifications, s('notifications')),
      (Icons.person_outline, Icons.person, s('profile')),
    ];

    final pages = [
      PostList(listKey: _homeKey, storeAs: 'home', load: (m) => app.api.timeline('home', maxId: m)),
      const ExploreView(),
      NotificationsView(listKey: _notifKey),
      ProfileScreen(key: ValueKey(session.key), accountId: session.accountId, asTab: true),
    ];

    final body = IndexedStack(index: _tab, children: pages);

    return Scaffold(
      appBar: AppBar(
        // Rebuild everything when the account changes.
        key: ValueKey(session.key),
        titleSpacing: 12,
        title: Row(children: [
          if (logo != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 10),
              child: NetImage(logo, height: 32, width: 120, fit: BoxFit.contain, fallback: const SizedBox.shrink()),
            )
          else
            Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          if (_tab == 2)
            IconButton(
              tooltip: s('markAllRead'),
              icon: const Icon(Icons.done_all),
              onPressed: () async {
                await app.api.markAllRead().catchError((_) {});
                _notifKey.currentState?.refresh();
              },
            ),
          IconButton(
            tooltip: s('settings'),
            icon: Avatar(session.avatarUrl, size: 30, fallback: session.displayName ?? session.handle),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      floatingActionButton: _tab == 3 && !wide ? null : FloatingActionButton(tooltip: s('compose'), onPressed: _compose, child: const Icon(Icons.edit)),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: _select,
              destinations: [for (final d in destinations) NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3)],
            ),
      body: KeyedSubtree(
        key: ValueKey(session.key),
        child: wide
            ? Row(children: [
                NavigationRail(
                  selectedIndex: _tab,
                  onDestinationSelected: _select,
                  labelType: NavigationRailLabelType.all,
                  destinations: [for (final d in destinations) NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3))],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: body),
              ])
            : body,
      ),
    );
  }
}
