import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/auth.dart';
import '../core/models.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'widgets.dart';

/// The first steps of a new account (OnboardingModal.svelte). The server
/// remembers they were done or skipped, so they show once, on the app or the
/// website.
abstract final class Onboarding {
  static String _key(Session s) => 'onboarded:${s.key}';

  /// The account's profile when the steps are still to be shown, else null.
  static Future<Map<String, dynamic>?> due(Api api, Session s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      switch (prefs.getString(_key(s))) {
        case 'yes':
          return null;
        case 'tell':
          await finish(api, s);
          return null;
      }
      final me = await api.myProfile();
      // A server that doesn't say has no such steps.
      if (!me.containsKey('onboarded_at')) return null;
      if (me['onboarded_at'] == null) return me;
      await prefs.setString(_key(s), 'yes');
    } catch (e) {
      debugPrint('onboarding: $e');
    }
    return null;
  }

  /// Done or skipped. Without a connection, the server is told next time.
  static Future<void> finish(Api api, Session s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(s), 'tell');
    try {
      await api.updateProfile({'onboarded': true});
      await prefs.setString(_key(s), 'yes');
    } catch (e) {
      debugPrint('onboarding: $e');
    }
  }
}

class OnboardingScreen extends StatefulWidget {
  final Map<String, dynamic> me;
  const OnboardingScreen({super.key, required this.me});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final _app = context.read<AppState>();
  late final _api = _app.api;
  late final _session = _app.active!;
  late final _name = TextEditingController(text: _text('display_name'));
  late final _bio = TextEditingController(text: _text('bio'));
  late String? _avatar = widget.me['avatar_url'] as String?, _header = widget.me['header_url'] as String?;
  bool _people = false, _busy = false;

  String _text(String k) => widget.me[k] is String ? widget.me[k] as String : '';

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _update(Map<String, dynamic> changes) async {
    final j = await _api.updateProfile(changes);
    if (j['id'] != null && _app.active?.key == _session.key) _app.updateMe(Account.fromJson(j));
  }

  Future<void> _next() async {
    final name = _name.text.trim(), bio = _bio.text.trim();
    final changes = {if (name.isNotEmpty && name != _text('display_name')) 'display_name': name, if (bio != _text('bio')) 'bio': bio};
    setState(() => _busy = true);
    final ok = changes.isEmpty || await attempt(context, () => _update(changes));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _people = true;
    });
  }

  void _close() {
    Onboarding.finish(_api, _session);
    Navigator.pop(context);
  }

  /// Those the server suggests; where it has none, its new members.
  Future<List<Account>> _load() async {
    var l = await _api.suggestedAccounts();
    if (l.isEmpty) l = await _api.newMembers(limit: 20);
    return [for (final a in l) if (a.id != _session.accountId) a];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    Widget head(String title, String hint) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(title), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(s(hint), style: TextStyle(color: cs.onSurfaceVariant)),
          ]),
        );
    final profile = ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      head('onboardTitle', 'onboardHint'),
      PictureEditor(
        avatarUrl: _avatar,
        headerUrl: _header,
        name: _name.text,
        onPicked: (url, {required header}) async {
          await _update({header ? 'header_url' : 'avatar_url': url});
          if (mounted) setState(() => header ? _header = url : _avatar = url);
        },
      ),
      for (final (c, label, max, lines) in [(_name, 'settings.profile_display_name', 50, 1), (_bio, 'settings.profile_bio', 500, 3)])
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: AutoDirection(
            controller: c,
            builder: (dir) => TextField(
              controller: c,
              textDirection: dir,
              maxLength: max,
              minLines: lines,
              maxLines: lines == 1 ? 1 : 8,
              decoration: InputDecoration(labelText: s(label), border: const OutlineInputBorder()),
            ),
          ),
        ),
    ]);
    final people = ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      head('onboardPeople', 'onboardPeopleHint'),
      Loaded<List<Account>>(
        load: _load,
        builder: (_, l, _) => l.isEmpty
            ? Notice(icon: Symbols.group, text: s('onboardNobody'))
            : Column(children: [for (final a in l) AccountTile(a, key: ValueKey(a.id), trailing: FollowButton(a), onTap: () {})]),
      ),
    ]);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        _people ? setState(() => _people = false) : _close();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: LinearProgressIndicator(value: _people ? 1 : .5, borderRadius: BorderRadius.circular(4)),
          actions: [if (!_people) TextButton(onPressed: _busy ? null : _close, child: Text(s('onboardSkip')))],
        ),
        body: ContentWidth(child: _people ? people : profile),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
            child: FilledButton(onPressed: _busy ? null : (_people ? _close : _next), child: Text(s(_people ? 'onboardStart' : 'continue'))),
          ),
        ),
      ),
    );
  }
}
