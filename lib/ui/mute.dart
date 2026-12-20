import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';

/// Asks for how long to mute [acct]. Null when the sheet is dismissed; a null
/// time inside means until it is unmuted.
Future<(Duration?,)?> askMute(BuildContext context, String acct) {
  const choices = [
    ('muteForever', null),
    ('muteHour', Duration(hours: 1)),
    ('muteDay', Duration(days: 1)),
    ('muteWeek', Duration(days: 7)),
    ('muteMonth', Duration(days: 30)),
  ];
  return showModalBottomSheet<(Duration?,)>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) {
      final s = S.of(c);
      return SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(s.f('muteConfirm', {'acct': acct}), style: Theme.of(c).textTheme.titleMedium)),
          for (final (key, time) in choices) ListTile(title: Text(s(key)), onTap: () => Navigator.pop(c, (time,))),
        ]),
      );
    },
  );
}
