import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/auth.dart';
import '../core/outbox.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'forms.dart';
import 'widgets.dart';

/// Where a waiting item stands, in words.
String outboxStatus(S s, OutboxItem i) => switch (i.state) {
      OutboxState.waiting => s('outboxWaiting'),
      OutboxState.sending => s('dm.sending'),
      OutboxState.failed => s.f('outboxFailed', {'error': errorText(s, i.refusal)}),
      OutboxState.ask => s(switch (i.why) {
          'late' => 'outboxLate',
          'editing' => 'outboxEditing',
          _ => 'outboxMaybe',
        }),
    };

/// Signing out deletes what waits, so the question says how much that is.
String signOutText(S s, Session x) {
  final n = Outbox.items(x.key).length;
  return [s.f('signOutConfirm', {'acct': x.label}), if (n > 0) s.f('signOutWaiting', {'n': n})].join('\n\n');
}

/// Opens a waiting item to change it.
Future<void> editWaiting(BuildContext context, OutboxItem i) async {
  final s = S.of(context);
  final app = context.read<AppState>();
  // The first attempt may have arrived, and the server can't tell that the
  // changed one is the same.
  if (i.maybeSentAt != null && !await confirm(context, s('outboxMaybe'), s('edit'), danger: false)) return;
  if (!context.mounted) return;
  if (i.isPost) {
    if (!Outbox.hold(i.id)) return toast(context, s('dm.sending'));
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => ComposeScreen.forWaiting(i), fullscreenDialog: true));
    return;
  }
  final text = await askText(context, s('dm.edit_message'), initial: i.text);
  if (text == null) return;
  Outbox.retry(i, data: {...i.data, 'content': text});
  app.sendWaiting();
}

/// What can be done with a waiting item: send, change or delete it.
Future<void> outboxActions(BuildContext context, OutboxItem i) async {
  if (i.state == OutboxState.sending) return;
  final s = S.of(context);
  final cs = Theme.of(context).colorScheme;
  final app = context.read<AppState>();
  final choice = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(outboxStatus(s, i), textAlign: TextAlign.center)),
        ListTile(leading: const Icon(Symbols.send), title: Text(s('outboxSendNow')), onTap: () => Navigator.pop(c, 'send')),
        ListTile(leading: const Icon(Symbols.edit), title: Text(s('edit')), onTap: () => Navigator.pop(c, 'edit')),
        ListTile(leading: Icon(Symbols.delete, color: cs.error), title: Text(s('delete'), style: TextStyle(color: cs.error)), onTap: () => Navigator.pop(c, 'delete')),
      ]),
    ),
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'send':
      Outbox.retry(i);
      app.sendWaiting();
    case 'edit':
      await editWaiting(context, i);
    case 'delete':
      if (await confirm(context, s('outboxDelete'), s('delete')) && !Outbox.remove(i.id) && context.mounted) toast(context, s('dm.sending'));
  }
}

/// Everything of the account that waits on the device to be sent.
class WaitingScreen extends StatelessWidget {
  const WaitingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final account = context.read<AppState>().active!.key;
    return Scaffold(
      appBar: AppBar(title: Text(s('outbox'))),
      body: ValueListenableBuilder(
        valueListenable: Outbox.changes,
        builder: (context, _, _) {
          final items = Outbox.items(account);
          if (items.isEmpty) return Center(child: Notice(icon: Symbols.check_circle, text: s('outboxEmpty')));
          return ContentWidth(
            child: ListView(children: [
              for (final i in items)
                ListTile(
                  leading: Icon(i.isPost ? Symbols.edit_note : Symbols.mail),
                  title: Text(i.text.isEmpty ? s('dm.attachment') : i.text, maxLines: 3, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${outboxStatus(s, i)} · ${ago(s, i.createdAt)}', style: TextStyle(color: i.state == OutboxState.failed ? cs.error : null)),
                  trailing: const Icon(Symbols.more_vert),
                  onTap: () => outboxActions(context, i),
                ),
            ]),
          );
        },
      ),
    );
  }
}
