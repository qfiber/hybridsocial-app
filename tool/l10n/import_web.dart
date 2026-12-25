// Brings the website's translations into the app:
//
//   dart run tool/l10n/import_web.dart [<website>/frontend/src/locales]
//
// For every language besides Arabic and English, the keys the app shares with
// the website (lib/l10n/strings_web.dart) go into lib/l10n/strings_more.dart.
import 'dart:convert';
import 'dart:io';

import 'package:hybridsocial/l10n/strings_web.dart';

void main(List<String> args) {
  final dir = Directory(args.isEmpty ? '../hybridsocial/frontend/src/locales' : args.first);
  final site = <String, Map<String, String>>{};
  for (final f in dir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (!name.endsWith('.json')) continue;
    final code = name.substring(0, name.length - 5);
    if (const {'ar', 'en', 'meta'}.contains(code)) continue;
    final j = jsonDecode(f.readAsStringSync());
    if (j is Map) site[code] = {for (final e in j.entries) if (e.value is String) '${e.key}': e.value as String};
  }
  final out = moreStringsSource(site, webStrings['en']!.keys.toSet());
  File('lib/l10n/strings_more.dart').writeAsStringSync(out);
  stdout.writeln('lib/l10n/strings_more.dart: ${site.map((k, v) => MapEntry(k, v.keys.where(webStrings['en']!.containsKey).length))}');
}

/// strings_more.dart for [site]'s texts, keeping only [keys].
String moreStringsSource(Map<String, Map<String, String>> site, Set<String> keys) {
  final b = StringBuffer()
    ..writeln("// Made by tool/l10n/import_web.dart from the website's translations")
    ..writeln('// (frontend/src/locales/<code>.json); run it again rather than editing this.')
    ..writeln()
    ..writeln("/// The website's texts in its other languages, for the keys the app shares")
    ..writeln('/// with it (strings_web.dart). Empty while the website has none.')
    ..writeln('const moreStrings = <String, Map<String, String>>{');
  for (final code in site.keys.toList()..sort()) {
    final ks = site[code]!.keys.where(keys.contains).toList()..sort();
    if (ks.isEmpty) continue;
    b.writeln('  ${_q(code)}: {');
    for (final k in ks) {
      b.writeln('    ${_q(k)}: ${_q(site[code]![k]!)},');
    }
    b.writeln('  },');
  }
  b.writeln('};');
  return b.toString();
}

String _q(String s) => "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n')}'";
