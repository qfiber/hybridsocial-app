import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The window on GNU/Linux and Windows: whether closing it only minimizes the
/// app to the taskbar (it keeps running and notifying) or quits it.
class DesktopWindow {
  static const _channel = MethodChannel('hybridsocial/window');

  static bool get offered => !kIsWeb && (Platform.isLinux || Platform.isWindows);

  static Future<void> minimizeOnClose(bool on) async {
    if (!offered) return;
    try {
      await _channel.invokeMethod('setMinimizeOnClose', on);
    } on MissingPluginException {
      // An older runner: closing quits, as before.
    } on PlatformException catch (e) {
      debugPrint('window: ${e.message}');
    }
  }
}
