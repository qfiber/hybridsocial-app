import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// What was stored for one feed: its rows, the cursor for the page after
/// them, and where the reader had scrolled to.
class StoredFeed {
  final List<Map<String, dynamic>> items;
  final String? nextMaxId;
  final double offset;
  final DateTime savedAt;
  StoredFeed(this.items, this.nextMaxId, this.offset, this.savedAt);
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
      final meta = db.select('SELECT next_id, offset, saved_at FROM feeds WHERE feed = ?', [feed]);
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
        (m['offset'] as num).toDouble(),
        DateTime.fromMillisecondsSinceEpoch(m['saved_at'] as int),
      );
    } catch (e) {
      debugPrint('feed db load: $e');
      return null;
    }
  }

  /// Replaces what is stored for [feed] with [items] (newest first).
  static void save(String feed, List<(String id, Map<String, dynamic> json)> items, String? nextMaxId, double offset) {
    final db = _db;
    if (db == null) return;
    try {
      final keep = items.take(maxItems).toList();
      // When rows were dropped, the next page starts after the last kept one.
      final next = keep.length < items.length ? keep.last.$1 : nextMaxId;
      db.execute('BEGIN');
      db.execute('DELETE FROM feed_posts WHERE feed = ?', [feed]);
      final ins = db.prepare('INSERT INTO feed_posts (feed, pos, id, json) VALUES (?, ?, ?, ?)');
      for (var i = 0; i < keep.length; i++) {
        ins.execute([feed, i, keep[i].$1, jsonEncode(keep[i].$2)]);
      }
      ins.close();
      _upsertMeta(db, feed, next, offset);
      db.execute('COMMIT');
    } catch (e) {
      debugPrint('feed db save: $e');
      try {
        db.execute('ROLLBACK');
      } catch (_) {}
    }
  }

  /// Remembers only the scroll position (cheap; called as the user scrolls).
  static void saveOffset(String feed, double offset) {
    final db = _db;
    if (db == null) return;
    try {
      db.execute('UPDATE feeds SET offset = ?, saved_at = ? WHERE feed = ?', [offset, DateTime.now().millisecondsSinceEpoch, feed]);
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

  static void _upsertMeta(Database db, String feed, String? next, double offset) {
    db.execute(
      'INSERT INTO feeds (feed, next_id, offset, saved_at) VALUES (?, ?, ?, ?) '
      'ON CONFLICT(feed) DO UPDATE SET next_id = excluded.next_id, offset = excluded.offset, saved_at = excluded.saved_at',
      [feed, next, offset, DateTime.now().millisecondsSinceEpoch],
    );
  }
}
