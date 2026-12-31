import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/auth.dart';
import '../core/desktop_window.dart';
import '../core/device_notes.dart';
import '../core/branding.dart';
import '../core/feed_db.dart';
import '../core/filters.dart';
import '../core/image_cache.dart';
import '../core/live.dart';
import '../core/models.dart';
import '../core/notify.dart';
import '../core/outbox.dart';
import '../core/secrets.dart';
import '../core/social.dart';
import '../l10n/strings.dart';

/// Signed-in accounts, the active one, its server's identity, and the
/// user's app preferences. The whole UI rebuilds from this.
class AppState extends ChangeNotifier {
  late SharedPreferences _prefs;
  List<Session> sessions = [];
  Session? active;
  ServerInfo? server;
  bool loading = true;

  /// The computer's keyring would not open, so the accounts are out of reach.
  bool keyringLocked = false;

  /// Preferences, tier and server features of the active account.
  Capabilities caps = const Capabilities();

  /// 'server' (operator default) | 'system' | 'light' | 'dark'
  String themePref = 'server';

  /// null = device language, else 'ar' / 'en'
  String? lang;

  Api get api => Api(active!.domain, token: guest ? null : active!.token);
  bool get signedIn => active != null && !guest;

  /// Looking around a server without an account there. [active] then names the
  /// server only; it isn't among [sessions], and isn't kept.
  bool get guest => active?.token.isEmpty ?? false;
  Session? _beforeGuest;

  void browse(ServerInfo info) {
    if (!guest) _beforeGuest = active;
    active = Session(domain: info.domain, token: '', accountId: '', handle: '');
    server = info;
    caps = _cachedCaps(active!);
    filters = const [];
    notifyListeners();
  }

  /// Back to the account there was before, or to the list of servers.
  void leaveGuest() {
    if (!guest) return;
    FeedDb.clearAccount(active!.key);
    active = _beforeGuest;
    _beforeGuest = null;
    server = active == null ? null : _cachedServer(active!.domain);
    caps = active == null ? const Capabilities() : _cachedCaps(active!);
    notifyListeners();
    if (active != null) refreshFilters();
  }

  Branding get branding {
    final theme = server?.theme ?? ServerTheme(const {});
    return mapEquals(_branding.theme.raw, theme.raw) ? _branding : _branding = Branding(theme);
  }

  Branding _branding = Branding(ServerTheme(const {}));

  ThemeMode get themeMode => switch (themePref) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => branding.operatorMode,
      };

  Locale? get locale => lang == null ? null : Locale(lang!);

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    themePref = _prefs.getString('theme_pref') ?? 'server';
    lang = _prefs.getString('lang');
    remoteMedia = _prefs.getBool('remote_media') ?? true;
    cleanVoice = _prefs.getBool('clean_voice') ?? true;
    sendVoiceAtOnce = _prefs.getBool('voice_send_at_once') ?? false;
    // Earlier versions only had "minimize or quit".
    closeAction = _prefs.getString('close_action') ?? (_prefs.getBool('close_minimizes') == false ? 'quit' : 'tray');
    unawaited(DesktopWindow.setCloseAction(closeAction, _words));
    final String? key;
    try {
      sessions = await SessionStore.load();
      key = await SessionStore.activeKey();
      keyringLocked = false;
    } on KeyringLocked {
      keyringLocked = true;
      loading = false;
      notifyListeners();
      return;
    }
    await Outbox.open();
    active = sessions.where((s) => s.key == key).firstOrNull ?? sessions.firstOrNull;
    if (active != null) {
      // Show the server's look at once from the cache, then refresh it.
      server = _cachedServer(active!.domain);
      caps = _cachedCaps(active!);
      _refreshServer();
      _refreshTokenIfNeeded().then((_) {
        refreshCaps();
        refreshFilters();
      });
    }
    loading = false;
    notifyListeners();
    Outbox.changes.addListener(_planSending);
    live.opened.listen((_) => sendWaiting());
    sendWaiting();
  }

  Timer? _sendTimer;

  /// Sends what waits on the device, of every account.
  Future<void> sendWaiting({bool now = true}) async {
    final expired = await Notify.sendWaiting(sessions, now: now);
    // Signs out if the session can't be renewed; what waits stays for the next
    // sign-in to the account.
    if (expired.contains(active?.key) && await handleUnauthorized()) await Notify.sendWaiting(sessions, now: true);
    _planSending();
  }

  void _planSending() {
    _sendTimer?.cancel();
    final due = sessions.isEmpty ? null : Outbox.dueIn(sessions);
    Notify.planBackground(sessions, waiting: due != null);
    if (due != null) _sendTimer = Timer(Duration(milliseconds: due.clamp(1000, 3600000)), () => sendWaiting(now: false));
  }

  ServerInfo? _cachedServer(String domain) {
    final raw = _prefs.getString('server:$domain');
    if (raw == null) return null;
    try {
      return ServerInfo.fromJson(domain, (jsonDecode(raw) as Map).cast());
    } catch (_) {
      return null;
    }
  }

  Capabilities _cachedCaps(Session s) {
    try {
      return Capabilities.fromJson((jsonDecode(_prefs.getString('caps:${s.key}') ?? '{}') as Map).cast());
    } catch (_) {
      return const Capabilities();
    }
  }

  /// Reads the account's preferences, tier and server features again; what
  /// can't be fetched keeps its last known value.
  Future<void> refreshCaps() async {
    final s = active;
    if (s == null) return;
    try {
      final key = 'caps:${s.key}';
      final fresh = await api.capabilities();
      final old = jsonDecode(_prefs.getString(key) ?? '{}') as Map;
      final raw = jsonEncode({...old, ...fresh});
      if (raw == _prefs.getString(key) || !sessions.any((x) => x.key == s.key)) return;
      await _prefs.setString(key, raw);
      if (active?.key == s.key) {
        caps = _cachedCaps(s);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('capabilities: $e');
    }
  }

  /// The account's "autoplay videos" preference, shared with the website.
  Future<void> setAutoplay(bool on) async {
    if (caps.autoplay != on) await setPreference('auto_play_media', on, !on);
  }

  /// Changes one of the account's preferences, which the website shares.
  /// Applies at once; goes back to [before] when the server refuses it.
  Future<void> setPreference(String name, Object? value, Object? before) async {
    final s = active;
    if (s == null) return;
    final client = api;
    await _cacheMe(s, {name: value});
    if (s.token.isEmpty) return; // a visitor's choices stay on the device
    try {
      await client.updateProfile({
        'preferences': {name: value},
      });
    } catch (_) {
      await _cacheMe(s, {name: before});
      rethrow;
    }
  }

  Future<void> setDefaultVisibility(String v) async {
    final s = active;
    if (s == null) return;
    await api.updateProfile({'default_visibility': v});
    await _cacheMe(s, const {}, {'default_visibility': v});
  }

  Future<void> _cacheMe(Session s, Map<String, dynamic> preferences, [Map<String, dynamic> top = const {}]) async {
    final key = 'caps:${s.key}';
    final raw = (jsonDecode(_prefs.getString(key) ?? '{}') as Map).cast<String, dynamic>();
    final me = raw['me'] is Map ? raw['me'] as Map : {};
    final prefs = me['preferences'] is Map ? me['preferences'] as Map : {};
    raw['me'] = {
      ...me,
      ...top,
      'preferences': {...prefs, ...preferences},
    };
    await _prefs.setString(key, jsonEncode(raw));
    if (active?.key != s.key) return;
    caps = _cachedCaps(s);
    notifyListeners();
  }

  /// The account's content filters; empty until they are read.
  List<ContentFilter> filters = const [];

  Future<void> refreshFilters() async {
    final s = active;
    if (s == null) return;
    try {
      final f = await api.filters();
      if (active?.key != s.key || listEquals([for (final x in f) x.all], [for (final x in filters) x.all])) return;
      filters = f;
      notifyListeners();
    } catch (e) {
      debugPrint('filters: $e');
    }
  }

  /// This device only: load pictures and videos of other servers without a tap.
  bool remoteMedia = true;

  Future<void> setRemoteMedia(bool on) async {
    remoteMedia = on;
    notifyListeners();
    await _prefs.setBool('remote_media', on);
  }

  /// This device only: record voice messages with the phone's noise reduction.
  bool cleanVoice = true;

  Future<void> setCleanVoice(bool on) async {
    cleanVoice = on;
    notifyListeners();
    await _prefs.setBool('clean_voice', on);
  }

  /// Computers: what closing the window does (DesktopWindow.actions): hide
  /// the app in the tray by the clock or minimize it to the taskbar, where it
  /// keeps running and notifying, or quit it.
  String closeAction = 'tray';

  Future<void> setCloseAction(String v) async {
    closeAction = v;
    notifyListeners();
    await DesktopWindow.setCloseAction(v, _words);
    await _prefs.setString('close_action', v);
  }

  /// The app's words outside the widgets, such as the tray menu's.
  S get _words => S(S.pick(lang ?? WidgetsBinding.instance.platformDispatcher.locale.languageCode));

  /// This device only: a voice message goes out as soon as recording stops,
  /// without being listened to first. Off unless the user turns it on.
  bool sendVoiceAtOnce = false;

  Future<void> setSendVoiceAtOnce(bool on) async {
    sendVoiceAtOnce = on;
    notifyListeners();
    await _prefs.setBool('voice_send_at_once', on);
  }

  /// Live updates of the active account; [HomeShell] opens and closes it.
  late final live = LiveHub(() => api);

  @override
  void dispose() {
    _sendTimer?.cancel();
    Outbox.changes.removeListener(_planSending);
    live.dispose();
    super.dispose();
  }

  Future<void> _refreshServer([String? of]) async {
    final domain = of ?? active?.domain;
    if (domain == null) return;
    try {
      final raw = jsonEncode(await Api(domain).get('/api/v1/instance'));
      if (raw == _prefs.getString('server:$domain')) return;
      await _prefs.setString('server:$domain', raw);
      if (active?.domain == domain) {
        server = _cachedServer(domain);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('instance refresh: $e');
    }
  }

  Future<void> _refreshTokenIfNeeded() async {
    final s = active;
    if (s == null || !s.needsRefresh) return;
    await _refresh(s);
  }

  final _refreshing = <String, Future<bool?>>{};

  /// True: new tokens. False: the server refused, so the session is over. Null:
  /// no answer, which says nothing about the session.
  ///
  /// One at a time per account: the server replaces the refresh token on use, so
  /// a second request with the old one would be refused.
  Future<bool?> _refresh(Session s) => _refreshing[s.key] ??= () async {
        try {
          _replace(await refreshSession(s));
          return true;
        } catch (e) {
          debugPrint('token refresh: $e');
          return e is ApiException && (e.status == 400 || e.status == 401) ? false : null;
        } finally {
          _refreshing.remove(s.key);
        }
      }();

  @visibleForTesting
  Future<Session> refreshSession(Session s) => OAuth.refresh(s);

  void _replace(Session s) {
    sessions = [for (final x in sessions) x.key == s.key ? s : x];
    if (active?.key == s.key) active = s;
    SessionStore.save(sessions);
    notifyListeners();
  }

  /// Called when any request answered 401: try the refresh token once,
  /// sign out only when the server refuses that too.
  Future<bool> handleUnauthorized() async {
    final s = active;
    if (s == null || guest) return false;
    if (s.refreshToken != null) {
      final refreshed = await _refresh(s);
      if (refreshed != false) return refreshed ?? false;
    }
    await signOut(s, revoke: false);
    return false;
  }

  Future<void> signIn(String domain) async {
    final s = await OAuth.signIn(domain);
    // Before Home opens, so that the rules come first.
    await _refreshServer(domain);
    sessions = [...sessions.where((x) => x.key != s.key), s];
    await SessionStore.save(sessions);
    await switchTo(s);
    await Notify.requestPermission();
    await enablePush(s);
    _planSending();
  }

  static String _rulesKey(Session s) => 'rules_accepted:${s.key}';

  /// The active account hasn't accepted the server's rules on this device yet.
  /// Kept here: the server has no place for it.
  bool get rulesDue => signedIn && (server?.rules.isNotEmpty ?? false) && _prefs.getBool(_rulesKey(active!)) != true;

  Future<void> acceptRules() async {
    await _prefs.setBool(_rulesKey(active!), true);
    notifyListeners();
  }

  Future<void> switchTo(Session s) async {
    if (guest) FeedDb.clearAccount(active!.key);
    active = s;
    _beforeGuest = null;
    filters = const [];
    server = _cachedServer(s.domain);
    caps = _cachedCaps(s);
    await SessionStore.setActive(s.key);
    notifyListeners();
    await _refreshServer();
    await _refreshTokenIfNeeded();
    await refreshCaps();
    await refreshFilters();
  }

  Future<void> signOut(Session s, {bool revoke = true}) async {
    await Notify.unregisterPush(s);
    if (revoke) await OAuth.revoke(s);
    FeedDb.clearAccount(s.key);
    Outbox.forgetKept(s.key);
    if (revoke) Outbox.clearAccount(s.key);
    await AppImageCache.clear();
    await _prefs.remove('caps:${s.key}');
    await SeenPosts.clear(s);
    await HiddenBoosts.clear(s);
    sessions = sessions.where((x) => x.key != s.key).toList();
    await SessionStore.save(sessions);
    if (active?.key == s.key) {
      active = sessions.firstOrNull;
      filters = const [];
      server = active == null ? null : _cachedServer(active!.domain);
      caps = active == null ? const Capabilities() : _cachedCaps(active!);
      await SessionStore.setActive(active?.key);
      if (active != null) {
        _refreshServer();
        refreshCaps();
        refreshFilters();
      }
    }
    _planSending();
    notifyListeners();
  }

  /// Registers UnifiedPush for [s]; true when a distributor took it.
  Future<bool> enablePush(Session s, {String? distributor}) async {
    var vapid = s.domain == server?.domain ? server?.vapidKey : null;
    if (vapid == null) {
      try {
        vapid = (await Api(s.domain).instance()).vapidKey;
      } catch (_) {}
    }
    final ok = await Notify.registerPush(s, vapid, distributor: distributor);
    notifyListeners();
    return ok;
  }

  /// Every account gets its notifications through [distributor], or by the
  /// periodic check when null.
  Future<void> choosePush(String? distributor) async {
    if (distributor == null) {
      await Notify.usePolling(sessions);
      _planSending();
      notifyListeners();
      return;
    }
    for (final s in sessions) {
      await enablePush(s, distributor: distributor);
    }
  }

  bool pushOk(Session s) => _prefs.getBool(Notify.pushOkKey(s)) ?? false;

  Future<void> reloadPrefs() async {
    await _prefs.reload();
    notifyListeners();
  }

  Future<void> setTheme(String v) async {
    themePref = v;
    await _prefs.setString('theme_pref', v);
    notifyListeners();
  }

  Future<void> setLang(String? v) async {
    lang = v;
    if (v == null) {
      await _prefs.remove('lang');
    } else {
      await _prefs.setString('lang', v);
    }
    notifyListeners();
    unawaited(DesktopWindow.setCloseAction(closeAction, _words));
  }

  /// Updates the cached name/avatar of the active session after a refresh of /me.
  void updateMe(Account me) {
    final s = active;
    if (s == null) return;
    if (s.displayName == me.displayName && s.avatarUrl == me.avatarUrl) return;
    _replace(s.copyWith(displayName: me.displayName, avatarUrl: me.avatarUrl));
  }
}
