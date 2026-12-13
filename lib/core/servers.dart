import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// One entry of the server list shown before sign-in.
class ServerEntry {
  final String domain;
  final String name;
  final String? description;
  final List<String> languages;
  final String category;

  ServerEntry({required this.domain, required this.name, this.description, this.languages = const [], this.category = 'general'});

  factory ServerEntry.fromJson(Map<String, dynamic> j) => ServerEntry(
        domain: '${j['domain']}'.toLowerCase(),
        name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] : '${j['domain']}',
        description: j['description'] as String?,
        languages: ((j['languages'] as List?) ?? []).map((e) => '$e').toList(),
        category: (j['category'] as String?) ?? 'general',
      );
}

/// Where the list comes from, in order:
///  1. `servers.json` bundled in the app (always available, even offline);
///  2. the same file from the app's repository, so the list can grow
///     without a new release (cached for offline use).
/// When the project's opt-in server directory exists, its JSON URL goes in
/// [remoteUrls] and nothing else changes.
class ServerDirectory {
  static const remoteUrls = [
    'https://raw.githubusercontent.com/qfiber/hybridsocial-app/main/servers.json',
  ];
  static const _cacheKey = 'servers_cache';

  static List<ServerEntry> _parse(String body) {
    final j = jsonDecode(body);
    final list = j is Map ? j['servers'] : j;
    return ((list as List?) ?? [])
        .whereType<Map>()
        .map((e) => ServerEntry.fromJson(e.cast()))
        .where((e) => _validDomain(e.domain))
        .toList();
  }

  static Future<List<ServerEntry>> bundled() async {
    try {
      return _parse(await rootBundle.loadString('servers.json'));
    } catch (_) {
      return [];
    }
  }

  /// Bundled + cached remote list immediately; [refresh] fetches the remote one.
  static Future<List<ServerEntry>> load({bool refresh = true}) async {
    final prefs = await SharedPreferences.getInstance();
    final merged = <String, ServerEntry>{};
    for (final e in await bundled()) {
      merged[e.domain] = e;
    }
    final cached = prefs.getString(_cacheKey);
    if (cached != null) {
      try {
        for (final e in _parse(cached)) {
          merged[e.domain] = e;
        }
      } catch (_) {}
    }
    if (refresh) {
      for (final url in remoteUrls) {
        try {
          final r = await http.get(Uri.parse(url), headers: {'User-Agent': appUserAgent}).timeout(const Duration(seconds: 10));
          if (r.statusCode == 200) {
            final body = utf8.decode(r.bodyBytes);
            final list = _parse(body);
            if (list.isNotEmpty) {
              await prefs.setString(_cacheKey, body);
              for (final e in list) {
                merged[e.domain] = e;
              }
            }
          }
        } catch (_) {
          // Offline or blocked: the bundled/cached list is enough.
        }
      }
    }
    return merged.values.toList();
  }

  static bool _validDomain(String d) =>
      RegExp(r'^(?=.{4,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$').hasMatch(d);

  /// Turns whatever the user typed ("https://Example.social/", "@me@example.social")
  /// into a bare domain, or null when it can't be one.
  static String? normalize(String input) {
    var s = input.trim().toLowerCase();
    if (s.isEmpty) return null;
    if (s.contains('@')) s = s.split('@').last;
    s = s.replaceFirst(RegExp(r'^[a-z]+://'), '');
    s = s.split('/').first.split('?').first.split('#').first;
    s = s.split(':').first;
    return _validDomain(s) ? s : null;
  }
}

/// Result of checking a server before signing in.
class ServerCheck {
  final ServerInfo info;
  final String? software;
  ServerCheck(this.info, this.software);

  /// The official app is made for HybridSocial; other Mastodon-compatible
  /// servers may partly work, so the UI warns instead of refusing.
  bool get isHybridSocial => software == null || software!.toLowerCase().contains('hybridsocial');

  static Future<ServerCheck> run(String domain) async {
    final api = Api(domain);
    final info = await api.instance();
    String? sw;
    try {
      sw = await api.software();
    } catch (_) {}
    return ServerCheck(info, sw);
  }
}
