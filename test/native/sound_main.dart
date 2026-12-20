import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:hybridsocial/core/desktop_player.dart';

import '../sounds.dart';

/// Measures the samples with the decoder of the system it runs on, through the
/// app's own native code. Run by test/native/run.sh, which reads what it prints.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DesktopPlayer.register();
  runApp(const SizedBox());
  var ok = true;
  final dir = Directory.systemTemp.createTempSync('sound');
  for (final name in sounds.keys) {
    String? wrong;
    try {
      wrong = await checkSound(name, dir);
    } catch (e) {
      wrong = '$e';
    }
    // Apple's decoder has no WebM: those keep the plain line.
    if (wrong != null && !(wrong == 'flat' && name == 'web.webm')) ok = false;
    debugPrint('SOUND $name: ${wrong ?? 'right'}');
  }
  debugPrint(ok ? 'SOUNDS PASSED' : 'SOUNDS FAILED');
}
