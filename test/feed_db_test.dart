import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/feed_db.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('feeddb');
    FeedDb.openAt('${dir.path}/f.sqlite');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('save, load, offset, clear', () {
    FeedDb.save('me@x|home', [('3', {'id': '3'}), ('2', {'id': '2'})], '1', 120);
    var f = FeedDb.load('me@x|home')!;
    expect(f.items.map((e) => e['id']), ['3', '2']);
    expect(f.nextMaxId, '1');
    expect(f.offset, 120);
    FeedDb.saveOffset('me@x|home', 900);
    expect(FeedDb.load('me@x|home')!.offset, 900);
    FeedDb.save('other@x|home', [('9', {'id': '9'})], null, 0);
    FeedDb.clearAccount('me@x');
    expect(FeedDb.load('me@x|home'), isNull);
    expect(FeedDb.load('other@x|home'), isNotNull);
  });

  test('keeps at most maxItems and pages on from the last kept row', () {
    final rows = [for (var i = 400; i > 0; i--) ('$i', <String, dynamic>{'id': '$i'})];
    FeedDb.save('a|home', rows, '0', 0);
    final f = FeedDb.load('a|home')!;
    expect(f.items.length, FeedDb.maxItems);
    expect(f.nextMaxId, '${400 - FeedDb.maxItems + 1}');
  });
}
