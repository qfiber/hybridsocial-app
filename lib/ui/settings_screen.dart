import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/auth.dart';
import '../core/notify.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'timeline.dart';
import 'welcome_screen.dart';
import 'widgets.dart';

const appVersion = '0.1.0-alpha.5';
const repoUrl = 'https://github.com/qfiber/hybridsocial-app';

/// Settings home: a grid of coloured tiles, each opening its own page.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tiles = <(IconData, String, Color, Widget)>[
      (Icons.manage_accounts, s('accounts'), Colors.indigo, const AccountsPage()),
      (Icons.palette_outlined, s('appearance'), Colors.purple, const AppearancePage()),
      (Icons.notifications_active_outlined, s('push'), Colors.orange, const PushPage()),
      (Icons.bookmark_outline, s('bookmarks'), Colors.teal, const BookmarksScreen()),
      (Icons.dns_outlined, s('serverInfo'), Colors.blueGrey, const ServerInfoPage()),
      (Icons.info_outline, s('about'), Colors.green, const AboutPage()),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s('settings'))),
      body: ContentWidth(
        child: GridView.extent(
          maxCrossAxisExtent: 200,
          padding: const EdgeInsets.all(16),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.15,
          children: [
            for (final (icon, label, color, page) in tiles)
              Material(
                color: color.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(18),
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    CircleAvatar(radius: 26, backgroundColor: color, child: Icon(icon, color: Colors.white, size: 28)),
                    const SizedBox(height: 10),
                    Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
          ],
        ),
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
        content: Text(s.f('signOutConfirm', {'acct': x.label})),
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

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(s('appearance'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(s('themeMode'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'server', label: Text(s('mode_server')), icon: const Icon(Icons.dns_outlined)),
              ButtonSegment(value: 'system', label: Text(s('mode_system')), icon: const Icon(Icons.brightness_auto)),
              ButtonSegment(value: 'light', label: Text(s('mode_light')), icon: const Icon(Icons.light_mode)),
              ButtonSegment(value: 'dark', label: Text(s('mode_dark')), icon: const Icon(Icons.dark_mode)),
            ],
            selected: {app.themePref},
            showSelectedIcon: false,
            onSelectionChanged: (v) => app.setTheme(v.first),
          ),
          const SizedBox(height: 24),
          Text(s('language'), style: Theme.of(context).textTheme.titleSmall),
          RadioGroup<String?>(
            groupValue: app.lang,
            onChanged: app.setLang,
            child: Column(children: [
              RadioListTile<String?>(value: null, title: Text(s('lang_system'))),
              const RadioListTile<String?>(value: 'ar', title: Text('العربية')),
              const RadioListTile<String?>(value: 'en', title: Text('English')),
            ]),
          ),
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
  List<String> _distributors = [];

  @override
  void initState() {
    super.initState();
    Notify.distributors().then((d) {
      if (mounted) setState(() => _distributors = d);
    });
    context.read<AppState>().reloadPrefs();
  }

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
              subtitle: Text(app.pushOk(x) ? 'UnifiedPush · ${s('pushOn')}' : '${s('pushPoll')} · ${s('pushPollHint')}'),
              trailing: Notify.isAndroid
                  ? IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: s('retry'),
                      onPressed: () async {
                        final ok = await app.enablePush(x);
                        if (!ok && context.mounted) toast(context, s('pushNoDistributor'));
                        await Future.delayed(const Duration(seconds: 3));
                        await app.reloadPrefs();
                      },
                    )
                  : null,
            ),
          if (_distributors.length > 1) ...[
            const Divider(),
            ListTile(title: Text(s('chooseDistributor'))),
            for (final d in _distributors)
              ListTile(
                leading: const Icon(Icons.hub_outlined),
                title: Text(d),
                onTap: () async {
                  for (final x in app.sessions) {
                    await app.enablePush(x, distributor: d);
                  }
                  await Future.delayed(const Duration(seconds: 3));
                  await app.reloadPrefs();
                },
              ),
          ],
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

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s('about'))),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Center(child: Image.asset('assets/app-icon.png', height: 96, errorBuilder: (_, _, _) => const Icon(Icons.hub, size: 96))),
          const SizedBox(height: 12),
          Text('HybridSocial', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          Center(child: Chip(label: Text('${s('version')} $appVersion · ${s('alpha')}'))),
          const SizedBox(height: 8),
          Text(s('aboutText'), textAlign: TextAlign.center),
          const SizedBox(height: 16),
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
