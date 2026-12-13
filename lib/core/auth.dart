import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;

import 'api.dart';

/// Phones and macOS get the callback through the app's own URL scheme.
/// Linux and Windows have no such scheme, so the system browser comes back
/// to a short-lived server on localhost instead (the server accepts http
/// redirect URIs with a real host).
const mobileRedirect = 'com.qfiber.hybridsocial://oauth';
const desktopPort = 43823;
const desktopRedirect = 'http://localhost:$desktopPort/callback';
const scopes = 'read write follow push';

bool get usesLocalhostRedirect => !kIsWeb && (Platform.isLinux || Platform.isWindows);
String get redirectUri => usesLocalhostRedirect ? desktopRedirect : mobileRedirect;

/// One signed-in account on one server.
class Session {
  final String domain;
  final String token;
  final String accountId;
  final String handle;
  final String? displayName;
  final String? avatarUrl;
  final String? refreshToken;
  final DateTime? expiresAt;

  Session({
    required this.domain,
    required this.token,
    required this.accountId,
    required this.handle,
    this.displayName,
    this.avatarUrl,
    this.refreshToken,
    this.expiresAt,
  });

  /// Refresh a week before the server's expiry (60 days by default).
  bool get needsRefresh =>
      refreshToken != null && expiresAt != null && expiresAt!.difference(DateTime.now()).inDays < 7;

  Session copyWith({String? token, String? refreshToken, DateTime? expiresAt, String? displayName, String? avatarUrl}) =>
      Session(
        domain: domain,
        token: token ?? this.token,
        accountId: accountId,
        handle: handle,
        displayName: displayName ?? this.displayName,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        refreshToken: refreshToken ?? this.refreshToken,
        expiresAt: expiresAt ?? this.expiresAt,
      );

  String get key => '$accountId@$domain';
  String get label => '@$handle@$domain';

  Map<String, dynamic> toJson() => {
        'domain': domain,
        'token': token,
        'account_id': accountId,
        'handle': handle,
        'display_name': displayName,
        'avatar_url': avatarUrl,
        'refresh_token': refreshToken,
        'expires_at': expiresAt?.toIso8601String(),
      };

  factory Session.fromJson(Map<String, dynamic> j) => Session(
        domain: j['domain'],
        token: j['token'],
        accountId: j['account_id'],
        handle: j['handle'] ?? '',
        displayName: j['display_name'],
        avatarUrl: j['avatar_url'],
        refreshToken: j['refresh_token'],
        expiresAt: DateTime.tryParse(j['expires_at'] ?? ''),
      );
}

/// Stores sessions (tokens included) in the platform keychain / keyring, and
/// the OAuth app registration per server so we register only once.
class SessionStore {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );
  static const _kSessions = 'sessions';
  static const _kActive = 'active_session';

  static Future<List<Session>> load() async {
    final raw = await _storage.read(key: _kSessions);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((e) => Session.fromJson((e as Map).cast())).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<Session> sessions) =>
      _storage.write(key: _kSessions, value: jsonEncode(sessions.map((s) => s.toJson()).toList()));

  static Future<String?> activeKey() => _storage.read(key: _kActive);
  static Future<void> setActive(String? key) =>
      key == null ? _storage.delete(key: _kActive) : _storage.write(key: _kActive, value: key);

  static Future<Map<String, dynamic>?> appFor(String domain) async {
    final raw = await _storage.read(key: 'app:$domain:$redirectUri');
    return raw == null ? null : (jsonDecode(raw) as Map).cast<String, dynamic>();
  }

  static Future<void> saveApp(String domain, Map<String, dynamic> app) =>
      _storage.write(key: 'app:$domain:$redirectUri', value: jsonEncode(app));

  static Future<void> forgetApp(String domain) => _storage.delete(key: 'app:$domain:$redirectUri');
}

/// OAuth 2 authorization-code flow with PKCE against the server's
/// Mastodon-compatible endpoints (/api/v1/apps, /oauth/authorize, /oauth/token).
class OAuth {
  static String _random(int n) {
    final r = Random.secure();
    return base64UrlEncode(List.generate(n, (_) => r.nextInt(256))).replaceAll('=', '');
  }

  static Future<Map<String, dynamic>> _registerApp(String domain) async {
    final cached = await SessionStore.appFor(domain);
    if (cached != null) return cached;
    final api = Api(domain);
    final j = await api.post('/api/v1/apps', {
      'client_name': 'HybridSocial',
      'redirect_uris': redirectUri,
      'scopes': scopes,
      'website': 'https://github.com/qfiber/hybridsocial-app',
    });
    final app = {'client_id': j['client_id'], 'client_secret': j['client_secret']};
    await SessionStore.saveApp(domain, app);
    return app;
  }

  /// Opens the server's sign-in page and returns a new [Session].
  /// Throws [ApiException] with the server's message on failure, or
  /// a PlatformException with code CANCELED if the user closed the page.
  static Future<Session> signIn(String domain, {bool retried = false}) async {
    final app = await _registerApp(domain);
    final verifier = _random(48);
    final challenge = base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
    final state = _random(16);

    final url = Uri.https(domain, '/oauth/authorize', {
      'response_type': 'code',
      'client_id': app['client_id'],
      'redirect_uri': redirectUri,
      'scope': scopes,
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
    });

    final result = await FlutterWebAuth2.authenticate(
      url: url.toString(),
      callbackUrlScheme: usesLocalhostRedirect ? 'http://localhost:$desktopPort' : 'com.qfiber.hybridsocial',
      options: const FlutterWebAuth2Options(useWebview: false),
    );

    final back = Uri.parse(result);
    if (back.queryParameters['state'] != state) {
      throw ApiException(0, 'state mismatch');
    }
    final err = back.queryParameters['error'];
    if (err != null) {
      // A server that lost our registration answers invalid_client: register again once.
      if (!retried && err.contains('client')) {
        await SessionStore.forgetApp(domain);
        return signIn(domain, retried: true);
      }
      throw ApiException(400, back.queryParameters['error_description'] ?? err);
    }
    final code = back.queryParameters['code'];
    if (code == null) throw ApiException(0, 'no code');

    final r = await http.post(Uri.https(domain, '/oauth/token'),
        headers: {'Accept': 'application/json', 'User-Agent': appUserAgent},
        body: {
          'grant_type': 'authorization_code',
          'code': code,
          'client_id': app['client_id'],
          'client_secret': app['client_secret'] ?? '',
          'redirect_uri': redirectUri,
          'code_verifier': verifier,
        });
    final tok = _tokenResult(r);
    final me = await Api(domain, token: tok.token).me();
    return Session(
      domain: domain,
      token: tok.token,
      accountId: me.id,
      handle: me.handle,
      displayName: me.displayName,
      avatarUrl: me.avatarUrl,
      refreshToken: tok.refresh,
      expiresAt: tok.expires,
    );
  }

  static ({String token, String? refresh, DateTime? expires}) _tokenResult(http.Response r) {
    if (r.statusCode != 200) {
      String msg = 'HTTP ${r.statusCode}';
      try {
        final j = jsonDecode(r.body);
        msg = j['error_description'] ?? j['error'] ?? msg;
      } catch (_) {}
      throw ApiException(r.statusCode, msg);
    }
    final j = jsonDecode(r.body) as Map;
    final exp = j['expires_in'];
    return (
      token: j['access_token'] as String,
      refresh: j['refresh_token'] as String?,
      expires: exp is num ? DateTime.now().add(Duration(seconds: exp.toInt())) : null,
    );
  }

  /// Trade the refresh token for a new pair (the server rotates both).
  static Future<Session> refresh(Session s) async {
    final app = await SessionStore.appFor(s.domain);
    if (app == null || s.refreshToken == null) throw ApiException(401, 'no refresh token');
    final r = await http.post(Uri.https(s.domain, '/oauth/token'),
        headers: {'Accept': 'application/json', 'User-Agent': appUserAgent},
        body: {
          'grant_type': 'refresh_token',
          'refresh_token': s.refreshToken!,
          'client_id': app['client_id'],
          'client_secret': app['client_secret'] ?? '',
        }).timeout(const Duration(seconds: 20));
    final tok = _tokenResult(r);
    return s.copyWith(token: tok.token, refreshToken: tok.refresh, expiresAt: tok.expires);
  }

  static Future<void> revoke(Session s) async {
    final app = await SessionStore.appFor(s.domain);
    if (app == null) return;
    try {
      await http.post(Uri.https(s.domain, '/oauth/revoke'), body: {
        'token': s.token,
        'client_id': app['client_id'],
        'client_secret': app['client_secret'] ?? '',
      }).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }
}
