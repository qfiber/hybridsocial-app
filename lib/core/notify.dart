import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unifiedpush/unifiedpush.dart';
import 'package:workmanager/workmanager.dart';

import '../l10n/strings.dart';
import 'api.dart';
import 'auth.dart';
import 'desktop_window.dart';
import 'models.dart';
import 'outbox.dart';

/// Where a tapped notification leads; see [Notify.payload].
typedef NotificationTap = ({String account, String? id, bool outbox, String? type, String? targetType, String? targetId});

/// Real notifications, three ways, so they arrive on every setup:
///
///  * **UnifiedPush (Android)** — the server already sends standard Web Push
///    (VAPID, RFC 8291). A UnifiedPush distributor (ntfy, NextPush …) gives
///    us an endpoint; we register it with /api/v1/push/subscription and the
///    distributor wakes the app with the decrypted message. Without one, the
///    app is its own distributor through Google's services, where the phone has
///    them ([google]); Google passes the encrypted message on unread. No relay
///    server is needed.
///  * **Periodic check (Android)** — WorkManager asks /api/v1/notifications
///    every ~15 minutes for accounts that have no working push endpoint.
///  * **While running (desktop)** — a timer does the same check every
///    2 minutes and shows system notifications.
///
/// iOS needs APNs and a relay; that part is left to the project maintainer
/// (see docs/PUSH.md).
class Notify {
  static final _local = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static const pollTask = 'hs-poll-notifications';
  static Timer? _desktopTimer;

  static bool isAndroid = !kIsWeb && Platform.isAndroid; // tests set it
  static bool get isDesktop => !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  // ---- Taps ----------------------------------------------------------------

  /// What a notification leads to: [account] is a session's key; [id] a
  /// notification of the server, [outbox] the list of what waits.
  static String payload(String account, {String? id, bool outbox = false, String? type, String? targetType, String? targetId}) =>
      jsonEncode({'a': account, 'n': ?id, if (outbox) 'o': true, 'y': ?type, 't': ?targetType, 'i': ?targetId});

  static NotificationTap? parseTap(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final j = jsonDecode(payload);
      if (j is! Map || j['a'] is! String) return null;
      String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
      return (account: j['a'] as String, id: str(j['n']), outbox: j['o'] == true, type: str(j['y']), targetType: str(j['t']), targetId: str(j['i']));
    } catch (_) {
      return null;
    }
  }

  /// Taps while the app runs; the one that started it waits in [takeLaunchTap].
  static final taps = StreamController<NotificationTap>.broadcast();
  static NotificationTap? _launchTap;
  static NotificationTap? takeLaunchTap() {
    final t = _launchTap;
    _launchTap = null;
    return t;
  }

  static Future<void> initLocal() async {
    if (_ready) return;
    // Apple's systems would ask here, before the app has drawn anything:
    // [requestPermission] does, after signing in.
    const apple = DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false);
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: apple,
      macOS: apple,
      linux: LinuxInitializationSettings(defaultActionName: 'Open'),
      windows: WindowsInitializationSettings(
        appName: 'HybridSocial',
        appUserModelId: 'com.qfiber.hybridsocial',
        guid: 'b6f1d1a4-5c0e-4a7b-9d55-3f2f0e7a9c11',
      ),
    );
    try {
      await _local.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (r) {
          final t = parseTap(r.payload);
          if (t != null) taps.add(t);
          // Hidden in the tray or minimized: the window comes forward.
          unawaited(DesktopWindow.show());
        },
      );
      _ready = true;
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) _launchTap = parseTap(launch!.notificationResponse?.payload);
    } catch (e) {
      debugPrint('notifications init failed: $e');
    }
  }

  static Future<bool> requestPermission() async {
    await initLocal();
    if (isAndroid) {
      final a = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await a?.requestNotificationsPermission() ?? true;
    }
    if (!kIsWeb && Platform.isIOS) {
      final i = _local.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      return await i?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
    }
    if (!kIsWeb && Platform.isMacOS) {
      final m = _local.resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>();
      return await m?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
    }
    return true;
  }

  static Future<void> show(String title, String body, {String? tag, String? payload}) async {
    await initLocal();
    if (!_ready) return;
    const details = NotificationDetails(
      android: AndroidNotificationDetails('notifications', 'Notifications',
          importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.social),
      iOS: DarwinNotificationDetails(),
      macOS: DarwinNotificationDetails(),
      linux: LinuxNotificationDetails(),
    );
    final id = (tag ?? '$title$body${DateTime.now().millisecondsSinceEpoch}').hashCode & 0x7fffffff;
    await _local.show(id: id, title: title, body: body, notificationDetails: details, payload: payload);
  }

  // ---- Text of one notification ------------------------------------------

  static String _lang() {
    final l = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return S.pick(l);
  }

  static String titleFor(S s, AppNotification n) {
    final key = 'n_${n.type}';
    final name = n.account?.name ?? '';
    final text = s.t(key) == key ? s.t('n_other') : s.t(key);
    return text.replaceAll('{name}', name);
  }

  static String bodyFor(AppNotification n) {
    final html = n.post?.contentHtml ?? '';
    return html
        .replaceAll(RegExp(r'<br\s*/?>|</p>'), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .trim();
  }

  // ---- Polling -----------------------------------------------------------

  static String _seenKey(Session s) => 'seen_notif:${s.key}';
  static String pushOkKey(Session s) => 'push_ok:${s.key}';

  /// Fetches new notifications for every account and shows them.
  /// [skipPushed] leaves out accounts whose push endpoint works.
  static Future<void> checkAll({bool skipPushed = true}) async {
    final prefs = await SharedPreferences.getInstance();
    final sessions = await SessionStore.load();
    final s = S(prefs.getString('lang') ?? _lang());
    for (final session in sessions) {
      if (skipPushed && (prefs.getBool(pushOkKey(session)) ?? false)) continue;
      try {
        final api = Api(session.domain, token: session.token);
        final seen = prefs.getString(_seenKey(session));
        final list = await api.notificationsSince(seen);
        if (list.isEmpty) continue;
        // First run: remember where we are without flooding old items.
        if (seen != null) {
          final fresh = list.where((n) => !n.read).take(5).toList().reversed;
          for (final n in fresh) {
            final who = sessions.length > 1 ? ' · ${session.label}' : '';
            await show('${titleFor(s, n)}$who', bodyFor(n), tag: '${session.key}:${n.id}', payload: payload(session.key, id: n.id));
          }
        }
        await prefs.setString(_seenKey(session), list.first.id);
      } catch (e) {
        debugPrint('poll ${session.label}: $e');
      }
    }
  }

  /// Sends what waits in the [Outbox], and tells of what was refused. Returns
  /// the accounts whose session is over.
  static Future<Set<String>> sendWaiting(List<Session> sessions, {bool now = false}) async {
    final List<OutboxItem> failed;
    final Set<String> expired;
    try {
      (:failed, :expired) = await Outbox.flush(sessions, now: now);
    } catch (e) {
      debugPrint('outbox: $e'); // a full disk, say: what waits is still there
      return const {};
    }
    if (failed.isNotEmpty) {
      final s = S((await SharedPreferences.getInstance()).getString('lang') ?? _lang());
      for (final i in failed) {
        await show(s(switch (i.kind) { 'post' => 'outboxPostFailed', 'message' => 'outboxMessageFailed', _ => 'outboxActionFailed' }), i.text, tag: 'outbox:${i.id}', payload: payload(i.account, outbox: true));
      }
    }
    return expired;
  }

  /// Marks the newest notification as seen so polling won't repeat it after
  /// the user opened the list in the app.
  static Future<void> markSeen(Session s, String newestId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_seenKey(s), newestId);
  }

  static bool? _planned;

  /// The periodic check runs only while some account has no working push, or
  /// something is [waiting] to be sent.
  static Future<void> planBackground(List<Session> sessions, {required bool waiting}) async {
    if (isAndroid) {
      final prefs = await SharedPreferences.getInstance();
      final needed = waiting || sessions.any((s) => !(prefs.getBool(pushOkKey(s)) ?? false));
      if (needed != _planned) await (needed ? _startBackground() : _stopBackground());
    } else {
      await (sessions.isEmpty ? _stopBackground() : _startBackground());
    }
  }

  static Future<void> _startBackground() async {
    if (isAndroid) {
      _planned = true;
      try {
        await Workmanager().initialize(callbackDispatcher);
        await Workmanager().registerPeriodicTask(
          pollTask,
          pollTask,
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      } catch (e) {
        debugPrint('workmanager: $e');
      }
    } else if (isDesktop) {
      _desktopTimer ??= Timer.periodic(const Duration(minutes: 2), (_) => checkAll(skipPushed: false));
    }
  }

  static Future<void> _stopBackground() async {
    _desktopTimer?.cancel();
    _desktopTimer = null;
    if (isAndroid) {
      _planned = false;
      try {
        await Workmanager().cancelByUniqueName(pollTask);
      } catch (_) {}
    }
  }

  // ---- UnifiedPush -------------------------------------------------------

  /// The app's own package: its built-in distributor, through Google.
  static const google = 'com.qfiber.hybridsocial';

  /// Set when the user chose the periodic check over any push service.
  static const _pollOnly = 'push_poll_only';

  static bool _upInit = false;

  /// Must run at every start (also when the distributor wakes the app in
  /// the background with --unifiedpush-bg).
  static Future<void> initUnifiedPush(List<String> args) async {
    if (!isAndroid || _upInit) return;
    _upInit = true;
    try {
      await UnifiedPush.initialize(
        onNewEndpoint: _onNewEndpoint,
        onRegistrationFailed: (reason, instance) => _setPushOk(instance, false),
        onUnregistered: (instance) => _setPushOk(instance, false),
        onMessage: _onMessage,
      );
    } catch (e) {
      debugPrint('unifiedpush init: $e');
    }
  }

  static Future<void> _setPushOk(String instance, bool ok) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('push_ok:$instance', ok);
    // Push stopped working: the check takes over, even if the app isn't opened.
    // The other way round is left to the app, which knows what waits.
    if (!ok) await _startBackground();
  }

  static Future<Session?> _sessionFor(String instance) async {
    final all = await SessionStore.load();
    for (final s in all) {
      if (s.key == instance) return s;
    }
    return null;
  }

  static Future<void> _onNewEndpoint(PushEndpoint endpoint, String instance) async {
    final s = await _sessionFor(instance);
    final keys = endpoint.pubKeySet;
    if (s == null || keys == null) return;
    try {
      await Api(s.domain, token: s.token).pushSubscribe(endpoint.url, keys.pubKey, keys.auth);
      final prefs = await SharedPreferences.getInstance();
      final old = prefs.getString('push_endpoint:$instance');
      await prefs.setString('push_endpoint:$instance', endpoint.url);
      if (old != null && old != endpoint.url) {
        try {
          await Api(s.domain, token: s.token).pushUnsubscribe(old);
        } catch (_) {} // the server drops it when a push to it fails
      }
      await _setPushOk(instance, true);
    } catch (e) {
      debugPrint('push subscribe failed: $e');
      await _setPushOk(instance, false);
    }
  }

  static Future<void> _onMessage(PushMessage message, String instance) async {
    // The server encrypts every push. One that isn't came from someone else
    // who learned the endpoint's address.
    if (!message.decrypted) return;
    String title = 'HybridSocial', body = '';
    String? tag, type, targetType, targetId;
    try {
      final j = jsonDecode(utf8.decode(message.content));
      if (j is Map) {
        title = (j['title'] as String?) ?? title;
        body = (j['body'] as String?) ?? '';
        tag = (j['tag'] ?? j['notification_id'])?.toString();
        final data = j['data'];
        if (data is Map) {
          type = data['type']?.toString();
          // The server words it in English; the app has the reader's language.
          final name = data['actor_name']?.toString();
          final s = S((await SharedPreferences.getInstance()).getString('lang') ?? _lang());
          final key = 'n_$type';
          if (type != null && s.t(key) != key) {
            title = s.f(key, {'name': name ?? s('someone')});
            body = type == 'direct_message' ? s('pushMessageBody') : '';
          }
          targetType = data['target_type']?.toString();
          targetId = data['target_id']?.toString();
        }
      }
    } catch (_) {
      body = utf8.decode(message.content, allowMalformed: true);
    }
    final sessions = await SessionStore.load();
    if (sessions.length > 1) {
      final s = sessions.where((x) => x.key == instance).firstOrNull;
      if (s != null) title = '$title · ${s.label}';
    }
    // The server tags each push "notification-<id>".
    final id = tag?.startsWith('notification-') ?? false ? tag!.substring(13) : null;
    await show(title, body, tag: tag == null ? null : '$instance:$tag', payload: payload(instance, id: id, type: type, targetType: targetType, targetId: targetId));
  }

  static Future<List<String>> distributors() async {
    if (!isAndroid) return [];
    try {
      return await UnifiedPush.getDistributors();
    } catch (_) {
      return [];
    }
  }

  /// The distributor in use, or null when the periodic check does the work.
  static Future<String?> distributor() async {
    if (!isAndroid) return null;
    try {
      return await UnifiedPush.getDistributor();
    } catch (_) {
      return null;
    }
  }

  /// Leaves push for the periodic check, until a distributor is chosen.
  static Future<void> usePolling(List<Session> sessions) async {
    await (await SharedPreferences.getInstance()).setBool(_pollOnly, true);
    for (final s in sessions) {
      await unregisterPush(s);
    }
  }

  /// Registers [s] with [distributor], or else the saved or default one.
  /// Returns false when there is none or the user chose the periodic check,
  /// which then covers this account.
  static Future<bool> registerPush(Session s, String? vapidKey, {String? distributor}) async {
    if (!isAndroid) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (distributor != null) {
        await prefs.remove(_pollOnly);
        await UnifiedPush.saveDistributor(distributor);
      } else if (prefs.getBool(_pollOnly) ?? false) {
        return false;
      } else if (!await UnifiedPush.tryUseCurrentOrDefaultDistributor()) {
        return false;
      }
      await UnifiedPush.register(instance: s.key, vapid: vapidKey);
      return true;
    } catch (e) {
      debugPrint('push register: $e');
      return false;
    }
  }

  static Future<void> unregisterPush(Session s) async {
    final prefs = await SharedPreferences.getInstance();
    final endpoint = prefs.getString('push_endpoint:${s.key}');
    if (endpoint != null) {
      try {
        await Api(s.domain, token: s.token).pushUnsubscribe(endpoint);
      } catch (_) {}
    }
    await prefs.remove('push_endpoint:${s.key}');
    await prefs.remove('push_ok:${s.key}');
    await prefs.remove(_seenKey(s));
    if (isAndroid) {
      try {
        await UnifiedPush.unregister(s.key);
      } catch (_) {}
    }
  }
}

/// WorkManager entry point: runs in its own isolate, without the UI.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, _) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    await Outbox.open();
    await Notify.sendWaiting(await SessionStore.load());
    await Notify.checkAll();
    return true;
  });
}
