import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/languages.dart';
import '../l10n/strings.dart';

/// The window on GNU/Linux and Windows: what closing it does (hide it in the
/// tray by the clock, minimize it to the taskbar, or quit), the tray icon
/// and its menu, and bringing the window back.
class DesktopWindow {
  static const _channel = MethodChannel('hybridsocial/window');

  static bool get offered => !kIsWeb && (Platform.isLinux || Platform.isWindows);

  /// What closing can do, in the order the settings offer it.
  static const actions = ['tray', 'minimize', 'quit'];

  /// [s] gives the tray menu's words, in the app's language.
  static Future<void> setCloseAction(String action, S s) => _call('setCloseAction', {
        'action': action,
        'title': 'HybridSocial',
        'show': s('trayShow'),
        'quit': s('trayQuit'),
        'rtl': appLanguages.any((l) => l.code == s.lang && l.rtl),
      });

  /// Brings the window forward, also from the tray: a notification was clicked.
  static Future<void> show() => _call('show');

  static Future<void> _call(String method, [Object? args]) async {
    if (!offered) return;
    try {
      await _channel.invokeMethod(method, args);
    } on MissingPluginException {
      // An older runner, or a test: closing quits, as before.
    } on PlatformException catch (e) {
      debugPrint('window: ${e.message}');
    }
  }
}
