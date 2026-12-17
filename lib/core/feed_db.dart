import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// What was stored for one feed: its rows, the cursor for the page after
/// them, and where the reader was: [offset] pixels below the top of the row
/// [topId], or of the list when that is null.
class StoredFeed {
  final List<Map<String, dynamic>> items;
  final String? nextMaxId;
  final String? topId;
  final double offset;
  final DateTime savedAt;
  StoredFeed(this.items, this.nextMaxId, this.topId, this.offset, this.savedAt);
}

/// A local SQLite copy of the feeds, so opening the app shows the last
/// timeline at once (and where it was left) instead of loading from zero.
///
/// One row per post per feed; a feed is keyed by account + name, e.g.
/// "user@bassam.social|home". Rows are the server's own JSON. Feeds not
/// opened for [maxAge] are deleted, and each keeps at most [maxItems].
class FeedDb {
  static const maxItems = 300;
  static const maxAge = Duration(days: 7);

  static Database? _db;

  /// Opens (or creates) the database. Without it the app still works, it
  /// just loads every feed from the network.
  static Future<void> open() async {
    if (_db != null) return;
    try {
      final dir = await getApplicationSupportDirectory();
      openAt('${dir.path}/feeds.sqlite');
    } catch (e) {
      debugPrint('feed db: $e');
    }
  }

  /// Opens the database file at [path] (tests use a temporary one).
  @visibleForTesting
  static void openAt(String path) {
    _db?.close();
    _db = null;
    try {
      final db = sqlite3.open(path);
      db.execute('''
        PRAGMA journal_mode = WAL;
        PRAGMA secure_delete = ON;
        CREATE TABLE IF NOT EXISTS feed_posts (
          feed TEXT NOT NULL,
          pos  INTEGER NOT NULL,
          id   TEXT NOT NULL,
          json TEXT NOT NULL,
          PRIMARY KEY (feed, pos)
        );
        CREATE TABLE IF NOT EXISTS feeds (
          feed     TEXT PRIMARY KEY,
          next_id  TEXT,
          offset   REAL NOT NULL DEFAULT 0,
          saved_at INTEGER NOT NULL
        );
      ''');
      if (!db.select('PRAGMA table_info(feeds)').any((c) => c['name'] == 'top_id')) {
        // Before this, offsets counted from the top of the whole list.
        db.execute('ALTER TABLE feeds ADD COLUMN top_id TEXT; UPDATE feeds SET offset = 0;');
      }
      final cutoff = DateTime.now().subtract(maxAge).millisecondsSinceEpoch;
      db.execute('DELETE FROM feed_posts WHERE feed IN (SELECT feed FROM feeds WHERE saved_at < ?)', [cutoff]);
      db.execute('DELETE FROM feeds WHERE saved_at < ?', [cutoff]);
      _db = db;
    } catch (e) {
      debugPrint('feed db: $e');
    }
  }

  static StoredFeed? load(String feed) {
    final db = _db;
    if (db == null) return null;
    try {
      final meta = db.select('SELECT next_id, top_id, offset, saved_at FROM feeds WHERE feed = ?', [feed]);
      if (meta.isEmpty) return null;
      final rows = db.select('SELECT json FROM feed_posts WHERE feed = ? ORDER BY pos', [feed]);
      final items = <Map<String, dynamic>>[];
      for (final r in rows) {
        final j = jsonDecode(r['json'] as String);
        if (j is Map) items.add(j.cast<String, dynamic>());
      }
      final m = meta.first;
      return StoredFeed(
        items,
        m['next_id'] as String?,
        m['top_id'] as String?,
        (m['offset'] as num).toDouble(),
        DateTime.fromMillisecondsSinceEpoch(m['saved_at'] as int),
      );
    } catch (e) {
      debugPrint('feed db load: $e');
      return null;
    }
  }

  /// Replaces what is stored for [feed] with [items] (newest first).
  static void save(String feed, List<(String id, Map<String, dynamic> json)> items, String? nextMaxId, {String? topId, double offset = 0}) =>
      _write(feed, (db) {
        db.execute('DELETE FROM feed_posts WHERE feed = ?', [feed]);
        final next = _insert(db, feed, 0, items, nextMaxId);
        db.execute(
          'INSERT OR REPLACE INTO feeds (feed, next_id, top_id, offset, saved_at) VALUES (?, ?, ?, ?, ?)',
          [feed, next, topId, offset, DateTime.now().millisecondsSinceEpoch],
        );
      });

  /// Adds the next page after the rows that are stored.
  static void append(String feed, List<(String id, Map<String, dynamic> json)> items, String? nextMaxId) => _write(feed, (db) {
        final m = db.select(
          'SELECT count(*) AS n, (SELECT max(pos) FROM feed_posts WHERE feed = ?1) AS last FROM feed_posts WHERE feed = ?1 AND EXISTS (SELECT 1 FROM feeds WHERE feed = ?1)',
          [feed],
        ).first;
        final count = m['n'] as int;
        if (count == 0 || count >= maxItems) return;
        final next = _insert(db, feed, (m['last'] as int) + 1, items, nextMaxId, room: maxItems - count);
        db.execute('UPDATE feeds SET next_id = ? WHERE feed = ?', [next, feed]);
      });

  /// Stores what there is room for, and returns the cursor for what follows:
  /// when rows were dropped, the next page starts after the last kept one.
  static String? _insert(Database db, String feed, int at, List<(String, Map<String, dynamic>)> items, String? next, {int room = maxItems}) {
    final ins = db.prepare('INSERT INTO feed_posts (feed, pos, id, json) VALUES (?, ?, ?, ?)');
    for (final (i, e) in items.take(room).indexed) {
      ins.execute([feed, at + i, e.$1, jsonEncode(e.$2)]);
    }
    ins.close();
    return items.length > room ? items[room - 1].$1 : next;
  }

  static void _write(String feed, void Function(Database db) run) {
    final db = _db;
    if (db == null) return;
    try {
      db.execute('BEGIN');
      run(db);
      db.execute('COMMIT');
    } catch (e) {
      debugPrint('feed db save: $e');
      try {
        db.execute('ROLLBACK');
      } catch (_) {}
    }
  }

  /// Remembers only the reader's place (cheap; called as the user scrolls).
  static void savePlace(String feed, String? topId, double offset) {
    final db = _db;
    if (db == null) return;
    try {
      db.execute('UPDATE feeds SET top_id = ?, offset = ?, saved_at = ? WHERE feed = ?', [topId, offset, DateTime.now().millisecondsSinceEpoch, feed]);
    } catch (e) {
      debugPrint('feed db offset: $e');
    }
  }

  /// Forgets every feed of an account (on sign-out).
  static void clearAccount(String accountKey) {
    final db = _db;
    if (db == null) return;
    try {
      final like = '${accountKey.replaceAll('%', r'\%').replaceAll('_', r'\_')}|%';
      db.execute(r"DELETE FROM feed_posts WHERE feed LIKE ? ESCAPE '\'", [like]);
      db.execute(r"DELETE FROM feeds WHERE feed LIKE ? ESCAPE '\'", [like]);
      // The log still holds the deleted posts until it is written back.
      db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (e) {
      debugPrint('feed db clear: $e');
    }
  }
}
