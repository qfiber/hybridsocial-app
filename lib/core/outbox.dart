import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' hide Session;

import 'api.dart';
import 'auth.dart';
import 'social.dart';

/// True when the server gave no answer, so trying again later makes sense.
bool noAnswer(Object e) =>
    (e is ApiException && e.status == 0) ||
    e is TimeoutException ||
    e is http.ClientException ||
    e is SocketException ||
    e is TlsException ||
    e is HttpException;

/// A file that goes with a waiting item.
class OutboxFile {
  /// The app's own copy; null for media that only exists on the server.
  final String? path;
  final String alt;

  /// Set once uploaded, so that the next attempt doesn't upload again.
  String? mediaId, type;
  OutboxFile({this.path, this.alt = '', this.mediaId, this.type});

  factory OutboxFile.fromJson(Map<String, dynamic> j) =>
      OutboxFile(path: j['path'], alt: j['alt'] ?? '', mediaId: j['media_id'], type: j['type']);
  Map<String, dynamic> toJson() => {'path': path, 'alt': alt, 'media_id': mediaId, 'type': type};
}

/// [ask]: only the person can tell whether to send it, see [OutboxItem.why].
enum OutboxState { waiting, sending, failed, ask }

/// One post, message or action that waits to be sent.
class OutboxItem {
  final int id;
  final String account, thread, key;

  /// `post`, `message` or `action`.
  final String kind;

  /// What a post is made of (see [Api.postBody]), or a message's `conversation`,
  /// `content` and `reply_to_id`. Names that start with `_` stay on the device:
  /// what the composer needs to open it again, and the draft it came from.
  final Map<String, dynamic> data;
  final List<OutboxFile> files;
  final int attempts;
  final OutboxState state;
  final DateTime createdAt;

  /// When the first attempt went out whose answer never came.
  final DateTime? maybeSentAt;

  /// The refusal of a failed item, or for [OutboxState.ask] why it asks:
  /// `maybe_sent`, `late`, or `editing` when it was opened and not finished.
  final Map<String, dynamic>? error;

  OutboxItem._(Row r)
      : id = r['id'] as int,
        account = r['account'] as String,
        kind = r['kind'] as String,
        thread = r['thread'] as String,
        key = r['key'] as String,
        data = (jsonDecode(r['data'] as String) as Map).cast(),
        files = [for (final f in jsonDecode(r['files'] as String) as List) OutboxFile.fromJson((f as Map).cast())],
        attempts = r['attempts'] as int,
        state = OutboxState.values.byName(r['state'] as String),
        createdAt = DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        maybeSentAt = r['maybe_sent_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['maybe_sent_at'] as int),
        error = r['error'] == null ? null : (jsonDecode(r['error'] as String) as Map).cast();

  bool get isPost => kind == 'post';
  String get text => '${data['content'] ?? ''}';
  String? get why => error?['why'] as String?;

  /// The server's refusal, to be worded like any other.
  ApiException get refusal => ApiException(error?['status'] ?? 0, error?['message'] ?? '', ((error?['body'] as Map?) ?? const {}).cast());
}

/// Posts, replies and messages that couldn't be sent, kept on the device until
/// they are. Each belongs to one account and is only ever sent as that account.
///
/// The app and Android's background task may both run [flush]; a lease in the
/// database lets one of them send at a time.
class Outbox {
  static Database? _db;
  static late Directory _dir;

  /// Counts up whenever an item is added, changes or goes.
  static final changes = ValueNotifier<int>(0);

  @visibleForTesting
  static Api Function(Session s) apiFor = (s) => Api(s.domain, token: s.token);

  static Future<void> open() async {
    if (_db != null) return;
    try {
      openAt(Directory('${(await getApplicationSupportDirectory()).path}/outbox'));
    } catch (e) {
      debugPrint('outbox: $e');
    }
  }

  @visibleForTesting
  static void openAt(Directory dir) {
    _db?.close();
    _db = null;
    _dir = dir..createSync(recursive: true);
    // Private posts and messages: on a computer, other users mustn't read them.
    if (Platform.isLinux || Platform.isMacOS) Process.runSync('chmod', ['700', dir.path]);
    final db = sqlite3.open('${dir.path}/outbox.sqlite');
    db.execute('''
      PRAGMA journal_mode = WAL;
      PRAGMA secure_delete = ON;
      PRAGMA busy_timeout = 5000;
      CREATE TABLE IF NOT EXISTS outbox (
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        account       TEXT NOT NULL,
        kind          TEXT NOT NULL,
        thread        TEXT NOT NULL,
        data          TEXT NOT NULL,
        files         TEXT NOT NULL,
        key           TEXT NOT NULL,
        attempts      INTEGER NOT NULL DEFAULT 0,
        state         TEXT NOT NULL DEFAULT 'waiting',
        next_at       INTEGER NOT NULL DEFAULT 0,
        maybe_sent_at INTEGER,
        error         TEXT,
        created_at    INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS chat_drafts (
        account TEXT NOT NULL,
        thread  TEXT NOT NULL,
        text    TEXT NOT NULL,
        PRIMARY KEY (account, thread)
      );
      CREATE TABLE IF NOT EXISTS lease (id INTEGER PRIMARY KEY, until INTEGER NOT NULL);
      INSERT OR IGNORE INTO lease VALUES (1, 0);
    ''');
    _db = db;
  }

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  static String newKey() {
    final r = Random.secure();
    return [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  // ---- The store ------------------------------------------------------------

  /// The account's posts and messages, oldest first.
  static List<OutboxItem> items(String account, {String? thread}) => [
        for (final r in _db?.select("SELECT * FROM outbox WHERE account = ? AND kind <> 'action' AND (?2 IS NULL OR thread = ?2) ORDER BY id", [account, thread]) ?? const <Row>[])
          OutboxItem._(r),
      ];

  static OutboxItem? _get(int id) => _db!.select('SELECT * FROM outbox WHERE id = ?', [id]).map(OutboxItem._).firstOrNull;

  /// Keeps an item, with its own copy of each file. [tried] when an attempt
  /// went out with [key] and may have arrived. Throws when it can't be kept.
  static Future<OutboxItem> add({
    required String account,
    required String kind,
    required String thread,
    required Map<String, dynamic> data,
    List<OutboxFile> files = const [],
    String? key,
    bool tried = false,
  }) async {
    final db = _db;
    if (db == null) throw StateError('outbox');
    final copies = await _copy(files);
    try {
      db.execute(
        'INSERT INTO outbox (account, kind, thread, data, files, key, maybe_sent_at, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [account, kind, thread, jsonEncode(data), jsonEncode(copies), key ?? newKey(), tried ? _now : null, _now],
      );
    } catch (_) {
      _deleteFiles(copies);
      rethrow;
    }
    final item = _get(db.lastInsertRowId)!;
    changes.value++;
    return item;
  }

  /// Copies of [files] in the app's own folder; those in [have] are there already.
  static Future<List<OutboxFile>> _copy(List<OutboxFile> files, {Set<String?> have = const {}}) async {
    final made = <OutboxFile>[], all = <OutboxFile>[];
    try {
      for (final f in files) {
        final from = f.path;
        if (from == null || have.contains(from)) {
          all.add(f);
          continue;
        }
        final name = from.split(RegExp(r'[/\\]')).last;
        final dot = name.lastIndexOf('.');
        final copy = OutboxFile(path: '${_dir.path}/${newKey()}${dot < 0 ? '' : name.substring(dot)}', alt: f.alt, mediaId: f.mediaId, type: f.type);
        made.add(copy);
        all.add(copy);
        await File(from).copy(copy.path!);
      }
      return all;
    } catch (_) {
      _deleteFiles(made);
      rethrow;
    }
  }

  /// Keeps a post as it is being written, as item [id] when there is one
  /// already. It isn't sent until the person says so.
  static Future<OutboxItem> keepUnfinished({
    int? id,
    required String account,
    required String thread,
    required Map<String, dynamic> data,
    required List<OutboxFile> files,
    required String key,
  }) async {
    final old = id == null ? null : _get(id);
    if (old == null) {
      final item = await add(account: account, kind: 'post', thread: thread, data: data, files: files, key: key);
      hold(item.id);
      return item;
    }
    final copies = await _copy(files, have: {for (final f in old.files) f.path});
    _db!.execute('UPDATE outbox SET data = ?, files = ?, key = ?, maybe_sent_at = NULL WHERE id = ?', [jsonEncode(data), jsonEncode(copies), key, old.id]);
    final used = {for (final f in copies) f.path};
    _deleteFiles([for (final f in old.files) if (!used.contains(f.path)) f]);
    changes.value++;
    return _get(old.id)!;
  }

  /// Notes that the composer is sending an unfinished post itself.
  static void markTried(int id) => _db!.execute('UPDATE outbox SET maybe_sent_at = ? WHERE id = ?', [_now, id]);

  /// What was typed in a conversation and not sent.
  static String chatDraft(String account, String thread) =>
      _db?.select('SELECT text FROM chat_drafts WHERE account = ? AND thread = ?', [account, thread]).firstOrNull?['text'] as String? ?? '';

  static void setChatDraft(String account, String thread, String text) => text.trim().isEmpty
      ? _db?.execute('DELETE FROM chat_drafts WHERE account = ? AND thread = ?', [account, thread])
      : _db?.execute('INSERT OR REPLACE INTO chat_drafts VALUES (?, ?, ?)', [account, thread, text]);

  // ---- Reactions, boosts, bookmarks and follows ---------------------------------

  /// Does [call], which sets [action] of the post or account [id] to [value].
  /// Without a connection only the last choice is kept, to be sent later; null
  /// then. [was] is how it stood before: going back to it leaves nothing to send.
  static Future<T?> toggle<T>(Session s, String action, String id, {required Object? value, required Object? was, required Future<T> Function() call}) async {
    final thread = 'act:$action:$id';
    const mine = "FROM outbox WHERE account = ? AND thread = ? AND state = 'waiting'";
    try {
      final r = await call();
      _db?.execute('DELETE $mine', [s.key, thread]);
      return r;
    } catch (e) {
      final db = _db;
      if (db == null || !noAnswer(e)) rethrow;
      final old = db.select('SELECT * $mine', [s.key, thread]).map(OutboxItem._).firstOrNull;
      db.execute('DELETE $mine', [s.key, thread]);
      // Only sure when no attempt can have reached the server.
      final sure = neverLeft(e) && (old == null || old.data.containsKey('was'));
      final before = old == null ? was : old.data['was'];
      if (!sure || value != before) {
        await add(account: s.key, kind: 'action', thread: thread, data: {'action': action, 'id': id, 'value': value, if (sure) 'was': before});
      }
      return null;
    }
  }

  static Future<void> _act(Api api, Map<String, dynamic> d) {
    final id = d['id'] as String, value = d['value'];
    return switch (d['action']) {
      'react' => value is String ? api.react(id, value) : api.unreact(id),
      'boost' => api.boost(id, value == true),
      'bookmark' => api.bookmark(id, value == true),
      _ => api.follow(id, value == true),
    };
  }

  static void _deleteFiles(List<OutboxFile> files) {
    for (final f in files) {
      if (f.path != null) File(f.path!).delete().ignore();
    }
  }

  /// Deletes an item and its files; false when it is being sent right now.
  static bool remove(int id) {
    final item = _get(id);
    if (item == null) return true;
    _db!.execute("DELETE FROM outbox WHERE id = ? AND state <> 'sending'", [id]);
    if (_db!.updatedRows == 0) return false;
    _deleteFiles(item.files);
    changes.value++;
    return true;
  }

  /// Takes an item out of the line while it is changed in the composer.
  static bool hold(int id) {
    _db!.execute("UPDATE outbox SET state = 'ask', error = ? WHERE id = ? AND state <> 'sending'", [jsonEncode({'why': 'editing'}), id]);
    final held = _db!.updatedRows == 1;
    changes.value++;
    return held;
  }

  /// Puts an item back in line by the person's choice, with [data] when they
  /// changed it. A new key, as they know it may have been sent already.
  static void retry(OutboxItem item, {Map<String, dynamic>? data}) {
    final d = {...(data ?? item.data)};
    if (item.why == 'late') d.remove('scheduled_at');
    _db!.execute(
      "UPDATE outbox SET state = 'waiting', next_at = 0, attempts = 0, error = NULL, data = ?, key = ?, maybe_sent_at = ? WHERE id = ? AND state <> 'sending'",
      item.why == 'maybe_sent' || data != null
          ? [jsonEncode(d), newKey(), null, item.id]
          : [jsonEncode(d), item.key, item.maybeSentAt?.millisecondsSinceEpoch, item.id],
    );
    changes.value++;
  }

  /// Forgets everything of an account (on sign-out).
  static void clearAccount(String account) {
    final db = _db;
    if (db == null) return;
    final gone = items(account);
    db.execute('DELETE FROM outbox WHERE account = ?', [account]);
    db.execute('DELETE FROM chat_drafts WHERE account = ?', [account]);
    for (final i in gone) {
      _deleteFiles(i.files);
    }
    // The log still holds the deleted rows until it is written back.
    db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    changes.value++;
  }

  // ---- Sending ----------------------------------------------------------------

  static const _lease = Duration(seconds: 30);
  static const _maxServerErrors = 8;

  static bool _takeLease() {
    _db!.execute('UPDATE lease SET until = ? WHERE id = 1 AND until < ?', [_now + _lease.inMilliseconds, _now]);
    return _db!.updatedRows == 1;
  }

  /// 30 seconds, then 2, 8 and 32 minutes, then every hour.
  static int _wait(int attempts) => attempts >= 5 ? 3600000 : 30000 * pow(4, max(0, attempts - 1)).toInt();

  /// Milliseconds until the next item of [sessions] is due, or null when none
  /// is waiting.
  static int? dueIn(List<Session> sessions) {
    final at = _db?.select(
      "SELECT min(next_at) AS at FROM outbox WHERE state IN ('waiting', 'sending') AND account IN (SELECT value FROM json_each(?))",
      [jsonEncode([for (final s in sessions) s.key])],
    ).first['at'] as int?;
    return at == null ? null : max(0, at - _now);
  }

  /// Sends what is due, for each of [sessions]; with [now], also what waits for
  /// its next attempt. Returns what was refused, and the accounts whose session
  /// is over: their items stay.
  static Future<({List<OutboxItem> failed, Set<String> expired})> flush(List<Session> sessions, {bool now = false}) async {
    final failed = <OutboxItem>[];
    final expired = <String>{};
    final db = _db;
    if (db == null || dueIn(sessions) == null || !_takeLease()) return (failed: failed, expired: expired);
    final beat = Timer.periodic(_lease ~/ 3, (_) => db.execute('UPDATE lease SET until = ? WHERE id = 1', [_now + _lease.inMilliseconds]));
    try {
      // Left over by a sender that was stopped halfway.
      db.execute("UPDATE outbox SET state = 'waiting' WHERE state = 'sending'");
      for (final s in sessions) {
        final held = <String>{};
        for (final id in [for (final r in db.select('SELECT id FROM outbox WHERE account = ? ORDER BY id', [s.key])) r['id'] as int]) {
          final item = _get(id);
          if (item == null || item.state != OutboxState.waiting) continue;
          final due = now || (db.select('SELECT next_at FROM outbox WHERE id = ?', [id]).first['next_at'] as int) <= _now;
          // Later ones of a conversation or thread wait for the earlier.
          if (!due || held.contains(item.thread)) {
            held.add(item.thread);
            db.execute(
              "UPDATE outbox SET next_at = max(next_at, (SELECT max(next_at) FROM outbox WHERE account = ? AND thread = ? AND id <= ? AND state = 'waiting')) WHERE id = ?",
              [s.key, item.thread, id, id],
            );
            continue;
          }
          try {
            await _send(s, item);
          } catch (e) {
            if (e is ApiException && e.unauthorized) {
              _set(id, 'waiting');
              _postpone(s.key, 60000);
              expired.add(s.key);
              break;
            }
            final busy = e is ApiException && (e.status == 429 || e.status >= 500 || e.code == 'idempotency.in_progress');
            if (noAnswer(e) || (busy && item.attempts + 1 < _maxServerErrors)) {
              db.execute("UPDATE outbox SET state = 'waiting', attempts = attempts + 1 WHERE id = ?", [id]);
              // The others would meet the same: wait together.
              _postpone(s.key, _wait(item.attempts + 1));
              break;
            }
            if (item.kind == 'action') {
              db.execute('DELETE FROM outbox WHERE id = ?', [id]);
              // Gone, or already so: nothing to tell.
              if (!(e is ApiException && (e.status == 404 || e.status == 409))) failed.add(item);
              continue;
            }
            _set(id, 'failed', e is ApiException ? {'status': e.status, 'message': e.message, 'body': e.body} : {'status': -1, 'message': '$e'});
            final it = _get(id);
            if (it != null) failed.add(it);
          }
        }
      }
    } finally {
      beat.cancel();
      db.execute('UPDATE lease SET until = 0 WHERE id = 1');
      changes.value++;
    }
    return (failed: failed, expired: expired);
  }

  static void _postpone(String account, int ms) =>
      _db!.execute("UPDATE outbox SET next_at = max(next_at, ?) WHERE account = ? AND state = 'waiting'", [_now + ms, account]);

  static void _set(int id, String state, [Map<String, dynamic>? error]) {
    _db!.execute('UPDATE outbox SET state = ?, error = ? WHERE id = ?', [state, error == null ? null : jsonEncode(error), id]);
    changes.value++;
  }

  static Future<void> _send(Session s, OutboxItem item) async {
    final db = _db!;
    final at = DateTime.tryParse('${item.data['scheduled_at']}');
    if (at != null && at.isBefore(DateTime.now())) return _set(item.id, 'ask', {'why': 'late'});

    _set(item.id, 'sending');
    final api = apiFor(s);
    try {
      if (item.kind == 'action') {
        await _act(api, item.data);
        db.execute('DELETE FROM outbox WHERE id = ?', [item.id]);
        return;
      }
      final since = item.maybeSentAt;
      if (since != null && !await _safeToRepeat(api, since)) return _set(item.id, 'ask', {'why': 'maybe_sent'});

      for (final f in item.files) {
        if (f.mediaId != null && f.path != null) {
          // Unused uploads are deleted by the server after a while.
          try {
            await api.media(f.mediaId!);
          } on ApiException catch (e) {
            if (e.status != 404) rethrow;
            f.mediaId = null;
          }
        }
        if (f.mediaId == null) {
          final m = await api.uploadMedia(f.path!, description: f.alt);
          f
            ..mediaId = m.id
            ..type = m.type;
          db.execute('UPDATE outbox SET files = ? WHERE id = ?', [jsonEncode(item.files), item.id]);
        }
      }

      // Noted first: the app may be closed before the answer comes.
      db.execute('UPDATE outbox SET maybe_sent_at = coalesce(maybe_sent_at, ?) WHERE id = ?', [_now, item.id]);
      final ids = [for (final f in item.files) f.mediaId!];
      try {
        if (item.isPost) {
          await api.sendPost({for (final e in item.data.entries) if (!e.key.startsWith('_')) e.key: e.value}, mediaIds: ids, mediaTypes: [for (final f in item.files) f.type ?? ''], key: item.key);
        } else {
          await api.sendMessage('${item.data['conversation']}', text: item.text, mediaId: ids.firstOrNull, replyToId: item.data['reply_to_id'], key: item.key);
        }
      } catch (e) {
        // Refused, or no way to the server: this attempt made nothing. After a
        // 5xx it may have, as a proxy can give up on a server that goes on.
        if (since == null && (neverLeft(e) || (e is ApiException && e.status >= 400 && e.status < 500))) db.execute('UPDATE outbox SET maybe_sent_at = NULL WHERE id = ?', [item.id]);
        rethrow;
      }
      db.execute('DELETE FROM outbox WHERE id = ?', [item.id]);
      _deleteFiles(item.files);
      changes.value++;
      final draft = item.data['_draft'];
      if (draft is String) await api.deleteDraft(draft).catchError((_) {});
    } finally {
      api.close();
    }
  }

  /// No connection was made, so the request can't have arrived.
  static bool neverLeft(Object e) => RegExp('Failed host lookup|Network is unreachable|Connection refused').hasMatch(e is ApiException ? e.message : '$e');

  /// Whether the server would notice that it already has an item first sent at
  /// [since], by its key.
  static Future<bool> _safeToRepeat(Api api, DateTime since) async {
    final j = await api.get('/api/v1/instance');
    final keys = j is Map && j['configuration'] is Map ? j['configuration']['idempotency_keys'] : null;
    final age = keys is Map ? keys['max_age'] : null;
    return age is int && DateTime.now().difference(since).inSeconds < age - 3600;
  }
}
