import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/auth.dart';
import '../core/notify.dart';
import '../core/updates.dart';
import '../l10n/languages.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'account_settings.dart';
import 'forms.dart';
import 'history_screen.dart';
import 'import_screen.dart';
import 'post_card.dart' show openLink;
import 'rules.dart';
import 'takedowns_screen.dart';
import 'timeline.dart';
import 'verification_screen.dart';
import 'updates_section.dart';
import 'welcome_screen.dart';
import 'waiting_screen.dart';
import 'widgets.dart';

const appVersion = '0.1.0-beta.21';
const repoUrl = 'https://github.com/qfiber/hybridsocial-app';

typedef _Section = ({IconData icon, String title, String hint, Widget page});

/// Settings home: a list that says what each section holds.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final groups = <(String, List<_Section>)>[
      (
        s('setGroupAccount'),
        [
          (icon: Icons.people_outline, title: s('accounts'), hint: s('accountsHint'), page: const AccountsPage()),
          (icon: Icons.badge_outlined, title: s('editProfile'), hint: s('settings.nav_profile_desc'), page: const ProfileEditPage()),
          (icon: Icons.person_add_alt, title: s('settings.nav_follow_requests'), hint: s('settings.nav_follow_requests_desc'), page: const FollowRequestsPage()),
          (icon: Icons.verified_outlined, title: s('settings.verify_title'), hint: s('settings.verify_desc'), page: const VerificationPage()),
          (icon: Icons.upload_file, title: s('import'), hint: s('importHint'), page: const ImportPage()),
          (icon: Icons.manage_accounts_outlined, title: s('accountOnWeb'), hint: s('accountOnWebHint'), page: const AccountOnWebPage()),
        ]
      ),
      (
        s('setGroupApp'),
        [
          (icon: Icons.palette_outlined, title: s('appearance'), hint: s('appearanceHint'), page: const AppearancePage()),
          (icon: Icons.notifications_none, title: s('settings.nav_notifications'), hint: s('settings.nav_notifications_desc'), page: const NotificationPrefsPage()),
          (icon: Icons.notifications_active_outlined, title: s('push'), hint: s('pushHint'), page: const PushPage()),
        ]
      ),
      (
        s('setGroupSafety'),
        [
          (icon: Icons.lock_outline, title: s('settings.nav_privacy'), hint: s('settings.nav_privacy_desc'), page: const PrivacyPage()),
          (icon: Icons.block, title: s('settings.nav_blocks'), hint: s('settings.nav_blocks_desc'), page: const BlocksPage()),
          (icon: Icons.filter_alt_outlined, title: s('settings.nav_filters'), hint: s('settings.nav_filters_desc'), page: const FiltersPage()),
          (icon: Icons.gavel, title: s('settings.nav_moderation'), hint: s('settings.nav_moderation_desc'), page: const TakedownsPage()),
        ]
      ),
      (
        s('setGroupContent'),
        [
          (icon: Icons.tag, title: s('settings.nav_tags'), hint: s('settings.nav_tags_desc'), page: const TagsPage()),
          (icon: Icons.bookmark_outline, title: s('bookmarks'), hint: s('bookmarksHint'), page: const BookmarksScreen()),
          (icon: Icons.history, title: s('seenHistory'), hint: s('seenHint'), page: const HistoryPage()),
        ]
      ),
      (
        s('setGroupAbout'),
        [
          (icon: Icons.rule, title: s('serverRules'), hint: s('serverRulesHint'), page: const ServerRulesPage()),
          (icon: Icons.dns_outlined, title: s('serverInfo'), hint: s('serverInfoHint'), page: const ServerInfoPage()),
          (icon: Icons.info_outline, title: s('about'), hint: s('aboutHint'), page: const AboutPage()),
        ]
      ),
    ];
    void open(_Section x) => Navigator.push(context, MaterialPageRoute(builder: (_) => x.page));

    return Scaffold(
      appBar: AppBar(title: Text(s('settings'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.only(bottom: 8), children: [
          for (final (name, sections) in groups)
            FormSection(title: name, children: [
              for (final x in sections)
                ListTile(
                  leading: Icon(x.icon),
                  title: Text(x.title),
                  subtitle: Text(x.hint),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  onTap: () => open(x),
                ),
            ]),
        ]),
      ),
    );
  }
}

class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(s('accounts'))),
      body: ContentWidth(
        child: ListView(children: [
          for (final x in app.sessions)
            ListTile(
              leading: Avatar(x.avatarUrl, fallback: x.displayName ?? x.handle),
              title: Text(x.displayName ?? x.handle),
              subtitle: Text(x.label, textDirection: TextDirection.ltr),
              selected: x.key == app.active?.key,
              onTap: () async {
                await app.switchTo(x);
                if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
              },
              trailing: IconButton(
                tooltip: s('signOut'),
                icon: const Icon(Icons.logout),
                onPressed: () => _signOut(context, app, x),
              ),
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.person_add_alt),
            title: Text(s('addAccount')),
            onTap: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const WelcomeScreen(adding: true))),
          ),
        ]),
      ),
    );
  }

  Future<void> _signOut(BuildContext context, AppState app, Session x) async {
    final s = S.of(context);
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
    if (ok == true) {
      await app.signOut(x);
      if (context.mounted && app.sessions.isEmpty) Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }
}

class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key});
  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  /// Mode and language, folded so the page stays short: opening one folds the
  /// other.
  final _folds = [ExpansibleController(), ExpansibleController()];

  @override
  void dispose() {
    for (final f in _folds) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final app = context.watch<AppState>();
    const modes = [
      ('server', Icons.dns_outlined),
      ('system', Icons.brightness_auto),
      ('light', Icons.light_mode),
      ('dark', Icons.dark_mode),
    ];
    final languages = <(String?, String)>[(null, s('lang_system')), for (final l in appLanguages) (l.code, l.name)];

    Widget fold(int i, IconData icon, String title, String chosen, Widget options) => Card(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            key: PageStorageKey('fold$i'),
            controller: _folds[i],
            onExpansionChanged: (open) {
              if (open) _folds[1 - i].collapse();
            },
            shape: const Border(),
            collapsedShape: const Border(),
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(chosen, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
            children: [options],
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(s('appearance'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          fold(
            0,
            modes.firstWhere((m) => m.$1 == app.themePref, orElse: () => modes.first).$2,
            s('themeMode'),
            s('mode_${app.themePref}'),
            // One under the other: four side by side broke words on a phone.
            RadioGroup<String>(
              groupValue: app.themePref,
              onChanged: (v) => app.setTheme(v!),
              child: Column(children: [
                for (final (value, icon) in modes) RadioListTile<String>(value: value, title: Text(s('mode_$value')), secondary: Icon(icon)),
              ]),
            ),
          ),
          fold(
            1,
            Icons.translate,
            s('language'),
            languages.firstWhere((l) => l.$1 == app.lang, orElse: () => languages.first).$2,
            RadioGroup<String?>(
              groupValue: app.lang,
              onChanged: app.setLang,
              child: Column(children: [
                for (final (value, name) in languages) RadioListTile<String?>(value: value, title: Text(name)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(s('langMoreHint'), style: Theme.of(context).textTheme.bodySmall),
                ),
              ]),
            ),
          ),
          const FeedPreferences(),
        ]),
      ),
    );
  }
}

class PushPage extends StatefulWidget {
  const PushPage({super.key});
  @override
  State<PushPage> createState() => _PushPageState();
}

class _PushPageState extends State<PushPage> {
  static const _poll = '';
  List<String> _distributors = [];
  String _current = _poll;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final all = await Notify.distributors();
    final current = await Notify.distributor();
    await app.reloadPrefs();
    if (!mounted) return;
    setState(() {
      _distributors = all;
      _current = current ?? _poll;
    });
  }

  /// The distributor answers later, through a broadcast: hence the wait.
  Future<void> _change(Future<void> Function() change) async {
    setState(() => _busy = true);
    await change();
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  String _name(String distributor) => distributor == Notify.google ? 'Google' : distributor;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(s('push'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.all(8), children: [
          Padding(padding: const EdgeInsets.all(8), child: Text(s('pushHelp'))),
          for (final x in app.sessions)
            ListTile(
              leading: Icon(app.pushOk(x) ? Icons.notifications_active : Icons.schedule),
              title: Text(x.label, textDirection: TextDirection.ltr),
              subtitle: Text(app.pushOk(x) ? '${_current == _poll ? 'UnifiedPush' : _name(_current)} · ${s('pushOn')}' : '${s('pushPoll')} · ${s('pushPollHint')}'),
              trailing: _current != _poll
                  ? IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: s('retry'),
                      onPressed: _busy
                          ? null
                          : () => _change(() async {
                                final ok = await app.enablePush(x);
                                if (!ok && context.mounted) toast(context, s('pushNoDistributor'));
                              }),
                    )
                  : null,
            ),
          if (_distributors.isNotEmpty) ...[
            const Divider(),
            ListTile(title: Text(s('chooseDistributor'))),
            RadioGroup<String>(
              groupValue: _current,
              onChanged: (v) {
                setState(() => _current = v!);
                _change(() => app.choosePush(v == _poll ? null : v));
              },
              child: Column(children: [
                for (final d in _distributors) RadioListTile<String>(value: d, enabled: !_busy, title: Text(_name(d))),
                RadioListTile<String>(value: _poll, enabled: !_busy, title: Text(s('pushPoll')), subtitle: Text(s('pushPollHint'))),
              ]),
            ),
          ],
        ]),
      ),
    );
  }
}

/// What can take an account over or end it. Servers refuse these to apps, so
/// the account's own website does them.
class AccountOnWebPage extends StatelessWidget {
  const AccountOnWebPage({super.key});

  static const pages = [
    (Icons.alternate_email, 'webEmail', 'account'),
    (Icons.password, 'webPassword', 'security'),
    (Icons.devices, 'webDevices', 'security'),
    (Icons.drive_file_move_outline, 'webMove', 'import-export'),
    (Icons.delete_outline, 'webDelete', 'account'),
  ];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final domain = context.watch<AppState>().active!.domain;
    return Scaffold(
      appBar: AppBar(title: Text(s('accountOnWeb'))),
      body: ContentWidth(
        child: ListView(children: [
          Padding(padding: const EdgeInsets.all(16), child: Text(s.f('accountOnWebIntro', {'server': domain}))),
          for (final (icon, title, page) in pages)
            ListTile(
              leading: Icon(icon),
              title: Text(s(title)),
              trailing: const Icon(Icons.open_in_new, size: 20),
              onTap: () => launchUrl(Uri.https(domain, '/settings/$page'), mode: LaunchMode.externalApplication),
            ),
        ]),
      ),
    );
  }
}

class ServerInfoPage extends StatelessWidget {
  const ServerInfoPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    final info = app.server;
    final logo = Theme.of(context).brightness == Brightness.dark ? (info?.theme.darkLogoUrl ?? info?.theme.logoUrl) : info?.theme.logoUrl;
    return Scaffold(
      appBar: AppBar(title: Text(s('serverInfo'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (logo != null) Center(child: NetImage(logo, height: 72)),
          const SizedBox(height: 12),
          Text(info?.title ?? app.active?.domain ?? '', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          Text(app.active?.domain ?? '', textAlign: TextAlign.center),
          if (info?.description != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(info!.description!, textAlign: TextAlign.center)),
          const SizedBox(height: 16),
          if (info?.users != null) ListTile(leading: const Icon(Icons.people_outline), title: Text(s.f('users', {'n': info!.users!}))),
          for (final (slug, icon) in const [('about', Icons.info_outline), ('terms', Icons.gavel), ('privacy', Icons.privacy_tip_outlined)])
            ListTile(
              leading: Icon(icon),
              title: Text(s('sitePage_$slug')),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SitePageScreen(slug: slug))),
            ),
          ListTile(
            leading: const Icon(Icons.open_in_browser),
            title: Text(s('openInBrowser')),
            onTap: () => launchUrl(Uri.https(app.active!.domain, '/'), mode: LaunchMode.externalApplication),
          ),
        ]),
      ),
    );
  }
}

/// What the server's team wrote about it, its terms or its privacy.
class SitePageScreen extends StatelessWidget {
  final String slug;
  const SitePageScreen({super.key, required this.slug});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text(s('sitePage_$slug'))),
      body: ContentWidth(
        child: Loaded<String?>(
          load: () => api.sitePage(slug),
          builder: (c, html, _) => ListView(padding: const EdgeInsets.all(16), children: [
            if (html == null) Notice(icon: Icons.description_outlined, text: s('sitePageNone')) else HtmlBody(html, onLink: (u) => openLink(c, u)),
          ]),
        ),
      ),
    );
  }
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s('about'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          // The dark logo turns white on a dark page, as on the welcome screen.
          Center(child: Image.asset('assets/wordmark.png', height: 72, color: Theme.of(context).brightness == Brightness.dark ? Colors.white : null)),
          const SizedBox(height: 12),
          Text('HybridSocial', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          Center(child: Chip(label: Text('${s('version')} $appVersion · ${s('channel')}'))),
          const SizedBox(height: 8),
          Text(s('aboutText'), textAlign: TextAlign.center),
          const SizedBox(height: 16),
          UpdatesSection(updates: Updates.instance),
          ListTile(
            leading: const Icon(Icons.code),
            title: Text(s('sourceCode')),
            subtitle: const Text('AGPL-3.0'),
            onTap: () => launchUrl(Uri.parse(repoUrl), mode: LaunchMode.externalApplication),
          ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: Text(s('reportBug')),
            onTap: () => launchUrl(Uri.parse('$repoUrl/issues'), mode: LaunchMode.externalApplication),
          ),
        ]),
      ),
    );
  }
}
