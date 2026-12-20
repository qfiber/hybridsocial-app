import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'widgets.dart';

/// Asking for a verified badge and following the request, from the website's
/// account settings.
class VerificationPage extends StatefulWidget {
  const VerificationPage({super.key});
  @override
  State<VerificationPage> createState() => _VerificationPageState();
}

class _VerificationPageState extends State<VerificationPage> {
  bool _byVouches = false, _busy = false;

  Future<void> _apply(Future<void> Function() reload) async {
    final s = S.of(context);
    setState(() => _busy = true);
    await attempt(context, () => context.read<AppState>().api.applyForVerification(byVouches: _byVouches), done: s('settings.verify_submitted'));
    await reload();
    if (mounted) setState(() => _busy = false);
  }

  Widget _state(IconData icon, String title, String? text) => ListTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title),
        subtitle: text == null ? null : Text(text),
      );

  List<Widget> _form(S s, Verification v, Future<void> Function() reload) => [
        if (v.status == 'rejected') _state(Symbols.info, s('verifyDeclined'), null),
        ChoiceTile<bool>(
          title: s('settings.verify_type'),
          value: _byVouches,
          options: [(false, s('settings.verify_type_manual')), (true, s('settings.verify_type_vouch'))],
          onChanged: _busy ? null : (x) => setState(() => _byVouches = x),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            _byVouches
                ? [
                    s('verification.vouch_intro'),
                    for (final (i, k) in const ['settings.verify_vouch_step_submit', 'settings.verify_vouch_step_share', 'verification.vouch_step_review'].indexed) '${i + 1}. ${s(k)}',
                  ].join('\n')
                : s('settings.verify_manual_help'),
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.6),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton(onPressed: _busy ? null : () => _apply(reload), child: Text(s('settings.verify_submit'))),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s('settings.verify_title'))),
      body: ContentWidth(
        child: Loaded(
          load: context.read<AppState>().api.verification,
          builder: (c, v, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              FormSection(title: s('settings.verify_title'), hint: s('settings.verify_desc'), children: switch (v.status) {
                'approved' => [
                    _state(Symbols.verified, s('settings.verify_verified'),
                        v.since == null ? null : s.f('settings.verify_since', {'date': MaterialLocalizations.of(context).formatMediumDate(v.since!)})),
                  ],
                'pending' when v.byVouches => [
                    _state(Symbols.hourglass_top, s('verification.vouch_pending_label'), s.f('verification.vouch_pending_detail', {'count': v.vouches})),
                  ],
                'pending' => [_state(Symbols.hourglass_top, s('settings.verify_pending'), s('settings.verify_pending_help'))],
                _ => _form(s, v, reload),
              }),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Confirms who [account] is, after asking. True when the server took it.
Future<bool> vouchFor(BuildContext context, Account account) async {
  final s = S.of(context);
  if (!await confirm(context, s.f('vouchConfirm', {'name': isolated(account.name)}), s('profile.vouch'), danger: false) || !context.mounted) return false;
  return attempt(context, () => context.read<AppState>().api.vouchFor(account.id), done: s('profile.vouched'));
}

/// On the profile of someone who asked to be vouched for.
class VouchBanner extends StatelessWidget {
  final Account account;
  final Vouches vouches;
  final VoidCallback onVouched;
  const VouchBanner({super.key, required this.account, required this.vouches, required this.onVouched});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final done = vouches.by.contains(context.read<AppState>().active?.accountId);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Symbols.verified, color: cs.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
            Text('${isolated(account.name)} ${s('profile.vouch_requesting')}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(s.f('profile.vouch_progress', {'count': vouches.count, 'required': vouches.required}), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
            if (done)
              Text(s('profile.vouched'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600))
            else
              OutlinedButton(
                onPressed: () async {
                  if (await vouchFor(context, account)) onVouched();
                },
                child: Text(s('profile.vouch')),
              ),
          ]),
        ),
      ]),
    );
  }
}
