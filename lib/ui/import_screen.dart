import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'widgets.dart';

final _address = RegExp(r'^@?([A-Za-z0-9_.-]+@[^\s@"]+\.[^\s@"]+)$');

/// The accounts of a CSV file, as Mastodon and others export them: the
/// address first on each line. The server takes any line for an account, so
/// headers and files of something else are left out here.
List<String> accountsInCsv(String csv) => {
      for (final line in const LineSplitter().convert(csv)) ?_address.firstMatch(line.split(RegExp('[,;\t]')).first.replaceAll('"', '').trim())?[1],
    }.toList();

/// Follows, blocks and mutes from a file. Exporting and moving stay on the
/// website, as servers refuse them to apps.
class ImportPage extends StatefulWidget {
  const ImportPage({super.key});
  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  bool _busy = false;

  Future<void> _pick(String kind) async {
    setState(() => _busy = true);
    await attempt(context, () async {
      final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['csv', 'txt']);
      if (f == null) return;
      final csv = utf8.decode(await f.readAsBytes(), allowMalformed: true);
      if (mounted) await importAccounts(context, kind, csv);
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s('import'))),
      body: ContentWidth(
        child: ListView(children: [
          FormSection(hint: s('importIntro'), children: [
            for (final (kind, icon) in const [('follows', Icons.person_add_alt), ('blocks', Icons.block), ('mutes', Icons.volume_off_outlined)])
              ListTile(
                enabled: !_busy,
                leading: Icon(icon),
                title: Text(s('import_$kind')),
                trailing: const Icon(Icons.upload_file, size: 20),
                onTap: () => _pick(kind),
              ),
          ]),
        ]),
      ),
    );
  }
}

/// Asks, with the number of accounts found in [csv], then sends them.
Future<void> importAccounts(BuildContext context, String kind, String csv) async {
  final s = S.of(context);
  final found = accountsInCsv(csv);
  if (found.isEmpty) return toast(context, s('importNone'));
  final n = {'n': found.length};
  if (!await confirm(context, s.f('importAsk_$kind', n), s('importStart'), danger: kind != 'follows') || !context.mounted) return;
  final api = context.read<AppState>().api;
  await attempt(context, () => api.importAccounts(kind, found), done: s.f('importStarted', n));
}
