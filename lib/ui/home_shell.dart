import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/auth.dart';
import '../core/branding.dart';
import '../core/incoming.dart';
import '../core/models.dart';
import '../core/notify.dart';
import '../core/outbox.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'desktop.dart';
import 'drafts_screen.dart';
import 'explore_screen.dart';
import 'feed_tabs.dart';
import 'groups_screen.dart';
import 'lists_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'onboarding.dart';
import 'post_card.dart' show acctOfLink, openLink;
import 'pages_screen.dart';
import 'profile_screen.dart';
import 'settings_screen.dart';
import 'stories.dart';
import 'streams_screen.dart';
import 'timeline.dart';
import 'web_icons.dart';
import 'updates_section.dart';
import 'welcome_screen.dart';
import 'waiting_screen.dart';
import 'widgets.dart';

/// Main screen after sign-in, laid out like the web app on a phone
/// (frontend/src/lib/components/layout/Header.svelte, BottomTabs.svelte):
///  * top bar: the server's logo at the start; search, bell, avatar at the end;
///  * bottom bar, icons only: Home, Explore, a round "+", Streams, More.
/// Each tab keeps its own page stack, so a post or profile opened from a
/// feed shows above the bottom bar, as on the web; the composer and the
/// media viewer still cover the whole screen.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0; // 0 home, 1 explore, 2 streams, 3 the sections

  /// What "More", the bell and the account menu open has pages of its own, so
  /// that each tab still shows what it did. They come to the front when a page
  /// is put there, and go when the last one is closed.
  static const _sections = 3;

  /// The tab to go back to from them.
  int _before = 0;
  late var _stack = _SectionStack(_onSections);

  void _onSections(bool open) {
    if (!mounted || open == (_tab == _sections)) return;
    setState(() {
      if (open) _before = _tab;
      _tab = open ? _sections : _before;
    });
  }

  /// Where a section opens: on top while they are in front, else afresh.
  Future<NavigatorState?> _sectionNav() async {
    if (_navs[_sections].currentState == null) {
      setState(() => _opened.add(_sections));
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return null;
    }
    final nav = _navs[_sections].currentState;
    // A page with unsaved changes stays, under the new one.
    if (_tab != _sections && _stack.top?.popDisposition == RoutePopDisposition.pop) nav?.popUntil((r) => r.isFirst);
    return nav;
  }

  /// The pages of one account. New keys when it changes ([_keysFor]): Flutter
  /// would otherwise move the old account's pages under the new one.
  var _home = GlobalKey<TabbedFeedState>();
  var _explore = GlobalKey<ExploreViewState>();
  var _streams = GlobalKey<StreamsViewState>();
  var _navs = List.generate(4, (_) => GlobalKey<NavigatorState>());

  /// The tabs that were opened: the others aren't built, so they load nothing.
  final _opened = <int>{};
  String? _account;

  void _keysFor(String account) {
    if (_account != null && _account != account) {
      _home = GlobalKey();
      _explore = GlobalKey();
      _streams = GlobalKey();
      _navs = List.generate(4, (_) => GlobalKey());
      _stack = _SectionStack(_onSections);
      if (_tab == _sections) _tab = _before;
      _opened.clear();
    }
    _account = account;
  }

  final _unread = ValueNotifier<int>(0);
  final _unreadDms = ValueNotifier<int>(0);
  Timer? _poll, _soon;
  late final AppState _app;
  final _live = <StreamSubscription<Object?>>[];
  String? _liveAccount;
  int _ticks = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _app = context.read<AppState>()..addListener(_followAccount);
    _live.add(_app.live.events.listen((e) {
      if (e.name == 'notification' || e.name == 'chat.new_message' || e.name == 'chat.read') {
        // Several may come at once: count them together.
        _countSoon(const Duration(milliseconds: 800));
      }
    }));
    _live.add(_app.live.opened.listen((_) => _countSoon(Duration.zero)));
    NotificationsScreen.read.addListener(_refreshUnread);
    _followAccount();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _offerUnfinished();
      // A newer version, once a day, for copies not from a store.
      UpdatesSection.atStart(context, () => _push(const AboutPage()));
      final launched = Notify.takeLaunchTap();
      if (launched != null) _openTap(launched);
      Incoming.take().then((s) {
        if (s != null && mounted) _openShared(s);
      });
    });
    _live.add(Notify.taps.stream.listen(_openTap));
    _live.add(Incoming.shared.listen(_openShared));
    _startPolling();
  }

  /// The stream tells of new ones; polling remains for when it can't.
  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_app.live.connected || ++_ticks % 10 == 0) _refreshUnread();
    });
  }

  /// Counts once for everything that asks within [wait].
  void _countSoon(Duration wait) {
    _soon?.cancel();
    _soon = Timer(wait, _refreshUnread);
  }

  /// The stream counts when it opens; this is for when it doesn't.
  static const _streamOpens = Duration(seconds: 2);

  /// When the preferences and filters were last read.
  DateTime _checked = DateTime.now();

  /// The app was closed while a post was being written.
  void _offerUnfinished() {
    final account = _app.active?.key;
    final left = account == null ? null : Outbox.items(account).where((i) => i.why == 'editing').lastOrNull;
    if (left == null || !mounted) return;
    final s = S.of(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(s('unfinishedPost')),
      duration: const Duration(seconds: 12),
      action: SnackBarAction(label: s('resume'), onPressed: () => mounted ? editWaiting(context, left) : null),
    ));
  }

  /// One live stream, for the account on screen.
  void _followAccount() {
    final key = _app.active?.key;
    if (key == _liveAccount) return;
    _liveAccount = key;
    if (key == null) return _app.live.stop();
    _app.live.start();
    _countSoon(_streamOpens);
    _welcome();
  }

  /// A new account's first steps, unless something else is open over Home:
  /// then they wait for the app's next return.
  Future<void> _welcome() async {
    final s = _app.active;
    if (s == null || _app.guest) return;
    final me = await Onboarding.due(_app.api, s);
    if (me == null || !mounted || _app.active?.key != s.key) return;
    final root = Navigator.of(context, rootNavigator: true);
    if (!root.canPop()) root.push(MaterialPageRoute(builder: (_) => OnboardingScreen(me: me), fullscreenDialog: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startPolling();
      _countSoon(_streamOpens);
      if (_app.signedIn && !_app.live.connected) _app.live.start();
      _app.sendWaiting();
      _welcome();
      // Preferences may have been changed on the web meanwhile.
      if (DateTime.now().difference(_checked) < const Duration(minutes: 5)) return;
      _checked = DateTime.now();
      _app.refreshCaps();
      _app.refreshFilters();
    } else if (state == AppLifecycleState.paused) {
      // In the background, push and the periodic check take over.
      _app.live.stop();
      _poll?.cancel();
      _soon?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _soon?.cancel();
    _app.removeListener(_followAccount);
    NotificationsScreen.read.removeListener(_refreshUnread);
    for (final s in _live) {
      s.cancel();
    }
    // Out of the tree's teardown: stopping doesn't touch any widget.
    _app.live.stop();
    _unread.dispose();
    _unreadDms.dispose();
    super.dispose();
  }

  /// Something shared from another app: a link of a server opens in the app,
  /// the rest goes into a new post, from the account chosen for it.
  Future<void> _openShared(Shared shared) async {
    final link = shared.onlyLink;
    if (link != null) {
      final owner = _app.sessions.where((x) => x.domain == link.host).firstOrNull;
      if (owner != null || acctOfLink(link, _app.active?.domain) != null) {
        if (owner != null && owner.key != _app.active?.key && _app.active?.domain != link.host) {
          await _app.switchTo(owner);
          await WidgetsBinding.instance.endOfFrame;
        }
        final nav = await _sectionNav();
        if (mounted && nav != null) openLink(nav.context, link);
        return;
      }
    }
    final who = await _pickPoster();
    if (who == null || !mounted) return;
    if (who.key != _app.active?.key) {
      await _app.switchTo(who);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    final posted = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(
      builder: (_) => ComposeScreen(initialText: shared.text.isEmpty ? null : shared.text, initialFiles: shared.files),
      fullscreenDialog: true,
    ));
    if (posted == true) _home.currentState?.refresh();
  }

  /// With several accounts, which one posts what was shared.
  Future<Session?> _pickPoster() async {
    final all = _app.sessions;
    if (all.length < 2) return _app.active;
    final s = S.of(context);
    return showModalBottomSheet<Session>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(s('shareAs'), style: Theme.of(c).textTheme.titleMedium)),
          for (final x in all)
            ListTile(
              leading: Icon(x.key == _app.active?.key ? Symbols.radio_button_checked : Symbols.radio_button_unchecked),
              title: Text(x.label, textDirection: TextDirection.ltr),
              onTap: () => Navigator.pop(c, x),
            ),
        ]),
      ),
    );
  }

  /// A system notification was tapped: its account, then what it was about.
  Future<void> _openTap(NotificationTap t) async {
    final s = _app.sessions.where((x) => x.key == t.account).firstOrNull;
    if (s == null) return; // signed out since
    if (_app.active?.key != s.key) {
      await _app.switchTo(s);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    if (t.outbox) return _push(const WaitingScreen());
    AppNotification? n;
    if (t.id != null) {
      try {
        n = await _app.api.notification(t.id!);
        if (!n.read) _app.api.markRead(n.id).then((_) => _refreshUnread(), onError: (_) {});
      } catch (_) {}
    }
    final nav = mounted ? await _sectionNav() : null;
    if (!mounted || nav == null) return;
    n != null ? openNotification(nav.context, n) : openNotificationTarget(nav.context, type: t.type, targetType: t.targetType, targetId: t.targetId);
  }

  Future<void> _refreshUnread() async {
    try {
      final n = await _app.api.unreadNotifications();
      if (mounted) _unread.value = _inNotifications && _tab == _sections ? 0 : n;
    } catch (_) {}
    try {
      final l = await _app.api.conversations();
      if (mounted) _unreadDms.value = l.fold(0, (n, c) => n + c.unread);
    } catch (_) {}
  }

  NavigatorState? get _nav => _navs[_tab].currentState;

  /// Tapping the open tab goes back to its first page, then to the top.
  void _select(int i) {
    if (i == _tab) {
      final nav = _nav;
      if (nav != null && nav.canPop()) return nav.popUntil((r) => r.isFirst);
      if (i == 0) _home.currentState?.scrollToTop();
      if (i == 1) _explore.currentState?.scrollToTop();
      if (i == 2) _streams.currentState?.scrollToTop();
      return;
    }
    setState(() => _tab = i);
  }

  /// Back: inside the open tab first, then to Home, then out of the app.
  void _back() {
    final nav = _nav;
    if (nav != null && nav.canPop()) {
      nav.maybePop();
    } else if (_tab != 0) {
      setState(() => _tab = _tab == _sections ? _before : 0);
    } else {
      SystemNavigator.pop();
    }
  }

  /// F5, as in a browser: the newest of the open tab.
  void _reload() {
    if (_nav?.canPop() ?? true) return;
    if (_tab == 0) _home.currentState?.refresh();
    if (_tab == 1) _explore.currentState?.refresh();
    if (_tab == 2) _streams.currentState?.refresh();
  }

  /// Esc and the mouse's back button: never out of the app.
  void _backInside() {
    if (_nav?.canPop() ?? false) _back();
  }

  Future<void> _compose() async {
    final posted = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(builder: (_) => const ComposeScreen(), fullscreenDialog: true));
    if (posted == true) _home.currentState?.refresh();
  }

  void _search() {
    _navs[1].currentState?.popUntil((r) => r.isFirst);
    setState(() => _tab = 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _explore.currentState?.openSearch());
  }

  /// While the notifications are on screen, they count as seen.
  bool _inNotifications = false;

  Future<void> _openNotifications() async {
    _inNotifications = true;
    _unread.value = 0;
    try {
      await _push(NotificationsScreen(onSeen: _refreshUnread));
    } finally {
      _inNotifications = false;
    }
    _refreshUnread();
  }

  /// Opens a section's page, above the bottom bar.
  Future<void> _push(Widget page) async => (await _sectionNav())?.push(_tab == _sections ? MaterialPageRoute(builder: (_) => page) : _SectionRoute(builder: (_) => page));

  Future<void> _signOut() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final x = app.active!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(signOutText(s, x)),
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
    final waiting = Outbox.items(session.key).length;
    final items = <(String, String, int, VoidCallback)>[
      (WebIcons.profile, s('profile'), 0, () => _push(ProfileScreen(accountId: session.accountId))),
      (WebIcons.messages, s('messages'), _unreadDms.value, () => _push(const MessagesScreen())),
      (WebIcons.lists, s('lists'), 0, () => _push(const ListsScreen())),
      (WebIcons.groups, s('groups'), 0, () => _push(const GroupsScreen())),
      (WebIcons.pages, s('pages'), 0, () => _push(const PagesScreen())),
      (WebIcons.notifications, s('notifications'), _unread.value, _openNotifications),
      (WebIcons.bookmarks, s('bookmarks'), 0, () => _push(const BookmarksScreen())),
      (WebIcons.scheduled, s('scheduled'), 0, () => _push(const ScheduledScreen())),
      if (waiting > 0) (WebIcons.scheduled, s('outbox'), waiting, () => _push(const WaitingScreen())),
      (WebIcons.drafts, s('drafts'), 0, () => _push(const DraftsScreen())),
      (WebIcons.settings, s('settings'), 0, () => _push(const SettingsScreen())),
    ];
    final picked = await showModalBottomSheet<VoidCallback>(
      context: context,
      useRootNavigator: true,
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
        Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const WelcomeScreen(adding: true)));
      case 'signout':
        _signOut();
      case Session x:
        app.switchTo(x);
    }
  }

  /// The first page of tab [i], under the top bar.
  Widget _root(BuildContext context, int i) {
    if (i == _sections) return const Scaffold();
    final s = S.of(context);
    final page = switch (i) {
      0 => HomeFeed(
          feed: _home,
          tabs: [
            (kind: 'home', label: s('tabLatest'), icon: null),
            (kind: 'foryou', label: s('tabForYou'), icon: null),
            (kind: 'top', label: s('tabTop'), icon: null),
          ],
        ),
      1 => ExploreView(key: _explore),
      _ => StreamsView(key: _streams),
    };
    return Scaffold(
      appBar: _TopBar(
        unread: _unread,
        onLogo: () => _select(0),
        onSearch: _search,
        onBell: _openNotifications,
        onAvatar: _accountMenu,
      ),
      body: page,
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<AppState>().active!;
    _keysFor(session.key);
    _opened.add(_tab);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: PageKeys(
        keys: {
          const SingleActivator(LogicalKeyboardKey.f5): _reload,
          const SingleActivator(LogicalKeyboardKey.keyR, control: true): _reload,
          const SingleActivator(LogicalKeyboardKey.keyN, control: true): _compose,
          const SingleActivator(LogicalKeyboardKey.escape): _backInside,
        },
        child: Listener(
          onPointerDown: (e) {
            if (e.buttons & kBackMouseButton != 0) _backInside();
          },
          child: _scaffold(context, session),
        ),
      ),
    );
  }

  Widget _scaffold(BuildContext context, Session session) => Scaffold(
        // A new set of page stacks for each account.
        body: Column(children: [
          Expanded(
            child: KeyedSubtree(
              key: ValueKey(session.key),
              child: IndexedStack(index: _tab, children: [
                for (var i = 0; i < _navs.length; i++)
                  if (!_opened.contains(i)) const SizedBox.shrink() else
                  // Off in the tabs behind the open one: that is how a clip in
                  // Streams knows it can't be seen and pauses.
                  TickerMode(
                    enabled: i == _tab,
                    child: HeroControllerScope.none(
                      child: Navigator(
                        key: _navs[i],
                        observers: [if (i == _sections) _stack],
                        onGenerateInitialRoutes: (_, _) => [MaterialPageRoute(builder: (c) => _root(c, i))],
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          OfflineStrip(session.domain),
        ]),
        // Hidden while typing, so it doesn't ride up over the keyboard.
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : ListenableBuilder(
          listenable: Listenable.merge([_unread, _unreadDms]),
          builder: (_, _) => SystemBars(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            child: _BottomBar(
              index: _tab,
              moreBadge: _unread.value + _unreadDms.value,
              onSelect: _select,
              onCompose: _compose,
              onMore: _more,
            ),
          ),
        ),
      );
}

/// Tells when the first section's page comes, and when the last one goes.
class _SectionStack extends NavigatorObserver {
  final void Function(bool open) onChange;
  _SectionStack(this.onChange);

  Route<dynamic>? top, _root;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) {
      _root = route;
      return;
    }
    top = route;
    onChange(true);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _gone(previousRoute);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route == top) _gone(previousRoute);
  }

  void _gone(Route<dynamic>? now) {
    final empty = now == null || now == _root;
    top = empty ? null : now;
    if (empty) onChange(false);
  }
}

/// A section's first page: there is nothing under it to move away from.
class _SectionRoute<T> extends MaterialPageRoute<T> {
  _SectionRoute({required super.builder});
  @override
  Duration get transitionDuration => Duration.zero;

  // Its tab is gone at once when it closes, and animations stop in there.
  @override
  Duration get reverseTransitionDuration => Duration.zero;
}

/// The web's header: the server's logo at the start; search, the bell with
/// the unread count and your avatar at the end.
class _TopBar extends StatelessWidget implements PreferredSizeWidget {
  final ValueListenable<int> unread;
  final VoidCallback onLogo, onSearch, onBell;
  final void Function(BuildContext anchor) onAvatar;
  const _TopBar({required this.unread, required this.onLogo, required this.onSearch, required this.onBell, required this.onAvatar});

  @override
  Size get preferredSize => const Size.fromHeight(65);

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

    return AppBar(
      toolbarHeight: 64,
      automaticallyImplyLeading: false,
      backgroundColor: ex.header,
      titleSpacing: 12,
      shape: Border(bottom: BorderSide(color: cs.outlineVariant)),
      title: GestureDetector(
        onTap: onLogo,
        child: logo != null
            ? NetImage(logo, height: 34, width: 170, fit: BoxFit.contain, alignment: AlignmentDirectional.centerStart, fallback: Text(title))
            : Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: cs.primary), overflow: TextOverflow.ellipsis),
      ),
      actions: [
        roundButton(icon: Icon(Symbols.search, color: cs.onSurfaceVariant), tip: s('search'), onTap: onSearch),
        const SizedBox(width: 4),
        ValueListenableBuilder<int>(
          valueListenable: unread,
          builder: (_, n, _) => roundButton(
            icon: WebIcon(WebIcons.bell, size: 20, color: cs.onSurfaceVariant),
            tip: s('notifications'),
            onTap: onBell,
            badge: n,
          ),
        ),
        const SizedBox(width: 4),
        Builder(
          builder: (b) => roundButton(
            icon: Avatar(session.avatarUrl, size: 28, fallback: session.displayName ?? session.handle),
            tip: session.label,
            onTap: () => onAvatar(b),
          ),
        ),
        const SizedBox(width: 8),
      ],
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
          tab(WebIcons.more, s('more'), onMore, active: index == 3, badge: moreBadge),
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
