import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart' show formatWhen;
import 'forms.dart';
import 'post_screen.dart';
import 'widgets.dart';

/// Running a group (GroupManageModal.svelte): its details, members, requests,
/// invites, joining conditions, reports, and deleting it. Pops true when the
/// group is gone.
class GroupManageScreen extends StatelessWidget {
  final Group group;
  const GroupManageScreen({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final g = group;
    final asks = g.joinPolicy == 'approval' || g.joinPolicy == 'screening';
    void open(String title, Widget body) =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: ContentWidth(child: body))));
    Widget row(IconData icon, String title, Widget body) =>
        ListTile(leading: Icon(icon), title: Text(title), trailing: const Icon(Symbols.chevron_right), onTap: () => open(title, body));
    return Scaffold(
      appBar: AppBar(title: Text(s('manage'))),
      body: ContentWidth(
        child: ListView(children: [
          FormSection(title: g.name, children: [
            if (g.canManage) row(Symbols.tune, s('general'), _General(id: g.id)),
            row(Symbols.group, s('membersTab'), _Members(group: g)),
            if (asks) row(Symbols.how_to_reg, s('applications'), _Applications(id: g.id)),
            row(Symbols.mail, s('invites'), _Invites(id: g.id)),
            if (g.canManage && asks) row(Symbols.checklist, s('screening'), _Screening(id: g.id)),
            row(Symbols.flag, s('reports'), _Reports(id: g.id)),
          ]),
          if (g.role == 'owner')
            FormSection(children: [
              ListTile(
                leading: Icon(Symbols.delete, color: Theme.of(context).colorScheme.error),
                title: Text(s('danger'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () async {
                  final ok = await askText(context, s.f('deleteGroupConfirm', {'name': g.name}), mustBe: g.name, action: s('delete'));
                  if (ok == null || !context.mounted) return;
                  if (await attempt(context, () => context.read<AppState>().api.deleteGroup(g.id)) && context.mounted) Navigator.pop(context, true);
                },
              ),
            ]),
        ]),
      ),
    );
  }
}

class _General extends StatelessWidget {
  final String id;
  const _General({required this.id});
  @override
  Widget build(BuildContext context) => Loaded(load: () => context.read<AppState>().api.group(id), builder: (_, g, _) => _GeneralForm(g: g));
}

class _GeneralForm extends StatefulWidget {
  final Group g;
  const _GeneralForm({required this.g});
  @override
  State<_GeneralForm> createState() => _GeneralFormState();
}

class _GeneralFormState extends State<_GeneralForm> {
  late final _name = TextEditingController(text: widget.g.name);
  late final _description = TextEditingController(text: widget.g.description);
  late String _visibility = widget.g.visibility, _join = widget.g.joinPolicy;
  late String? _avatar = widget.g.avatarUrl, _header = widget.g.headerUrl;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = S.of(context);
    if (_name.text.trim().isEmpty) return toast(context, s('nameRequired'));
    setState(() => _busy = true);
    await attempt(
      context,
      () => context.read<AppState>().api.updateGroup(widget.g.id, {'name': _name.text.trim(), 'description': _description.text.trim(), 'visibility': _visibility, 'join_policy': _join}),
      done: s('saved'),
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListView(children: [
      FormSection(children: [
        PictureEditor(
          avatarUrl: _avatar,
          headerUrl: _header,
          name: _name.text,
          onPicked: (url, {required header}) async {
            await context.read<AppState>().api.updateGroup(widget.g.id, {header ? 'header_url' : 'avatar_url': url});
            if (mounted) setState(() => header ? _header = url : _avatar = url);
          },
        ),
        FormInput(_name, s('name'), max: 100),
        FormInput(_description, s('description'), max: 1200, lines: 3),
        ChoiceTile<String>(
          title: s('groupVisibility'),
          value: _visibility,
          options: [for (final v in {'public', 'private', widget.g.visibility}) (v, s('gv_$v'))],
          onChanged: (v) => setState(() => _visibility = v),
        ),
        ChoiceTile<String>(
          title: s('joinPolicy'),
          value: _join,
          options: [for (final v in const ['open', 'approval', 'screening', 'invite_only']) (v, s('jp_$v'))],
          onChanged: (v) => setState(() => _join = v),
        ),
      ]),
      Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: _busy ? null : _save, child: Text(s('save')))),
    ]);
  }
}

class _Members extends StatelessWidget {
  final Group group;
  const _Members({required this.group});

  static const _rank = {'owner': 3, 'admin': 2, 'moderator': 1, 'member': 0};

  Future<void> _menu(BuildContext context, GroupMember m, Future<void> Function() reload) async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final name = m.account?.name ?? '';
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (group.canManage)
            for (final r in const ['admin', 'moderator', 'member'])
              // Only the owner makes admins.
              if (r != m.role && (r != 'admin' || group.role == 'owner'))
                ListTile(leading: const Icon(Symbols.manage_accounts), title: Text('${s('changeRole')}: ${s('role_$r')}'), onTap: () => Navigator.pop(c, 'role:$r')),
          ListTile(leading: const Icon(Symbols.do_not_disturb_on), title: Text(s('restrict')), onTap: () => Navigator.pop(c, 'restrict')),
          if (m.restrictions.isNotEmpty) ListTile(leading: const Icon(Symbols.lock_open), title: Text(s('unrestrict')), onTap: () => Navigator.pop(c, 'unrestrict')),
          ListTile(leading: Icon(Symbols.block, color: Theme.of(c).colorScheme.error), title: Text(s('ban'), style: TextStyle(color: Theme.of(c).colorScheme.error)), onTap: () => Navigator.pop(c, 'ban')),
        ]),
      ),
    );
    if (choice == null || !context.mounted) return;
    bool ok;
    if (choice.startsWith('role:')) {
      ok = await attempt(context, () => api.setGroupRole(group.id, m.id, choice.substring(5)));
    } else if (choice == 'unrestrict') {
      ok = await attempt(context, () => api.unrestrictMember(group.id, m.id));
    } else if (choice == 'ban') {
      if (!await confirm(context, s.f('banConfirm', {'name': name}), s('ban')) || !context.mounted) return;
      ok = await attempt(context, () => api.banFromGroup(group.id, m.id));
    } else {
      final v = await showDialog<({Set<String> actions, Duration? lasts, String reason})>(context: context, builder: (_) => _RestrictDialog(member: m));
      if (v == null || !context.mounted) return;
      ok = await attempt(
        context,
        () => api.restrictMember(group.id, m.id, actions: v.actions.toList(), until: v.lasts == null ? null : DateTime.now().add(v.lasts!), reason: v.reason),
      );
    }
    if (ok) reload();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    return Loaded(
      load: () => app.api.groupMembers(group.id),
      builder: (c, l, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(children: [
          for (final m in l)
            if (m.account != null)
              AccountTile(
                m.account!,
                key: ValueKey(m.id),
                note: [
                  s('role_${m.role}'),
                  if (m.restrictions.isNotEmpty)
                    '${s('restricted')}: ${[for (final r in m.restrictions) s('r_$r')].join('، ')} (${m.until == null ? s('untilLifted') : formatWhen(c, m.until!)})',
                ].join(' · '),
                // Only those below the viewer's own rank.
                trailing: m.account!.id == app.active?.accountId || (_rank[m.role] ?? 0) >= (_rank[group.role] ?? 0)
                    ? null
                    : IconButton(tooltip: s('more'), icon: const Icon(Symbols.more_vert), onPressed: () => _menu(c, m, reload)),
              ),
        ]),
      ),
    );
  }
}

class _RestrictDialog extends StatefulWidget {
  final GroupMember member;
  const _RestrictDialog({required this.member});
  @override
  State<_RestrictDialog> createState() => _RestrictDialogState();
}

class _RestrictDialogState extends State<_RestrictDialog> {
  late final _actions = {...widget.member.restrictions};
  final _reason = TextEditingController();
  String _lasts = 'untilLifted';
  static const _durations = {'untilLifted': null, 'h1': Duration(hours: 1), 'd1': Duration(days: 1), 'w1': Duration(days: 7), 'mo1': Duration(days: 30)};

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      title: Text('${s('restrict')}: ${widget.member.account?.name ?? ''}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final a in const ['post', 'comment', 'react'])
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s('r_$a')),
              value: _actions.contains(a),
              onChanged: (v) => setState(() => v == true ? _actions.add(a) : _actions.remove(a)),
            ),
          DropdownButton<String>(
            isExpanded: true,
            value: _lasts,
            items: [for (final k in _durations.keys) DropdownMenuItem(value: k, child: Text(s(k)))],
            onChanged: (v) => setState(() => _lasts = v!),
          ),
          AutoDirection(
            controller: _reason,
            builder: (dir) => TextField(controller: _reason, textDirection: dir, decoration: InputDecoration(labelText: s('reason'))),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s('cancel'))),
        FilledButton(
          onPressed: _actions.isEmpty ? null : () => Navigator.pop(context, (actions: _actions, lasts: _durations[_lasts], reason: _reason.text.trim())),
          child: Text(s('restrict')),
        ),
      ],
    );
  }
}

class _Applications extends StatelessWidget {
  final String id;
  const _Applications({required this.id});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Loaded(
      load: () => api.groupApplications(id),
      builder: (c, l, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(children: [
          if (l.isEmpty) Notice(icon: Symbols.how_to_reg, text: s('empty')),
          for (final a in l)
            FormSection(key: ValueKey(a.id), children: [
              if (a.account != null) AccountTile(a.account!),
              for (final (q, t) in a.answers) ListTile(dense: true, title: Text(q), subtitle: Text(t)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  for (final yes in const [false, true])
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 8),
                      child: (yes ? FilledButton.new : OutlinedButton.new)(
                        onPressed: () async {
                          if (await attempt(c, () => api.answerApplication(id, a.id, yes))) reload();
                        },
                        child: Text(s(yes ? 'approve' : 'reject')),
                      ),
                    ),
                ]),
              ),
            ]),
        ]),
      ),
    );
  }
}

class _Invites extends StatelessWidget {
  final String id;
  const _Invites({required this.id});
  @override
  Widget build(BuildContext context) {
    final api = context.read<AppState>().api;
    return InviteList(load: () => api.groupInvites(id), invite: (a) => api.inviteToGroup(id, a), cancel: (i) => api.cancelGroupInvite(id, i));
  }
}

/// The invitations sent from a group or page, and sending another.
class InviteList extends StatelessWidget {
  final Future<List<Invite>> Function() load;
  final Future<void> Function(String account) invite;
  final Future<void> Function(String invite) cancel;
  const InviteList({super.key, required this.load, required this.invite, required this.cancel});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    final me = app.active!.accountId;
    return Loaded(
      load: load,
      builder: (c, l, reload) {
        final open = [for (final i in l) if (i.status == 'pending') i];
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(children: [
            ListTile(
              leading: const Icon(Symbols.person_add),
              title: Text(s('invite')),
              onTap: () async {
                final a = await pickAccount(c, title: s('invite'), suggest: () => peopleNear(app.api, me), except: {me, for (final i in open) ?i.invited?.id});
                if (a == null || !c.mounted) return;
                if (await attempt(c, () => invite(a.id), done: s('invited'))) reload();
              },
            ),
            const Divider(),
            if (open.isEmpty) Notice(icon: Symbols.mail, text: s('empty')),
            for (final i in open)
              if (i.invited != null)
                AccountTile(
                  i.invited!,
                  key: ValueKey(i.id),
                  trailing: TextButton(
                    onPressed: () async {
                      if (await attempt(c, () => cancel(i.id))) reload();
                    },
                    child: Text(s('cancelInvite')),
                  ),
                ),
          ]),
        );
      },
    );
  }
}

class _Screening extends StatelessWidget {
  final String id;
  const _Screening({required this.id});
  @override
  Widget build(BuildContext context) => Loaded(load: () => context.read<AppState>().api.screening(id), builder: (_, v, _) => _ScreeningForm(id: id, initial: v));
}

class _ScreeningForm extends StatefulWidget {
  final String id;
  final Screening initial;
  const _ScreeningForm({required this.id, required this.initial});
  @override
  State<_ScreeningForm> createState() => _ScreeningFormState();
}

class _ScreeningFormState extends State<_ScreeningForm> {
  late final _questions = [for (final q in widget.initial.questions) TextEditingController(text: q)];
  late final _age = TextEditingController(text: '${widget.initial.minAgeDays}');
  late bool _picture = widget.initial.needPicture;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [..._questions, _age]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    await attempt(
      context,
      () => context.read<AppState>().api.setScreening(widget.id, (questions: [for (final q in _questions) q.text], minAgeDays: int.tryParse(_age.text.trim()) ?? 0, needPicture: _picture)),
      done: S.of(context)('saved'),
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListView(children: [
      FormSection(title: s('questions'), children: [
        for (final q in _questions)
          Row(children: [
            Expanded(child: FormInput(q, s('questions'))),
            IconButton(tooltip: s('remove'), icon: const Icon(Symbols.close), onPressed: () => setState(() => _questions.remove(q))),
          ]),
        ListTile(leading: const Icon(Symbols.add), title: Text(s('addQuestion')), onTap: () => setState(() => _questions.add(TextEditingController()))),
      ]),
      FormSection(children: [
        FormInput(_age, s('minAge'), type: TextInputType.number),
        SwitchListTile(title: Text(s('needPicture')), value: _picture, onChanged: (v) => setState(() => _picture = v)),
      ]),
      Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: _busy ? null : _save, child: Text(s('save')))),
    ]);
  }
}

class _Reports extends StatelessWidget {
  final String id;
  const _Reports({required this.id});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Loaded(
      load: () => api.groupReports(id),
      builder: (c, l, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(children: [
          if (l.isEmpty) Notice(icon: Symbols.flag, text: s('empty')),
          for (final r in l)
            FormSection(key: ValueKey(r.id), title: s('cat_${r.category}'), hint: r.description.isEmpty ? null : r.description, children: [
              if (r.reported != null) AccountTile(r.reported!),
              if (r.targetType == 'post' && r.targetId != null)
                ListTile(leading: const Icon(Symbols.article), title: Text(s('thread')), onTap: () => Navigator.push(c, PostScreen.route(r.targetId!))),
              ListTile(
                leading: const Icon(Symbols.upgrade),
                title: Text(s(r.escalated ? 'escalated' : 'escalate')),
                enabled: !r.escalated,
                onTap: () async {
                  if (await attempt(c, () => api.escalateReport(r.id), done: s('escalated'))) reload();
                },
              ),
            ]),
        ]),
      ),
    );
  }
}
