import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/branding.dart';
import '../core/desktop_sign_in.dart';
import '../core/incoming.dart';
import '../core/secrets.dart';
import '../core/servers.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'widgets.dart';

/// First screen, like Mastodon's: pick a server from the list or type your
/// own, see its card (in its own colours), then sign in or sign up there.
class WelcomeScreen extends StatefulWidget {
  final bool adding; // opened from Settings › Accounts › Add account
  const WelcomeScreen({super.key, this.adding = false});
  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  List<ServerEntry> _all = [];
  String _filter = '';
  bool _loading = true;


  /// Something shared from another app waits for an account to post it.
  Future<void> _remindShared() async {
    if (await Incoming.waiting() && mounted) toast(context, S.of(context)('shareSignIn'));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _remindShared());
    ServerDirectory.load(refresh: false).then((l) {
      if (mounted) setState(() => _all = l);
      return ServerDirectory.load();
    }).then((l) {
      if (mounted) {
        setState(() {
          _all = l;
          _loading = false;
        });
      }
    });
  }

  List<ServerEntry> get _shown {
    final f = _filter.trim().toLowerCase();
    if (f.isEmpty) return _all;
    return _all.where((e) => e.domain.contains(f) || e.name.toLowerCase().contains(f) || (e.description ?? '').toLowerCase().contains(f)).toList();
  }

  Future<void> _custom() async {
    final s = S.of(context);
    final ctl = TextEditingController(text: _filter.contains('.') ? _filter.trim() : '');
    final domain = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(s('customServer')),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.url,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          decoration: InputDecoration(hintText: 'example.social', helperText: s('customServerHint'), helperMaxLines: 2),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(s('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: Text(s('continue'))),
        ],
      ),
    );
    if (domain == null || !mounted) return;
    final d = ServerDirectory.normalize(domain);
    if (d == null) {
      toast(context, s('badDomain'));
      return;
    }
    _open(d);
  }

  void _open(String domain) => showModalBottomSheet(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => ServerSheet(domain: domain, adding: widget.adding),
      );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: widget.adding ? AppBar(title: Text(s('addAccount'))) : null,
      body: SafeArea(
        child: ContentWidth(
          child: CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 8),
                child: Column(children: [
                  ColorFiltered(
                    colorFilter: dark ? const ColorFilter.mode(Colors.white, BlendMode.srcIn) : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
                    child: Image.asset('assets/wordmark.png', height: 64),
                  ),
                  const SizedBox(height: 8),
                  Text('HybridSocial', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Chip(label: Text(s('channel')), visualDensity: VisualDensity.compact),
                  const SizedBox(height: 16),
                  Text(s('chooseServer'), style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 6),
                  Text(s('chooseServerHint'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 16),
                  TextField(
                    textDirection: textDirectionOf(_filter),
                    onChanged: (v) => setState(() => _filter = v),
                    onSubmitted: (v) {
                      final d = ServerDirectory.normalize(v);
                      if (d != null && _shown.isEmpty) _open(d);
                    },
                    decoration: InputDecoration(hintText: s('searchServers'), prefixIcon: const Icon(Icons.search)),
                  ),
                ]),
              ),
            ),
            if (_loading && _all.isEmpty) const SliverToBoxAdapter(child: LinearProgressIndicator()),
            SliverList.builder(
              itemCount: _shown.length,
              itemBuilder: (c, i) {
                final e = _shown[i];
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: cs.primaryContainer,
                      child: Text(e.name.characters.first.toUpperCase(), style: TextStyle(color: cs.onPrimaryContainer)),
                    ),
                    title: Text(e.name),
                    subtitle: Text([e.domain, if (e.description != null) e.description!].join('\n'), maxLines: 2, overflow: TextOverflow.ellipsis),
                    isThreeLine: e.description != null,
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(e.domain),
                  ),
                );
              },
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: OutlinedButton.icon(onPressed: _custom, icon: const Icon(Icons.add_link), label: Text(s('customServer'))),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Linux: the keyring that holds the accounts stayed closed.
class KeyringScreen extends StatelessWidget {
  const KeyringScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Notice(icon: Icons.lock_outline, text: S.of(context)('keyringLocked'), onRetry: context.read<AppState>().init),
      );
}

/// Server card: fetched live, drawn with the server's own colours and logo,
/// so the user sees where they are going before signing in.
class ServerSheet extends StatefulWidget {
  final String domain;
  final bool adding;

  /// What a visitor was about to do that takes an account.
  final String? why;
  const ServerSheet({super.key, required this.domain, this.adding = false, this.why});
  @override
  State<ServerSheet> createState() => _ServerSheetState();
}

class _ServerSheetState extends State<ServerSheet> {
  ServerCheck? _check;
  Object? _error;
  bool _signingIn = false;
  bool _noKeyring = false;

  @override
  void initState() {
    super.initState();
    _load();
    Secrets.instance.inFile.then((v) {
      if (mounted && v) setState(() => _noKeyring = true);
    }, onError: (_) {});
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final c = await ServerCheck.run(widget.domain);
      if (mounted) setState(() => _check = c);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _signIn() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    setState(() => _signingIn = true);
    try {
      await app.signIn(widget.domain);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } on PlatformException catch (e) {
      if (mounted && e.code != 'CANCELED') toast(context, s.f('loginFailed', {'e': e.message ?? e.code}));
    } on ApiException catch (e) {
      if (mounted) toast(context, s.f('loginFailed', {'e': e.message}));
    } catch (e) {
      if (mounted) toast(context, s.f('loginFailed', {'e': '$e'}));
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = _check;
    if (c == null) {
      return SizedBox(
        height: 260,
        child: _error == null
            ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const CircularProgressIndicator(), const SizedBox(height: 12), Text(s('checking'))]))
            : SingleChildScrollView(child: Notice(icon: Icons.cloud_off, text: '${s('cantReach')}\n${widget.domain}', onRetry: _load)),
      );
    }
    final info = c.info;
    final brand = Branding(info.theme);
    final theme = Theme.of(context).brightness == Brightness.dark ? brand.dark() : brand.light();
    final logo = theme.brightness == Brightness.dark ? (info.theme.darkLogoUrl ?? info.theme.logoUrl) : info.theme.logoUrl;

    return Theme(
      data: theme,
      child: Builder(builder: (context) {
        final cs = Theme.of(context).colorScheme;
        return Material(
          color: cs.surface,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                height: 120,
                decoration: BoxDecoration(gradient: BrandExtras.of(context).gradient, borderRadius: BorderRadius.circular(brand.radius)),
                padding: const EdgeInsets.all(16),
                alignment: Alignment.center,
                child: logo != null
                    ? Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(brand.radius)),
                        child: NetImage(logo, height: 64, fallback: Text(info.title)),
                      )
                    : Text(info.title, style: TextStyle(color: cs.onPrimary, fontSize: 24, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(height: 16),
              Text(info.title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: cs.onSurface)),
              Text(widget.domain, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
              if (widget.why != null) ...[
                const SizedBox(height: 12),
                Text(widget.why!, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600)),
              ] else if (info.description != null) ...[
                const SizedBox(height: 12),
                Text(info.description!, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurface)),
              ],
              if (info.users != null) ...[
                const SizedBox(height: 8),
                Text(s.f('users', {'n': info.users!}), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
              ],
              if (!c.isHybridSocial) ...[
                const SizedBox(height: 12),
                Card(
                  color: cs.errorContainer,
                  child: Padding(padding: const EdgeInsets.all(12), child: Text(s.f('notHybrid', {'sw': c.software ?? '?'}), style: TextStyle(color: cs.onErrorContainer))),
                ),
              ],
              const SizedBox(height: 20),
              if (_noKeyring) ...[
                Text(s('noKeyring'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 12),
              ],
              FilledButton.icon(
                onPressed: _signingIn ? null : _signIn,
                icon: _signingIn ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.login),
                label: Text(s('signIn')),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              ),
              // The app can't tell that the browser's page was closed.
              if (_signingIn && (defaultTargetPlatform == TargetPlatform.linux || defaultTargetPlatform == TargetPlatform.windows))
                TextButton(onPressed: DesktopSignIn.cancel, child: Text(s('cancel'))),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: info.registrationsOpen
                    ? () => launchUrl(Uri.https(widget.domain, '/register'), mode: LaunchMode.externalApplication)
                    : null,
                icon: const Icon(Icons.person_add_alt),
                label: Text(info.registrationsOpen ? s('signUp') : s('signUpClosed')),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              ),
              const SizedBox(height: 4),
              // Its public posts are there for anyone. The app reads them from
              // HybridSocial servers; others have a website.
              if (widget.why == null)
                TextButton.icon(
                  onPressed: _signingIn
                      ? null
                      : c.isHybridSocial
                          ? () {
                              final app = context.read<AppState>();
                              Navigator.of(context).popUntil((r) => r.isFirst);
                              app.browse(info);
                            }
                          : () => launchUrl(Uri.https(widget.domain, '/explore'), mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.travel_explore),
                  label: Text(s('lookAround')),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                ),
            ]),
          ),
        );
      }),
    );
  }
}
