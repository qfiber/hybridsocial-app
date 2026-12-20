import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/branding.dart';
import '../core/device_notes.dart';
import '../core/models.dart';
import '../core/outbox.dart';
import '../core/social.dart';
import '../core/open_external.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'account_settings.dart';
import 'badges.dart';
import 'forms.dart';
import 'guest.dart';
import 'media_viewer.dart';
import 'messages_screen.dart';
import 'mute.dart';
import 'post_actions.dart';
import 'post_card.dart';
import 'timeline.dart';
import 'verification_screen.dart';
import 'widgets.dart';

class ProfileScreen extends StatelessWidget {
  final String accountId;
  final Account? initial;
  final bool asTab; // shown as the "Profile" tab, without a back button
  const ProfileScreen({super.key, required this.accountId, this.initial, this.asTab = false});

  @override
  Widget build(BuildContext context) {
    final body = ProfileView(accountId: accountId, initial: initial);
    if (asTab) return body;
    return Scaffold(appBar: AppBar(title: Text(initial?.name ?? '')), body: body);
  }
}

/// A profile laid out like the web's (ProfileHeader.svelte and
/// routes/(app)/[handle]/+page.svelte): a card with the banner, a round
/// avatar over it, the actions, name, bio, details and counts; then the
/// tabs Posts / Replies / Media, and Direct / Reactions on your own.
class ProfileView extends StatefulWidget {
  final String accountId;
  final Account? initial;
  const ProfileView({super.key, required this.accountId, this.initial});
  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  Account? _acc;
  Relationship? _rel;
  bool _busy = false;
  String _tab = 'posts';
  final _pins = PinnedTabs();
  bool _boostsUnsupported = false;

  /// Who of those you follow follows them.
  List<Account> _familiar = const [];

  /// Set when they asked to be vouched for and someone did.
  Vouches? _vouches;

  @override
  void initState() {
    super.initState();
    _acc = widget.initial;
    _load();
  }

  bool get _mine => widget.accountId == context.read<AppState>().active?.accountId;

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final a = await app.api.account(widget.accountId);
      if (!mounted) return;
      setState(() => _acc = a);
      if (app.guest) {
        setState(() => _rel = Relationship.fromJson(const {}));
      } else if (a.id == app.active?.accountId) {
        app.updateMe(a);
      } else {
        _loadVouches();
        final r = await app.api.relationship(a.id);
        if (mounted) setState(() => _rel = r);
        final known = await app.api.familiarFollowers(a.id);
        if (mounted) setState(() => _familiar = known);
      }
    } catch (_) {}
  }

  Future<void> _loadVouches() async {
    try {
      final v = await context.read<AppState>().api.vouches(widget.accountId);
      if (mounted) setState(() => _vouches = v.count > 0 ? v : null);
    } catch (_) {}
  }

  Future<void> _toggleFollow() async {
    if (needsAccount(context)) return;
    final app = context.read<AppState>();
    final old = _rel ?? Relationship();
    final on = !(_rel?.following ?? false) && !(_rel?.requested ?? false);
    setState(() => _busy = true);
    try {
      final r = await Outbox.toggle(app.active!, 'follow', widget.accountId, value: on, was: !on, call: () => app.api.follow(widget.accountId, on)) ??
          Relationship(following: on, followedBy: old.followedBy, blocking: old.blocking, muting: old.muting);
      if (mounted) setState(() => _rel = r);
    } catch (e) {
      if (mounted) toast(context, errorText(S.of(context), e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _menu() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final cs = Theme.of(context).colorScheme;
    final a = _acc!;
    final muting = _rel?.muting ?? false, blocking = _rel?.blocking ?? false;
    final remote = a.domain != null && a.domain != app.active?.domain;
    final me = app.active;
    final noBoosts = _rel?.mutingBoosts ?? (me != null && await HiddenBoosts.has(me, a.id));
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (remote && a.url != null)
            ListTile(leading: const Icon(Symbols.open_in_new), title: Text(s('viewRemote')), onTap: () => Navigator.pop(c, 'remote')),
          if (a.url != null) ListTile(leading: const Icon(Symbols.link), title: Text(s('copyLink')), onTap: () => Navigator.pop(c, 'copy')),
          // A request nobody has vouched for yet can't be seen, so this is always here.
          if (!remote && !a.isVerified && !a.isBot)
            ListTile(leading: const Icon(Symbols.verified), title: Text(s('profile.vouch')), onTap: () => Navigator.pop(c, 'vouch')),
          ListTile(
            leading: const Icon(Symbols.repeat),
            title: Text(s.f(noBoosts ? 'showBoosts' : 'hideBoosts', {'acct': a.acct})),
            onTap: () => Navigator.pop(c, 'boosts'),
          ),
          ListTile(
            leading: Icon(muting ? Symbols.volume_up : Symbols.volume_off, color: cs.error),
            title: Text(s.f(muting ? 'unmuteUser' : 'muteUser', {'acct': a.acct}), style: TextStyle(color: cs.error)),
            onTap: () => Navigator.pop(c, 'mute'),
          ),
          ListTile(
            leading: Icon(Symbols.block, color: cs.error),
            title: Text(s.f(blocking ? 'unblockUser' : 'blockUser', {'acct': a.acct}), style: TextStyle(color: cs.error)),
            onTap: () => Navigator.pop(c, 'block'),
          ),
          ListTile(
            leading: Icon(Symbols.flag, color: cs.error),
            title: Text(s('report'), style: TextStyle(color: cs.error)),
            onTap: () => Navigator.pop(c, 'report'),
          ),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice != 'remote' && choice != 'copy' && needsAccount(context)) return;
    final api = app.api;
    Future<void> run(Future<void> Function() f) async {
      try {
        await f();
        final r = await api.relationship(a.id);
        if (mounted) {
          setState(() => _rel = r);
          toast(context, s('done'));
        }
      } catch (e) {
        if (mounted) toast(context, errorText(S.of(context), e));
      }
    }

    switch (choice) {
      case 'remote':
        openExternal(Uri.tryParse(a.url!));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: a.url!));
        if (mounted) toast(context, s('copied'));
      case 'vouch':
        if (await vouchFor(context, a)) _loadVouches();
      case 'mute':
        if (muting) {
          run(() => api.muteAccount(a.id, false));
        } else {
          final how = await askMute(context, a.acct);
          if (how != null) run(() => api.muteAccount(a.id, true, lasting: how.$1));
        }
      case 'boosts':
        run(() async {
          await api.muteBoosts(a.id, !noBoosts);
          await HiddenBoosts.set(me!, a.id, !noBoosts);
        });
      case 'block':
        if (blocking || await _confirm(s.f('blockConfirm', {'acct': a.acct}))) run(() => api.blockAccount(a.id, !blocking));
      case 'report':
        showReportSheet(context, a);
    }
  }

  Future<bool> _confirm(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(S.of(c)('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(S.of(c)('continue'))),
          ],
        ),
      ) ==
      true;

  void _view(String url) => Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => MediaViewer(media: [Media(id: url, type: 'image', url: url)]), fullscreenDialog: true));

  static String _compact(int? n) {
    if (n == null) return '–';
    if (n < 1000) return '$n';
    if (n < 1000000) return '${(n / 1000).toStringAsFixed(n < 10000 ? 1 : 0).replaceAll('.0', '')}K';
    return '${(n / 1000000).toStringAsFixed(1).replaceAll('.0', '')}M';
  }

  Widget _familiarRow(S s, ColorScheme cs) {
    final more = _familiar.length - 2;
    final names = _familiar.take(2).map((a) => isolated(a.name)).join(s('listComma'));
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (c) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(s('familiarTitle'), style: Theme.of(c).textTheme.titleMedium)),
            for (final a in _familiar)
              AccountTile(a, onTap: () {
                Navigator.pop(c);
                Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: a.id, initial: a)));
              }),
          ]),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          for (final a in _familiar.take(3)) Padding(padding: const EdgeInsetsDirectional.only(end: 4), child: Avatar(a.avatarUrl, size: 24, fallback: a.name)),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              more > 0 ? s.f('familiarMore', {'names': names, 'n': more}) : s.f('familiar', {'names': names}),
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _card() {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final ex = BrandExtras.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final a = _acc;
    if (a == null) return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
    const banner = 150.0, avatar = 104.0;

    final Widget action;
    if (_mine) {
      action = OutlinedButton.icon(
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileEditPage()));
          _load();
        },
        icon: const Icon(Symbols.edit, size: 18),
        label: Text(s('editProfile')),
      );
    } else if (_rel == null) {
      action = const SizedBox(height: 40);
    } else {
      final following = _rel!.following, requested = _rel!.requested;
      action = Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton.outlined(onPressed: () => needsAccount(context) ? null : openChatWith(context, a), icon: const Icon(Symbols.mail, size: 20), tooltip: s('message')),
        const SizedBox(width: 6),
        IconButton.outlined(onPressed: _menu, icon: const Icon(Symbols.more_horiz, size: 20), tooltip: s('more')),
        const SizedBox(width: 6),
        if (following || requested)
          OutlinedButton(
            onPressed: _busy ? null : _toggleFollow,
            child: Text(requested ? s('requested') : s('followingBtn')),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(gradient: ex.gradient, borderRadius: BorderRadius.circular(99)),
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: Colors.white, shadowColor: Colors.transparent),
              onPressed: _busy ? null : _toggleFollow,
              child: Text(s('follow')),
            ),
          ),
      ]);
    }

    // A count the account hides can't be opened.
    Widget stat(int? n, String label, {VoidCallback? onTap}) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 12),
          child: InkWell(
            onTap: n == null ? null : onTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_compact(n), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                Text(label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
        );
    void people(bool followers) => Navigator.push(context, MaterialPageRoute(builder: (_) => ConnectionsScreen(account: a, followers: followers)));
    Widget metaRow(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            Icon(icon, size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Flexible(child: Text(text, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant))),
          ]),
        );

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: dark ? null : const [BoxShadow(color: Color(0x14191C1D), blurRadius: 16, offset: Offset(0, 4))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: banner + 56,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: banner,
              child: GestureDetector(
                onTap: a.headerUrl == null ? null : () => _view(a.headerUrl!),
                child: a.headerUrl != null
                    ? NetImage(a.headerUrl!, fit: BoxFit.cover, fallback: DecoratedBox(decoration: BoxDecoration(gradient: ex.gradient)))
                    : DecoratedBox(decoration: BoxDecoration(gradient: ex.gradient)),
              ),
            ),
            PositionedDirectional(
              start: 16,
              top: banner - 56,
              child: GestureDetector(
                onTap: a.avatarUrl == null ? null : () => _view(a.avatarUrl!),
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: cs.surfaceContainerLowest, width: 4),
                    boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 4))],
                  ),
                  child: Avatar(a.avatarUrl, size: avatar, fallback: a.name),
                ),
              ),
            ),
            PositionedDirectional(end: 12, top: banner + 10, child: action),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(a.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
              AccountBadges(a, size: 20),
              if (a.isLocked) Padding(padding: const EdgeInsetsDirectional.only(start: 6), child: Icon(Symbols.lock, size: 18, color: cs.onSurfaceVariant)),
              if (a.isBot && !a.badges.any((b) => b.type == 'bot')) Padding(padding: const EdgeInsetsDirectional.only(start: 6), child: Icon(Symbols.smart_toy, size: 18, color: cs.onSurfaceVariant)),
            ]),
            const SizedBox(height: 2),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
              Text(a.acct, style: TextStyle(color: cs.onSurfaceVariant), textDirection: TextDirection.ltr),
              if (_rel?.followedBy ?? false)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(6)),
                  child: Text(s('followsYou'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                ),
            ]),
            if (a.bioHtml != null && a.bioHtml!.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: HtmlBody(a.bioHtml!, onLink: (u) => openLink(context, u), style: const TextStyle(fontSize: 15, height: 1.5)),
              ),
            if (a.location != null) metaRow(Symbols.location_on, a.location!),
            if (a.createdAt != null)
              metaRow(Symbols.calendar_month,
                  s.f('joined', {'date': MaterialLocalizations.of(context).formatMediumDate(a.createdAt!)})),
            if (a.fields.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(children: [
                  for (final (k, v) in a.fields)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: 110, child: Text(k, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant))),
                        Expanded(child: HtmlBody(v, onLink: (u) => openLink(context, u), style: const TextStyle(fontSize: 13))),
                      ]),
                    ),
                ]),
              ),
            if (_vouches case final v?) VouchBanner(account: a, vouches: v, onVouched: _loadVouches),
            if (_familiar.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: _familiarRow(s, cs)),
            const SizedBox(height: 14),
            Wrap(children: [
              stat(a.postCount, s('posts')),
              stat(a.followingCount, s('following'), onTap: () => people(false)),
              stat(a.followersCount, s('followers'), onTap: () => people(true)),
            ]),
          ]),
        ),
      ]),
    );
  }

  List<(String, String)> _tabs(S s) => [
        ('posts', s('posts')),
        ('replies', s('tabReplies')),
        ('boosts', s('tabBoosts')),
        ('media', s('tabMedia')),
        if (_mine) ('direct', s('tabDirect')),
        if (_mine) ('reactions', s('tabReactions')),
      ];

  Widget _tabBar(S s) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          for (final (k, label) in _tabs(s))
            InkWell(
              onTap: () {
                if (k == _tab) return;
                _pins.turn();
                setState(() => _tab = k);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: _tab == k ? cs.primary : Colors.transparent, width: 2.5)),
                ),
                child: Text(label,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _tab == k ? cs.primary : cs.onSurfaceVariant)),
              ),
            ),
        ]),
      ),
    );
  }

  /// The Posts tab starts with the pinned posts, as on the web.
  Future<ResultPage<Post>> _loadPage(Api api, String? maxId) async {
    final id = widget.accountId;
    if (_tab == 'reactions') return api.favourites(maxId: maxId);
    final page = await api.accountPosts(id, maxId: maxId, filter: _tab);
    // An older server ignores the filter and sends everything.
    if (_tab == 'replies' && page.items.any((p) => p.parentId == null)) return _repliesPage(api, maxId);
    if (_tab == 'boosts' && page.items.any((p) => p.boostedBy == null)) {
      if (mounted) setState(() => _boostsUnsupported = true);
      return ResultPage(const [], null);
    }
    if (_tab != 'posts' || maxId != null) return page;
    try {
      final pinned = (await api.accountPosts(id, filter: 'pinned')).items;
      for (final p in pinned) {
        p.isPinned = true;
      }
      final ids = {for (final p in pinned) p.id};
      return ResultPage([...pinned, ...page.items.where((p) => !ids.contains(p.id))], page.nextMaxId);
    } catch (_) {
      return page;
    }
  }

  /// Replies only, for servers without `only_replies`: takes the replies
  /// out of the full list, reading on (up to 5 pages a call) until
  /// some turn up, so a page of plain posts doesn't look like the end.
  Future<ResultPage<Post>> _repliesPage(Api api, String? maxId) async {
    var cursor = maxId;
    for (var i = 0; i < 5; i++) {
      final page = await api.accountPosts(widget.accountId, maxId: cursor);
      final replies = page.items.where((p) => p.parentId != null).toList();
      if (replies.isNotEmpty || page.nextMaxId == null || page.items.isEmpty) return ResultPage(replies, replies.isEmpty ? null : page.nextMaxId);
      cursor = page.nextMaxId;
    }
    return ResultPage(const [], null);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return _pins.watch(PagedList<Post>(
      key: ValueKey('${widget.accountId}|$_tab'),
      header: _pins.card(_card()),
      pinned: _pins.bar(_tabBar(s)),
      startAt: _pins.start,
      load: (m) => _loadPage(api, m),
      empty: Padding(
        padding: const EdgeInsets.all(40),
        child: Center(
          child: Text(
            _tab != 'boosts'
                ? s('noPostsYet')
                : _boostsUnsupported
                    ? s('boostsNeedServer')
                    : s('noBoostsYet'),
            textAlign: TextAlign.center,
          ),
        ),
      ),
      itemBuilder: (c, p, remove) => PostCard(key: ValueKey(p.id), post: p, onDeleted: remove),
    ));
  }
}

/// Who follows an account, or whom it follows, loading more on the way down.
class ConnectionsScreen extends StatelessWidget {
  final Account account;
  final bool followers;
  const ConnectionsScreen({super.key, required this.account, required this.followers});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(followers ? 'followers' : 'following')),
          Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
        ]),
      ),
      body: ContentWidth(
        child: PagedList<Account>(
          load: (after) => api.connectionsPage(account.id, followers: followers, after: after),
          idOf: (a) => a.id,
          itemBuilder: (_, a, _) => AccountTile(a),
          empty: Notice(icon: Symbols.group, text: s(followers ? 'noFollowers' : 'noFollowing')),
        ),
      ),
    );
  }
}
