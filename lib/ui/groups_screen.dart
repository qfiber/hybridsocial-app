import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'deleted_screen.dart';
import 'feed_tabs.dart';
import 'forms.dart';
import 'live_area.dart';
import 'group_manage.dart';
import 'timeline.dart';
import 'widgets.dart';

/// The groups the account is in, and all the others to discover.
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key});
  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  int _tab = 0, _version = 0;
  String _query = '';
  Timer? _timer;
  final _search = TextEditingController();

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text(s('groups')), actions: [
        if (context.select((AppState a) => a.caps.staff))
          IconButton(tooltip: s('deletedGroups'), icon: const Icon(Symbols.restore_from_trash), onPressed: () => _open(const DeletedScreen(pages: false))),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        icon: const Icon(Symbols.add),
        label: Text(s('groupNew')),
        onPressed: () async {
          final g = await Navigator.push<Group>(context, MaterialPageRoute(builder: (_) => const GroupCreateScreen()));
          if (g != null && mounted) _open(GroupScreen(id: g.id, initial: g));
        },
      ),
      body: Column(children: [
        FeedPills(
          tabs: [(kind: 'mine', label: s('groupsMine'), icon: Symbols.groups), (kind: 'all', label: s('discover'), icon: Symbols.explore)],
          index: _tab,
          onSelect: (i) => setState(() => _tab = i),
        ),
        if (_tab == 1)
          ContentWidthBox(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: AutoDirection(
                controller: _search,
                builder: (dir) => TextField(
                  controller: _search,
                  textDirection: dir,
                  decoration: InputDecoration(hintText: s('searchGroups'), prefixIcon: const Icon(Symbols.search), isDense: true),
                  onChanged: (v) {
                    _timer?.cancel();
                    _timer = Timer(const Duration(milliseconds: 350), () => setState(() => _query = v.trim()));
                  },
                ),
              ),
            ),
          ),
        Expanded(
          child: ContentWidth(
            child: Loaded(
              key: ValueKey('$_tab|${_tab == 1 ? _query : ''}|$_version'),
              load: () => api.groups(mine: _tab == 0, query: _tab == 1 ? _query : ''),
              builder: (c, groups, reload) => RefreshIndicator(
                onRefresh: reload,
                child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                  if (groups.isEmpty) Notice(icon: Symbols.groups, text: s(_tab == 0 ? 'groupsEmpty' : 'empty')),
                  for (final g in groups)
                    ListTile(
                      key: ValueKey(g.id),
                      leading: Avatar(g.avatarUrl, size: 48, fallback: g.name),
                      title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        ['${s.f('members', {'n': g.members})} · ${s('gv_${g.visibility}')}', if (g.description.isNotEmpty) g.description].join('\n'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _open(GroupScreen(id: g.id, initial: g)),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class GroupScreen extends StatefulWidget {
  final String id;
  final Group? initial;
  const GroupScreen({super.key, required this.id, this.initial});
  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  late Group? _g = widget.initial;
  bool _fresh = false, _busy = false, _pending = false;
  Object? _error;
  String _tab = 'posts';
  final _pins = PinnedTabs();
  int _version = 0;

  /// The key of the list that shows now; another tab or version is another list.
  GlobalKey<PagedListState<Post>> _keyOf(String name) {
    if (name != _listName) {
      _listName = name;
      _list = GlobalKey();
    }
    return _list;
  }

  String? _listName;
  var _list = GlobalKey<PagedListState<Post>>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final g = await context.read<AppState>().api.group(widget.id);
      if (!mounted) return;
      setState(() {
        // Its posts may be readable now, or no longer.
        if (_fresh && _g?.isMember != g.isMember) _version++;
        _g = g;
        _fresh = true;
        _error = null;
        _pending = g.pending || (_pending && !g.isMember);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _membership() async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final g = _g!;
    if (g.isMember && !await confirm(context, s.f('leaveConfirm', {'name': g.name}), s('leave'))) return;
    if (!mounted) return;
    setState(() => _busy = true);
    await attempt(context, () async {
      if (g.isMember) {
        await api.leaveGroup(g.id);
      } else {
        _pending = !await api.joinGroup(g.id);
      }
    });
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _compose() async {
    final ok = await Navigator.of(context, rootNavigator: true)
        .push<bool>(MaterialPageRoute(builder: (_) => ComposeScreen(target: PostTarget.group(_g!.id, _g!.name)), fullscreenDialog: true));
    if (ok == true && mounted) setState(() => _version++);
  }

  Widget _card(S s, Group g) {
    final cs = Theme.of(context).colorScheme;
    final Widget action;
    if (!_fresh) {
      action = const SizedBox(height: 40);
    } else if (g.isMember) {
      action = Wrap(spacing: 8, children: [
        if (g.canModerate)
          FilledButton.tonalIcon(
            icon: const Icon(Symbols.settings, size: 18),
            label: Text(s('manage')),
            onPressed: () async {
              final gone = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => GroupManageScreen(group: g)));
              if (!mounted) return;
              gone == true ? Navigator.pop(context) : _load();
            },
          ),
        if (g.role != 'owner') OutlinedButton(onPressed: _busy ? null : _membership, child: Text(s('leave'))),
      ]);
    } else if (_pending) {
      action = OutlinedButton(onPressed: null, child: Text(s('pendingJoin')));
    } else {
      // Someone invited can join an invite-only group; the server says no to
      // anyone else.
      action = FilledButton(
        onPressed: _busy ? null : _membership,
        child: Text(s(g.joinPolicy == 'open' || g.joinPolicy == 'invite_only' ? 'join' : 'askJoin')),
      );
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(color: cs.surfaceContainerLowest, borderRadius: BorderRadius.circular(16), border: Border.all(color: cs.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (g.headerUrl != null) NetImage(g.headerUrl!, height: 120, fit: BoxFit.cover, fallback: SizedBox(height: 120, child: ColoredBox(color: cs.primaryContainer))),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Avatar(g.avatarUrl, size: 64, fallback: g.name),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(g.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text('${s.f('members', {'n': g.members})} · ${s('gv_${g.visibility}')}', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ]),
              ),
            ]),
            if (g.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(g.description, maxLines: 3, overflow: TextOverflow.ellipsis, textDirection: textDirectionOf(g.description), style: const TextStyle(height: 1.5)),
              ),
            const SizedBox(height: 12),
            action,
          ]),
        ),
      ]),
    );
  }

  Widget _tabBar(S s) => ChipTabs(
        tabs: [('posts', s('posts')), ('media', s('tabMedia')), ('members', s('membersTab')), ('about', s('aboutTab'))],
        selected: _tab,
        onSelect: (t) {
          if (t == _tab) return;
          _pins.turn();
          setState(() => _tab = t);
        },
      );

  /// The posts with pictures, video or sound: the server has no such filter,
  /// so it reads on (up to 5 pages a call) until some turn up.
  Future<ResultPage<Post>> _media(String? maxId) async {
    final api = context.read<AppState>().api;
    var cursor = maxId;
    for (var i = 0; i < 5; i++) {
      final page = await api.groupTimeline(widget.id, maxId: cursor);
      final found = [for (final p in page.items) if (p.media.isNotEmpty) p];
      if (found.isNotEmpty || page.nextMaxId == null) return ResultPage(found, page.nextMaxId);
      cursor = page.nextMaxId;
    }
    return ResultPage(const [], null);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final g = _g;
    final Widget body;
    if (g == null) {
      body = _error == null ? const Center(child: CircularProgressIndicator()) : Notice(icon: Symbols.cloud_off, text: '${s('error')}\n${errorText(s, _error!)}', onRetry: _load);
    } else if (_tab == 'members' || _tab == 'about') {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ContentWidth(
          child: PinnedPage(
            key: ValueKey(_tab),
            card: _pins.card(_card(s, g)),
            tabs: _pins.bar(_tabBar(s)),
            startAt: _pins.start,
            child: _tab == 'about'
                ? _About(g: g)
                : Loaded(
                    key: ValueKey(_version),
                    load: () => api.groupMembers(g.id),
                    builder: (_, l, _) => Column(children: [
                      for (final m in l)
                        if (m.account != null) AccountTile(m.account!, trailing: m.role == 'member' ? null : Chip(label: Text(s('role_${m.role}')), visualDensity: VisualDensity.compact)),
                    ]),
                  ),
          ),
        ),
      );
    } else if (_fresh && !g.isMember && g.visibility == 'private') {
      body = ContentWidth(child: ListView(children: [_card(s, g), _tabBar(s), Notice(icon: Symbols.lock, text: s('groupMembersOnly'))]));
    } else {
      final name = '$_tab|$_version', list = _keyOf(name);
      final posts = PostList(
        key: ValueKey(name),
        listKey: list,
        place: 'public',
        header: _pins.card(_card(s, g)),
        pinned: _pins.bar(_tabBar(s)),
        startAt: _pins.start,
        load: _tab == 'media' ? _media : (m) => api.groupTimeline(g.id, maxId: m),
        empty: Notice(icon: Symbols.forum, text: s('noPostsYet')),
      );
      body = LivePosts(path: _fresh && _tab == 'posts' ? '/api/v1/streaming/group/${g.id}' : null, list: list, child: posts);
    }
    return Scaffold(
      appBar: AppBar(title: Text(g?.name ?? '')),
      floatingActionButton: g != null && g.isMember && (_tab == 'posts' || _tab == 'media')
          ? FloatingActionButton(heroTag: null, tooltip: s('compose'), onPressed: _compose, child: const Icon(Symbols.edit))
          : null,
      body: _pins.watch(body),
    );
  }
}

class _About extends StatelessWidget {
  final Group g;
  const _About({required this.g});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    Widget row(IconData icon, String title, String value) => ListTile(leading: Icon(icon), title: Text(title), subtitle: Text(value));
    return FormSection(children: [
      if (g.description.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text(g.description, textDirection: textDirectionOf(g.description), style: const TextStyle(height: 1.6))),
      row(g.visibility == 'private' ? Symbols.lock : Symbols.public, s('groupVisibility'), s('gv_${g.visibility}')),
      row(Symbols.login, s('joinPolicy'), s('jp_${g.joinPolicy}')),
      row(Symbols.hub, s('federation'), s('fm_${g.federation}')),
      if (g.createdAt != null) row(Symbols.calendar_month, s.f('memberSince', {'date': MaterialLocalizations.of(context).formatMediumDate(g.createdAt!)}), s.f('members', {'n': g.members})),
    ]);
  }
}

class GroupCreateScreen extends StatefulWidget {
  const GroupCreateScreen({super.key});
  @override
  State<GroupCreateScreen> createState() => _GroupCreateScreenState();
}

class _GroupCreateScreenState extends State<GroupCreateScreen> {
  final _name = TextEditingController(), _description = TextEditingController();
  String _visibility = 'public', _join = 'open', _federation = 'local_only';
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final s = S.of(context);
    if (_name.text.trim().isEmpty) return toast(context, s('nameRequired'));
    setState(() => _busy = true);
    Group? g;
    await attempt(context, () async {
      g = await context.read<AppState>().api.createGroup({
        'name': _name.text.trim(),
        'description': _description.text.trim(),
        'visibility': _visibility,
        'join_policy': _join,
        'federation_mode': _visibility == 'private' ? 'local_only' : _federation,
      });
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (g != null) Navigator.pop(context, g);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s('groupNew'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          FormSection(children: [
            FormInput(_name, s('name'), max: 100),
            FormInput(_description, s('description'), max: 1200, lines: 3),
            ChoiceTile<String>(
              title: s('groupVisibility'),
              value: _visibility,
              options: [for (final v in const ['public', 'private']) (v, s('gv_$v'))],
              onChanged: (v) => setState(() => _visibility = v),
            ),
            ChoiceTile<String>(
              title: s('joinPolicy'),
              value: _join,
              options: [for (final v in const ['open', 'approval', 'invite_only']) (v, s('jp_$v'))],
              onChanged: (v) => setState(() => _join = v),
            ),
            if (_visibility != 'private')
              ChoiceTile<String>(
                title: s('federation'),
                help: s('federationPermanent'),
                value: _federation,
                options: [for (final v in const ['local_only', 'public_federated']) (v, s('fm_$v'))],
                onChanged: (v) => setState(() => _federation = v),
              ),
          ]),
          Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: _busy ? null : _create, child: Text(s('create')))),
        ]),
      ),
    );
  }
}
