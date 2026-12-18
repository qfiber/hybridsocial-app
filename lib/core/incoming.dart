import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What another app shared with this one (Android's share menu): text, a
/// link, and files already copied into the app's cache.
class Shared {
  final String text;
  final String? link;
  final List<String> files;
  const Shared({this.text = '', this.link, this.files = const []});

  factory Shared.fromMap(Map m) {
    final text = [m['subject'], m['text']].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().join('\n\n');
    return Shared(text: text, link: m['link'] as String?, files: [for (final f in (m['files'] as List?) ?? const []) if (f is String) f]);
  }

  bool get isEmpty => text.isEmpty && link == null && files.isEmpty;

  /// A shared text that is only a web address, which may be one of the app's
  /// own pages: a profile, post or group.
  Uri? get onlyLink {
    final l = link ?? (files.isEmpty && !text.contains(RegExp(r'\s')) ? text : null);
    final u = l == null ? null : Uri.tryParse(l);
    return u != null && (u.isScheme('https') || u.isScheme('http')) && u.host.isNotEmpty ? u : null;
  }
}

class Incoming {
  static const _channel = MethodChannel('hybridsocial/share');
  static final _shared = StreamController<Shared>.broadcast();
  static bool _listening = false;

  /// What is shared while the app runs.
  static Stream<Shared> get shared {
    if (!_listening && defaultTargetPlatform == TargetPlatform.android) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'received' || call.arguments is! Map) return false;
        // Nobody to take it (signed out): it waits on the Android side.
        if (!_shared.hasListener) return false;
        final s = Shared.fromMap(call.arguments as Map);
        if (!s.isEmpty) _shared.add(s);
        return true;
      });
    }
    return _shared.stream;
  }

  /// Whether something shared waits, without taking it.
  static Future<bool> waiting() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>('peek') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// What was shared to start the app, once.
  static Future<Shared?> take() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final m = await _channel.invokeMethod<Map>('take');
      final s = m == null ? null : Shared.fromMap(m);
      return s == null || s.isEmpty ? null : s;
    } catch (_) {
      return null;
    }
  }
}
