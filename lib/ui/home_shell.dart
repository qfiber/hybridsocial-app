import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/auth.dart';
import '../core/branding.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'explore_screen.dart';
import 'feed_tabs.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'settings_screen.dart';
import 'timeline.dart';
import 'web_icons.dart';
import 'welcome_screen.dart';
import 'widgets.dart';

/// Main screen after sign-in, laid out like the web app on a phone
/// (frontend/src/lib/components/layout/Header.svelte, BottomTabs.svelte):
///  * top bar: the server's logo at the start; search, bell, avatar at the end;
///  * bottom bar, icons only: Home, Explore, a round "+", Streams, More.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0; // 0 home, 1 explore, 2 streams
  final _home = GlobalKey<TabbedFeedState>();
  final _explore = GlobalKey<ExploreViewState>();
  int _unread = 0;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshUnread();
    _poll = Timer.periodic(const Duration(minutes: 1), (_) => _refreshUnread());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshUnread();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refreshUnread() async {
    try {
      final n = await context.read<AppState>().api.unreadNotifications();
      if (mounted && n != _unread) setState(() => _unread = n);
    } catch (_) {}
  }

  void _select(int i) {
    if (i == _tab) {
      if (i == 0) _home.currentState?.scrollToTop();
      if (i == 1) _explore.currentState?.scrollToTop();
      return;
    }
    setState(() => _tab = i);
  }

  Future<void> _compose() async {
    final posted = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const ComposeScreen(), fullscreenDialog: true));
    if (posted == true) _home.currentState?.refresh();
  }

  void _search() {
    setState(() => _tab = 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _explore.currentState?.openSearch());
  }

  Future<void> _openNotifications() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen()));
    _refreshUnread();
  }

  void _push(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  void _openOnWeb(String path) {
    final app = context.read<AppState>();
    toast(context, S.of(context)('onTheWeb'));
    launchUrl(Uri.https(app.active!.domain, path), mode: LaunchMode.externalApplication);
  }

  Future<void> _signOut() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final x = app.active!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(s.f('signOutConfirm', {'acct': x.label})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(s('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(s('signOut'))),
        ],
      ),
    );
    if (ok == true) await app.signOut(x);
  }

  /// The web's "More" sheet: every section without its own tab.
  Future<void> _more() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final session = app.active!;
    final cs = Theme.of(context).colorScheme;
    final items = <(String, String, int, VoidCallback)>[
      (WebIcons.profile, s('profile'), 0, () => _push(ProfileScreen(accountId: session.accountId))),
      (WebIcons.messages, s('messages'), 0, () => _openOnWeb('/messages')),
      (WebIcons.lists, s('lists'), 0, () => _openOnWeb('/lists')),
      (WebIcons.groups, s('groups'), 0, () => _openOnWeb('/groups')),
      (WebIcons.pages, s('pages'), 0, () => _openOnWeb('/pages')),
      (WebIcons.notifications, s('notifications'), _unread, _openNotifications),
      (WebIcons.bookmarks, s('bookmarks'), 0, () => _push(const BookmarksScreen())),
      (WebIcons.scheduled, s('scheduled'), 0, () => _openOnWeb('/scheduled')),
      (WebIcons.drafts, s('drafts'), 0, () => _openOnWeb('/drafts')),
      (WebIcons.settings, s('settings'), 0, () => _push(const SettingsScreen())),
    ];
    final picked = await showModalBottomSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
          for (final it in items) _SheetRow(icon: it.$1, label: it.$2, badge: it.$3, onTap: () => Navigator.pop(c, it.$4)),
          Divider(height: 17, color: cs.outlineVariant),
          _SheetRow(icon: WebIcons.logout, label: s('signOut'), color: cs.error, onTap: () => Navigator.pop(c, _signOut)),
        ]),
      ),
    );
    picked?.call();
  }

  /// The avatar menu: theme switch, profile, settings, accounts, sign out.
  Future<void> _accountMenu(BuildContext anchor) async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final cs = Theme.of(context).colorScheme;
    final box = anchor.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final pos = RelativeRect.fromRect(
      Rect.fromPoints(box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
          box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay)),
      Offset.zero & overlay.size,
    );
    final others = app.sessions.where((x) => x.key != app.active?.key).toList();
    final choice = await showMenu<Object>(
      context: context,
      position: pos,
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 300),
      items: [
        PopupMenuItem<Object>(enabled: false, child: _ThemeSwitch(app: app)),
        PopupMenuItem<Object>(value: 'profile', child: Text(s('profile'))),
        PopupMenuItem<Object>(value: 'settings', child: Text(s('settings'))),
        const PopupMenuDivider(),
        for (final x in others)
          PopupMenuItem<Object>(
            value: x,
            child: Row(children: [
              Avatar(x.avatarUrl, size: 28, fallback: x.displayName ?? x.handle),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.displayName ?? x.handle, overflow: TextOverflow.ellipsis),
                  Text(x.label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), textDirection: TextDirection.ltr, overflow: TextOverflow.ellipsis),
                ]),
              ),
            ]),
          ),
        PopupMenuItem<Object>(
          value: 'add',
          child: Row(children: [WebIcon(WebIcons.add, size: 18, color: cs.onSurface), const SizedBox(width: 10), Text(s('addAnotherAccount'))]),
        ),
        PopupMenuItem<Object>(value: 'signout', child: Text(s('signOut'), style: TextStyle(color: cs.error))),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'profile':
        _push(ProfileScreen(accountId: app.active!.accountId));
      case 'settings':
        _push(const SettingsScreen());
      case 'add':
        _push(const WelcomeScreen(adding: true));
      case 'signout':
        _signOut();
      case Session x:
        app.switchTo(x);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    final session = app.active!;
    final cs = Theme.of(context).colorScheme;
    final ex = BrandExtras.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final logo = dark ? (app.server?.theme.darkLogoUrl ?? app.server?.theme.logoUrl) : app.server?.theme.logoUrl;
    final title = app.server?.title ?? session.domain;

    Widget roundButton({required Widget icon, required String tip, required VoidCallback onTap, int badge = 0}) => Tooltip(
          message: tip,
          child: InkResponse(
            onTap: onTap,
            radius: 22,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Center(child: Badge(isLabelVisible: badge > 0, label: Text(badge > 99 ? '99+' : '$badge'), child: icon)),
            ),
          ),
        );

    final pages = [
      TabbedFeed(
        key: _home,
        tabs: [
          (kind: 'home', label: s('tabLatest'), icon: null),
          (kind: 'foryou', label: s('tabForYou'), icon: null),
          (kind: 'top', label: s('tabTop'), icon: null),
        ],
      ),
      ExploreView(key: _explore),
      _StreamsPlaceholder(onOpen: () => launchUrl(Uri.https(session.domain, '/streams'), mode: LaunchMode.externalApplication)),
    ];

    return Scaffold(
      appBar: AppBar(
        key: ValueKey(session.key), // rebuild everything when the account changes
        toolbarHeight: 64,
        backgroundColor: ex.header,
        titleSpacing: 12,
        shape: Border(bottom: BorderSide(color: cs.outlineVariant)),
        title: GestureDetector(
          onTap: () => _select(0),
          child: logo != null
              ? NetImage(logo, height: 34, width: 170, fit: BoxFit.contain, alignment: AlignmentDirectional.centerStart, fallback: Text(title))
              : Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: cs.primary), overflow: TextOverflow.ellipsis),
        ),
        actions: [
          roundButton(icon: Icon(Symbols.search, color: cs.onSurfaceVariant), tip: s('search'), onTap: _search),
          const SizedBox(width: 4),
          roundButton(
            icon: WebIcon(WebIcons.bell, size: 20, color: cs.onSurfaceVariant),
            tip: s('notifications'),
            onTap: _openNotifications,
            badge: _unread,
          ),
          const SizedBox(width: 4),
          Builder(
            builder: (b) => roundButton(
              icon: Avatar(session.avatarUrl, size: 28, fallback: session.displayName ?? session.handle),
              tip: session.label,
              onTap: () => _accountMenu(b),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: KeyedSubtree(key: ValueKey(session.key), child: IndexedStack(index: _tab, children: pages)),
      bottomNavigationBar: _BottomBar(
        index: _tab,
        moreBadge: _unread,
        onSelect: _select,
        onCompose: _compose,
        onMore: _more,
      ),
    );
  }
}

/// Icons-only bar: Home, Explore, "+", Streams, More (web BottomTabs).
class _BottomBar extends StatelessWidget {
  final int index;
  final int moreBadge;
  final ValueChanged<int> onSelect;
  final VoidCallback onCompose, onMore;
  const _BottomBar({required this.index, required this.moreBadge, required this.onSelect, required this.onCompose, required this.onMore});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    Widget tab(String icon, String label, VoidCallback onTap, {bool active = false, int badge = 0}) => Expanded(
          child: Semantics(
            label: label,
            button: true,
            selected: active,
            child: InkResponse(
              onTap: onTap,
              child: SizedBox(
                height: 64,
                child: Center(
                  child: Badge(
                    isLabelVisible: badge > 0,
                    label: Text(badge > 99 ? '99+' : '$badge'),
                    child: WebIcon(icon, color: active ? cs.primary : cs.onSurfaceVariant),
                  ),
                ),
              ),
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Row(children: [
          tab(WebIcons.home, s('home'), () => onSelect(0), active: index == 0),
          tab(WebIcons.explore, s('explore'), () => onSelect(1), active: index == 1),
          Expanded(
            child: Semantics(
              label: s('compose'),
              button: true,
              child: InkResponse(
                onTap: onCompose,
                child: SizedBox(
                  height: 64,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
                      child: Center(child: WebIcon(WebIcons.plus, stroke: 2.5, color: cs.onPrimary)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          tab(WebIcons.streams, s('streams'), () => onSelect(2), active: index == 2),
          tab(WebIcons.more, s('more'), onMore, badge: moreBadge),
        ]),
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  final String icon;
  final String label;
  final int badge;
  final Color? color;
  final VoidCallback onTap;
  const _SheetRow({required this.icon, required this.label, required this.onTap, this.badge = 0, this.color});
  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.onSurface;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Badge(isLabelVisible: badge > 0, label: Text(badge > 99 ? '99+' : '$badge'), child: WebIcon(icon, size: 22, color: c)),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: c))),
        ]),
      ),
    );
  }
}

/// Light / dark / system, as the web's account menu (writes the app's
/// theme preference; "system" follows the phone).
class _ThemeSwitch extends StatefulWidget {
  final AppState app;
  const _ThemeSwitch({required this.app});
  @override
  State<_ThemeSwitch> createState() => _ThemeSwitchState();
}

class _ThemeSwitchState extends State<_ThemeSwitch> {
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final current = switch (widget.app.themePref) {
      'light' => 'light',
      'dark' => 'dark',
      _ => 'system',
    };
    final modes = [('light', WebIcons.themeLight, s('themeLight')), ('dark', WebIcons.themeDark, s('themeDark')), ('system', WebIcons.themeSystem, s('themeSystem'))];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        for (final m in modes)
          Expanded(
            child: Tooltip(
              message: m.$3,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  await widget.app.setTheme(m.$1);
                  if (mounted) setState(() {});
                },
                child: Container(
                  height: 34,
                  decoration: BoxDecoration(
                    color: current == m.$1 ? cs.primaryContainer : null,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(child: WebIcon(m.$2, size: 18, color: current == m.$1 ? cs.primary : cs.onSurfaceVariant)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _StreamsPlaceholder extends StatelessWidget {
  final VoidCallback onOpen;
  const _StreamsPlaceholder({required this.onOpen});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          WebIcon(WebIcons.streams, size: 56, color: cs.primary),
          const SizedBox(height: 16),
          Text(s('streamsSoon'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 16),
          FilledButton(onPressed: onOpen, child: Text(s('openOnWeb'))),
        ]),
      ),
    );
  }
}
