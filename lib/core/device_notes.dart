import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth.dart';

/// Posts the account opened, reacted to or answered in the last day. Only on
/// this device, as the website keeps its own in the browser.
class SeenPosts {
  static const _keep = Duration(hours: 24);

  /// The server gives up to this many posts at once.
  static const _most = 100;
  static String _key(String account) => 'seen:$account';

  static List<(String, DateTime)> _read(SharedPreferences prefs, String account) {
    final from = DateTime.now().subtract(_keep);
    try {
      return [
        for (final e in jsonDecode(prefs.getString(_key(account)) ?? '[]') as List)
          if (DateTime.fromMillisecondsSinceEpoch(e[1] as int) case final at when at.isAfter(from)) ('${e[0]}', at),
      ];
    } catch (_) {
      return [];
    }
  }

  /// Newest first.
  static Future<List<(String, DateTime)>> read(Session s) async => _read(await SharedPreferences.getInstance(), s.key);

  static Future<void> mark(Session? s, String id) async {
    if (s == null || s.token.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = [(id, DateTime.now()), for (final e in _read(prefs, s.key)) if (e.$1 != id) e];
      await prefs.setString(_key(s.key), jsonEncode([for (final (id, at) in all.take(_most)) [id, at.millisecondsSinceEpoch]]));
    } catch (e) {
      debugPrint('seen posts: $e');
    }
  }

  static Future<void> clear(Session s) async => (await SharedPreferences.getInstance()).remove(_key(s.key));
}

/// Whose boosts the account hid from here. The server keeps the choice but
/// doesn't say what it is.
class HiddenBoosts {
  static String _key(String account) => 'boosts_hidden:$account';

  static Future<bool> has(Session s, String id) async =>
      (await SharedPreferences.getInstance()).getStringList(_key(s.key))?.contains(id) ?? false;

  static Future<void> set(Session s, String id, bool hidden) async {
    final prefs = await SharedPreferences.getInstance();
    final old = prefs.getStringList(_key(s.key)) ?? const [];
    await prefs.setStringList(_key(s.key), [for (final x in old) if (x != id) x, if (hidden) id]);
  }

  static Future<void> clear(Session s) async => (await SharedPreferences.getInstance()).remove(_key(s.key));
}
