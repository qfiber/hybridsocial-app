import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:hybridsocial/core/private_dir.dart';
import 'package:hybridsocial/core/upload.dart';

/// Fits files for uploading on a real Android system. Run by
/// test/native/android_media.sh, which serves the files and checks what comes back.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  final web = HttpClient();
  Uri at(String name) => Uri.parse('http://localhost:8099/$name');
  Future<List<int>> get(String name) async => [for (final part in await (await (await web.getUrl(at(name))).close()).toList()) ...part];
  try {
    final dir = await privateTempDir();
    // Each line: a file, and its limit in bytes.
    for (final line in String.fromCharCodes(await get('list')).trim().split('\n')) {
      final [name, max] = line.split(' ');
      final file = File('${dir.path}/$name')..writeAsBytesSync(await get(name));
      var last = -1;
      final out = await fitMedia!(file, kind: (await mediaKind(file))!, maxBytes: int.parse(max), onPercent: (p) => last = p);
      debugPrint('FIT $name: ${out == null ? 'as it is' : '${out.lengthSync()} bytes, last told $last%'}');
      if (out != null) {
        final put = await web.putUrl(at('$name.out'));
        final made = out.readAsBytesSync();
        put.contentLength = made.length;
        put.add(made);
        await (await put.close()).drain<void>();
      }
    }
    debugPrint('FIT DONE');
  } catch (e) {
    debugPrint('FIT BROKEN: $e');
    debugPrint('FIT DONE');
  }
}
