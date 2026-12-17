import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/feed_db.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('feeddb');
    FeedDb.openAt('${dir.path}/f.sqlite');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('save, load, offset, clear', () {
    FeedDb.save('me@x|home', [('3', {'id': '3'}), ('2', {'id': '2'})], '1', topId: '2', offset: 120);
    var f = FeedDb.load('me@x|home')!;
    expect(f.items.map((e) => e['id']), ['3', '2']);
    expect(f.nextMaxId, '1');
    expect((f.topId, f.offset), ('2', 120));
    FeedDb.savePlace('me@x|home', '3', 900);
    f = FeedDb.load('me@x|home')!;
    expect((f.topId, f.offset), ('3', 900));
    FeedDb.save('other@x|home', [('9', {'id': '9'})], null);
    FeedDb.clearAccount('me@x');
    expect(FeedDb.load('me@x|home'), isNull);
    expect(FeedDb.load('other@x|home'), isNotNull);
  });

  test('keeps at most maxItems and pages on from the last kept row', () {
    final rows = [for (var i = 400; i > 0; i--) ('$i', <String, dynamic>{'id': '$i'})];
    FeedDb.save('a|home', rows, '0');
    final f = FeedDb.load('a|home')!;
    expect(f.items.length, FeedDb.maxItems);
    expect(f.nextMaxId, '${400 - FeedDb.maxItems + 1}');
  });

  test('a page is added after the stored rows, up to maxItems', () {
    List<(String, Map<String, dynamic>)> rows(int from, int n) => [for (var i = from; i > from - n; i--) ('$i', {'id': '$i'})];
    FeedDb.append('a|home', rows(9, 2), '8');
    expect(FeedDb.load('a|home'), isNull, reason: 'nothing to add to');
    FeedDb.save('a|home', rows(400, 290), '111', topId: '400', offset: 5);
    FeedDb.append('a|home', rows(110, 5), '106');
    var f = FeedDb.load('a|home')!;
    expect((f.items.length, f.items.last['id'], f.nextMaxId, f.topId, f.offset), (295, '106', '106', '400', 5));
    FeedDb.append('a|home', rows(105, 20), '86');
    FeedDb.append('a|home', rows(85, 20), '66');
    f = FeedDb.load('a|home')!;
    expect((f.items.length, f.items.last['id'], f.nextMaxId), (300, '101', '101'));
  });

  test('a database from before the top row was stored still opens, at the top', () {
    final old = sqlite3.open('${dir.path}/old.sqlite')
      ..execute("CREATE TABLE feeds (feed TEXT PRIMARY KEY, next_id TEXT, offset REAL NOT NULL DEFAULT 0, saved_at INTEGER NOT NULL);"
          "CREATE TABLE feed_posts (feed TEXT NOT NULL, pos INTEGER NOT NULL, id TEXT NOT NULL, json TEXT NOT NULL, PRIMARY KEY (feed, pos));"
          "INSERT INTO feed_posts VALUES ('a|home', 0, '1', '{\"id\":\"1\"}');")
      ..execute('INSERT INTO feeds VALUES (?, NULL, 5000, ?)', ['a|home', DateTime.now().millisecondsSinceEpoch]);
    old.close();
    FeedDb.openAt('${dir.path}/old.sqlite');
    final f = FeedDb.load('a|home')!;
    expect((f.items.length, f.topId, f.offset), (1, null, 0));
  });
}
