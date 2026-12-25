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
import 'post_card.dart' show openLink;
import 'takedowns_screen.dart';
import 'timeline.dart';
import 'verification_screen.dart';
import 'updates_section.dart';
import 'welcome_screen.dart';
import 'waiting_screen.dart';
import 'widgets.dart';

const appVersion = '0.1.0-beta.16';
const repoUrl = 'https://github.com/qfiber/hybridsocial-app';

typedef _Section = ({IconData icon, String title, String hint, Widget page});

/// Settings home. The user picks how it looks, from the bar on top: cards in
/// the server's own colour, a list that says what each section holds, quiet
/// cards, or the same with a soft colour for each group.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const styles = ['server', 'list', 'simple', 'colors'];

  /// One hue for each group of sections, softened for the theme in use.
  static Color _tint(double hue, Brightness b) => HSLColor.fromAHSL(1, hue, b == Brightness.dark ? .42 : .45, b == Brightness.dark ? .7 : .4).toColor();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final app = context.watch<AppState>();
    final style = app.settingsStyle;
    final groups = <(String, double, List<_Section>)>[
      (
        s('setGroupAccount'),
        225,
        [
          (icon: Icons.people_outline, title: s('accounts'), hint: s('accountsHint'), page: const AccountsPage()),
          (icon: Icons.badge_outlined, title: s('editProfile'), hint: s('settings.nav_profile_desc'), page: const ProfileEditPage()),
          (icon: Icons.person_add_alt, title: s('settings.nav_follow_requests'), hint: s('settings.nav_follow_requests_desc'), page: const FollowRequestsPage()),
          (icon: Icons.verified_outlined, title: s('settings.verify_title'), hint: s('settings.verify_desc'), page: const VerificationPage()),
          (icon: Icons.manage_accounts_outlined, title: s('accountOnWeb'), hint: s('accountOnWebHint'), page: const AccountOnWebPage()),
        ]
      ),
      (
        s('setGroupApp'),
        265,
        [
          (icon: Icons.palette_outlined, title: s('appearance'), hint: s('appearanceHint'), page: const AppearancePage()),
          (icon: Icons.notifications_none, title: s('settings.nav_notifications'), hint: s('settings.nav_notifications_desc'), page: const NotificationPrefsPage()),
          (icon: Icons.notifications_active_outlined, title: s('push'), hint: s('pushHint'), page: const PushPage()),
        ]
      ),
      (
        s('setGroupSafety'),
        5,
        [
          (icon: Icons.lock_outline, title: s('settings.nav_privacy'), hint: s('settings.nav_privacy_desc'), page: const PrivacyPage()),
          (icon: Icons.block, title: s('settings.nav_blocks'), hint: s('settings.nav_blocks_desc'), page: const BlocksPage()),
          (icon: Icons.filter_alt_outlined, title: s('settings.nav_filters'), hint: s('settings.nav_filters_desc'), page: const FiltersPage()),
          (icon: Icons.gavel, title: s('settings.nav_moderation'), hint: s('settings.nav_moderation_desc'), page: const TakedownsPage()),
        ]
      ),
      (
        s('setGroupContent'),
        170,
        [
          (icon: Icons.tag, title: s('settings.nav_tags'), hint: s('settings.nav_tags_desc'), page: const TagsPage()),
          (icon: Icons.bookmark_outline, title: s('bookmarks'), hint: s('bookmarksHint'), page: const BookmarksScreen()),
          (icon: Icons.history, title: s('seenHistory'), hint: s('seenHint'), page: const HistoryPage()),
        ]
      ),
      (
        s('setGroupAbout'),
        35,
        [
          (icon: Icons.dns_outlined, title: s('serverInfo'), hint: s('serverInfoHint'), page: const ServerInfoPage()),
          (icon: Icons.info_outline, title: s('about'), hint: s('aboutHint'), page: const AboutPage()),
        ]
      ),
    ];
    void open(_Section x) => Navigator.push(context, MaterialPageRoute(builder: (_) => x.page));

    Widget card(_Section x, double hue) {
      final color = switch (style) { 'colors' => _tint(hue, theme.brightness), 'server' => cs.primary, _ => cs.onSurfaceVariant };
      return Material(
        color: cs.surfaceContainerLowest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: cs.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => open(x),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: style == 'simple' ? null : color.withValues(alpha: .13), borderRadius: BorderRadius.circular(12)),
                child: Icon(x.icon, color: color, size: style == 'simple' ? 28 : 24),
              ),
              const SizedBox(height: 8),
              Flexible(child: Text(x.title, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(s('settings'))),
      body: ContentWidth(
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(child: _StyleBar(style: style, onPick: app.setSettingsStyle)),
          if (style == 'list')
            SliverList.list(children: [
              for (final (name, _, sections) in groups)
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
              const SizedBox(height: 8),
            ])
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              sliver: SliverGrid.extent(
                maxCrossAxisExtent: 200,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.3,
                children: [
                  for (final (_, hue, sections) in groups)
                    for (final x in sections) card(x, hue),
                ],
              ),
            ),
        ]),
      ),
    );
  }
}

/// The choice of [SettingsScreen.styles], always in view above the sections.
class _StyleBar extends StatelessWidget {
  final String style;
  final ValueChanged<String> onPick;
  const _StyleBar({required this.style, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: cs.surfaceContainerLowest, borderRadius: BorderRadius.circular(99), border: Border.all(color: cs.outlineVariant)),
      child: Row(children: [
        for (final v in SettingsScreen.styles)
          Expanded(
            child: Semantics(
              button: true,
              selected: v == style,
              child: Material(
                color: v == style ? cs.secondaryContainer : Colors.transparent,
                borderRadius: BorderRadius.circular(99),
                child: InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => onPick(v),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      // A long name shrinks rather than break in the middle.
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(s('setStyle_$v'), maxLines: 1, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: v == style ? cs.primary : cs.onSurfaceVariant)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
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
          Center(child: Image.asset('assets/app-icon.png', height: 96, errorBuilder: (_, _, _) => const Icon(Icons.hub, size: 96))),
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
