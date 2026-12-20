import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'live_area.dart';
import 'timeline.dart';
import 'widgets.dart';

/// The account's lists: feeds of the people put in them.
class ListsScreen extends StatefulWidget {
  const ListsScreen({super.key});
  @override
  State<ListsScreen> createState() => _ListsScreenState();
}

class _ListsScreenState extends State<ListsScreen> {
  final key = GlobalKey<LoadedState<List<UserList>>>();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text(s('lists'))),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        icon: const Icon(Symbols.add),
        label: Text(s('listNew')),
        onPressed: () async {
          final name = await askText(context, s('listNew'), hint: s('listName'), action: s('create'), max: 100);
          if (name == null || !context.mounted) return;
          if (await attempt(context, () => api.createList(name))) key.currentState?.reload();
        },
      ),
      body: ContentWidth(
        child: Loaded(
          key: key,
          load: api.lists,
          builder: (c, lists, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.only(top: 8, bottom: 96), children: [
              if (lists.isEmpty) Notice(icon: Symbols.list_alt, text: s('listsEmpty')),
              for (final l in lists)
                ListTile(
                  leading: const CircleAvatar(child: Icon(Symbols.list_alt)),
                  title: Text(l.name),
                  subtitle: Text(s.f('members', {'n': l.members})),
                  onTap: () async {
                    await Navigator.push(c, MaterialPageRoute(builder: (_) => ListScreen(list: l)));
                    reload();
                  },
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

class ListScreen extends StatefulWidget {
  final UserList list;
  const ListScreen({super.key, required this.list});
  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  late String _name = widget.list.name;
  int _version = 0;
  var _posts = GlobalKey<PagedListState<Post>>();
  final _subs = <StreamSubscription<Object?>>[];
  Set<String> _members = const {};

  /// The server sends nothing on a list's own stream. The account's stream has
  /// the posts of those it follows: the list's members among them show at once.
  @override
  void initState() {
    super.initState();
    final live = context.read<AppState>().live;
    _subs.add(live.events.listen((e) {
      final p = newPostOf(e);
      if (p != null && _members.contains(p.account.id)) _posts.currentState?.addLive(p);
    }));
    _subs.add(live.opened.listen((_) => _posts.currentState?.checkNew()));
    _readMembers();
  }

  @override
  void dispose() {
    for (final x in _subs) {
      x.cancel();
    }
    super.dispose();
  }

  Future<void> _readMembers() async {
    try {
      final l = await context.read<AppState>().api.listMembers(widget.list.id);
      _members = {for (final a in l) a.id};
    } catch (e) {
      debugPrint('list members: $e');
    }
  }

  Future<void> _menu(String choice) async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    if (choice == 'members') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ListMembersScreen(id: widget.list.id)));
      if (!mounted) return;
      _readMembers();
      setState(() {
        _version++;
        _posts = GlobalKey();
      });
    } else if (choice == 'rename') {
      final name = await askText(context, s('listRename'), initial: _name, max: 100);
      if (name == null || !mounted) return;
      if (await attempt(context, () => api.renameList(widget.list.id, name)) && mounted) setState(() => _name = name);
    } else if (await confirm(context, s.f('listDeleteConfirm', {'name': _name}), s('delete'))) {
      if (mounted && await attempt(context, () => api.deleteList(widget.list.id)) && mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text(_name), actions: [
        IconButton(tooltip: s('listMembers'), icon: const Icon(Symbols.group), onPressed: () => _menu('members')),
        PopupMenuButton<String>(
          onSelected: _menu,
          itemBuilder: (_) => [
            PopupMenuItem(value: 'rename', child: Text(s('listRename'))),
            PopupMenuItem(value: 'delete', child: Text(s('listDelete'))),
          ],
        ),
      ]),
      // A new list after its members changed.
      body: KeyedSubtree(
        key: ValueKey(_version),
        child: PostList(
          listKey: _posts,
          place: 'home',
          load: (m) => api.listTimeline(widget.list.id, maxId: m),
          empty: Notice(icon: Symbols.list_alt, text: s('listNoPosts')),
        ),
      ),
    );
  }
}

class ListMembersScreen extends StatelessWidget {
  final String id;
  const ListMembersScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    final api = app.api;
    return Scaffold(
      appBar: AppBar(title: Text(s('listMembers'))),
      body: ContentWidth(
        child: Loaded(
          load: () => api.listMembers(id),
          builder: (c, people, reload) => ListView(children: [
            ListTile(
              leading: const Icon(Symbols.person_add),
              title: Text(s('addPeople')),
              onTap: () async {
                final a = await pickAccount(c, title: s('addPeople'), suggest: () => api.connections(app.active!.accountId, followers: false), except: {for (final p in people) p.id});
                if (a == null || !c.mounted) return;
                if (await attempt(c, () => api.addToList(id, a.id))) reload();
              },
            ),
            const Divider(),
            if (people.isEmpty) Notice(icon: Symbols.group, text: s('listNoMembers')),
            for (final p in people)
              AccountTile(
                p,
                key: ValueKey(p.id),
                trailing: TextButton(
                  onPressed: () async {
                    if (await attempt(c, () => api.removeFromList(id, p.id))) reload();
                  },
                  child: Text(s('remove')),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
