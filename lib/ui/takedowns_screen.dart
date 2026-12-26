import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/branding.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'widgets.dart';

/// What moderators removed from the account, why, and a way to appeal
/// (frontend/src/routes/(app)/settings/moderation/+page.svelte).
class TakedownsPage extends StatelessWidget {
  const TakedownsPage({super.key});

  static const _targets = {'group', 'page', 'post', 'media', 'account_badge'};
  static String target(S s, Takedown t) => s('mod_appeal.target_${_targets.contains(t.targetType) ? t.targetType : 'content'}');

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(s('settings.nav_moderation'))),
      body: ContentWidth(
        child: Loaded(
          load: context.read<AppState>().api.takedowns,
          builder: (c, list, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(s('mod_appeal.intro'), style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
              ),
              if (list.isEmpty) Notice(icon: Symbols.verified_user, text: '${s('mod_appeal.empty_title')}\n${s('mod_appeal.empty_hint')}'),
              for (final t in list) _TakedownCard(t, key: ValueKey(t.id), reload: reload),
            ]),
          ),
        ),
      ),
    );
  }
}

class _TakedownCard extends StatelessWidget {
  final Takedown t;
  final Future<void> Function() reload;
  const _TakedownCard(this.t, {super.key, required this.reload});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final ex = BrandExtras.of(context);
    final dates = MaterialLocalizations.of(context);
    final quiet = TextStyle(fontSize: 13, color: cs.onSurfaceVariant, height: 1.5);
    final (tone, note) = switch (t.status) {
      'appealed' => (cs.primary, 'mod_appeal.note_appealed'),
      'restored' => (ex.success, 'mod_appeal.note_restored'),
      'purged' => (cs.error, 'mod_appeal.note_purged'),
      _ => (ex.warning, null),
    };
    final status = s.t('mod_appeal.status_${t.status}');
    final active = t.status == 'active';
    final days = active ? t.daysLeft(DateTime.now()) : null;
    return FormSection(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
          Row(children: [
            Expanded(child: Text(TakedownsPage.target(s, t), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: tone.withValues(alpha: .14), borderRadius: BorderRadius.circular(99)),
              child: Text(status.startsWith('mod_appeal.') ? t.status : status, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ]),
          Text(t.reason == null ? s('mod_appeal.no_reason') : '${s('mod_appeal.reason_label')} ${isolated(t.reason!)}', style: const TextStyle(height: 1.5)),
          if (t.createdAt != null) Text(s.f('mod_appeal.removed_at', {'date': dates.formatMediumDate(t.createdAt!)}), style: quiet),
          if (days != null)
            Text(
              days == 0
                  ? s('mod_appeal.purge_today')
                  : [
                      s('mod_appeal.purge_in_pre'),
                      days == 1 ? s('mod_appeal.days_one') : s.f('mod_appeal.days_other', {'days': days}),
                      s.f('mod_appeal.purge_in_post', {'date': dates.formatMediumDate(t.purgeAfter!)}),
                    ].join(' '),
              style: quiet.copyWith(color: days <= 7 ? cs.error : null, fontWeight: FontWeight.w600),
            ),
          if (active && t.appeal == 'rejected') Text(s('appealDeclined'), style: const TextStyle(fontWeight: FontWeight.w600)),
          if (t.answer != null) Text(s.f('appealAnswer', {'text': isolated(t.answer!)}), style: const TextStyle(height: 1.5)),
          if (note != null) Text(s(note), style: quiet),
          if (active)
            FilledButton(
              onPressed: () async {
                final sent = await showDialog<bool>(context: context, builder: (_) => _AppealDialog(t));
                if (sent != true) return;
                if (context.mounted) toast(context, s('mod_appeal.submitted'));
                reload();
              },
              child: Text(s('mod_appeal.appeal_this')),
            ),
        ]),
      ),
    ]);
  }
}

/// Stays open when sending fails, so that what was written isn't lost. Pops
/// true once it is sent.
class _AppealDialog extends StatefulWidget {
  final Takedown t;
  const _AppealDialog(this.t);
  @override
  State<_AppealDialog> createState() => _AppealDialogState();
}

class _AppealDialogState extends State<_AppealDialog> {
  static const _least = 10;
  late final _text = TextEditingController()..addListener(() => setState(() {}));
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<AppState>().api.appealTakedown(widget.t.id, _text.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(S.of(context), e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final ready = _text.text.trim().length >= _least;
    return AlertDialog(
      title: Text(s('mod_appeal.modal_title')),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
        Text(s.f('mod_appeal.modal_lead', {'target': TakedownsPage.target(s, widget.t).toLowerCase()})),
        TextField(
          controller: _text,
          textDirection: textDirectionOf(_text.text),
          enabled: !_busy,
          minLines: 4,
          maxLines: 8,
          maxLength: 2000,
          decoration: InputDecoration(
            hintText: s('mod_appeal.placeholder'),
            helperText: ready ? null : s.f('mod_appeal.min_chars', {'min': _least}),
            errorText: _error,
            errorMaxLines: 4,
            border: const OutlineInputBorder(),
          ),
        ),
      ]),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(s('cancel'))),
        FilledButton(onPressed: _busy || !ready ? null : _send, child: Text(s('mod_appeal.submit'))),
      ],
    );
  }
}
