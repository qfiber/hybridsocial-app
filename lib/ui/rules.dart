import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'widgets.dart';

/// The server's rules in the app's language, numbered (RulesList.svelte).
class _RulesList extends StatelessWidget {
  final List<ServerRule> rules;
  const _RulesList(this.rules);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lang = S.of(context).lang;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(S.of(context)('rulesAgree'), style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
      const SizedBox(height: 12),
      for (final (i, rule) in rules.indexed)
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(radius: 14, backgroundColor: cs.primary, child: Text('${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.onPrimary))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(rule.textIn(lang), textDirection: textDirectionOf(rule.textIn(lang)), style: const TextStyle(fontWeight: FontWeight.w600, height: 1.5)),
                  if (rule.hintIn(lang).isNotEmpty)
                    Text(rule.hintIn(lang), textDirection: textDirectionOf(rule.hintIn(lang)), style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
                ]),
              ),
            ]),
          ),
        ),
    ]);
  }
}

/// The rules, from the settings.
class ServerRulesPage extends StatelessWidget {
  const ServerRulesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text(s('serverRules'))),
      body: ContentWidth(
        child: Loaded<List<ServerRule>>(
          load: () async => (await api.instance()).rules,
          builder: (_, rules, _) => rules.isEmpty ? Notice(icon: Icons.rule, text: s('rulesNone')) : _RulesList(rules),
        ),
      ),
    );
  }
}

/// In place of Home until the account accepts the rules ([AppState.rulesDue]).
class AcceptRulesScreen extends StatefulWidget {
  const AcceptRulesScreen({super.key});
  @override
  State<AcceptRulesScreen> createState() => _AcceptRulesScreenState();
}

class _AcceptRulesScreenState extends State<AcceptRulesScreen> {
  bool _leaving = false;

  Future<void> _decline() async {
    final app = context.read<AppState>();
    setState(() => _leaving = true);
    await app.signOut(app.active!);
    if (mounted) setState(() => _leaving = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(s('serverRules'))),
      body: ContentWidth(child: _RulesList(app.server?.rules ?? const [])),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton(onPressed: _leaving ? null : app.acceptRules, child: Text(s('rulesAccept'))),
            TextButton(onPressed: _leaving ? null : _decline, child: Text(s('rulesDecline'))),
          ]),
        ),
      ),
    );
  }
}
