import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/outbox.dart';

final me = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
final other = Session(domain: 'other.social', token: 't2', accountId: 'o', handle: 'o');

void main() {
  late Directory dir;
  late List<http.Request> posts;
  late Future<http.Response> Function(http.Request r) answer;
  var keys = true;

  http.Response created(http.Request r) => http.Response('{"id":"1"}', 201);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('outbox');
    Outbox.openAt(dir);
    posts = [];
    keys = true;
    answer = (r) async => created(r);
    Outbox.apiFor = (s) => Api(s.domain, token: s.token, client: MockClient((r) async {
          if (r.url.path == '/api/v1/instance') {
            return http.Response(jsonEncode({'configuration': keys ? {'idempotency_keys': {'max_age': 604800}} : {}}), 200);
          }
          if (r.url.path.startsWith('/api/v1/media')) {
            return r.method == 'GET' ? http.Response('{"error":"gone"}', 404) : http.Response('{"id":"m2","type":"image"}', 200);
          }
          posts.add(r);
          return answer(r);
        }));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<OutboxItem> message(String text, {Session? as, String chat = 'c', bool tried = false}) => Outbox.add(
      account: (as ?? me).key, kind: 'message', thread: 'chat:$chat', data: {'conversation': chat, 'content': text}, tried: tried);

  List<String> sent() => [for (final r in posts) (jsonDecode(r.body) as Map)['content'] as String];

  test('waits without a connection, then is sent in order, each account as itself', () async {
    await message('one');
    await message('two');
    await message('theirs', as: other);
    answer = (_) async => throw const SocketException('Failed host lookup');
    await Outbox.flush([me, other]);
    expect(posts, hasLength(2)); // one try per account, not one per item
    expect(Outbox.items(me.key).map((i) => i.state), everyElement(OutboxState.waiting));
    expect(Outbox.dueIn([me]), greaterThan(20000));

    // A restart keeps them, and they aren't tried before their time.
    Outbox.openAt(dir);
    posts.clear();
    answer = (r) async => created(r);
    await Outbox.flush([me, other]);
    expect(posts, isEmpty);

    await Outbox.flush([me, other], now: true);
    expect(sent(), ['one', 'two', 'theirs']);
    expect(posts.last.url.host, 'other.social');
    expect(posts.last.headers['authorization'] ?? posts.last.headers['Authorization'], 'Bearer t2');
    expect(Outbox.dueIn([me, other]), isNull);
  });

  test('an attempt whose answer was lost is repeated with the same key, if the server knows keys', () async {
    final i = await message('hi');
    answer = (_) async => throw http.ClientException('Connection closed before full header was received');
    await Outbox.flush([me]);
    answer = (r) async => created(r);
    await Outbox.flush([me], now: true);
    expect(posts.map((r) => r.headers['idempotency-key'] ?? r.headers['Idempotency-Key']), [i.key, i.key]);

    keys = false;
    posts.clear();
    await message('again', tried: true);
    await Outbox.flush([me], now: true);
    expect(posts, isEmpty);
    final asked = Outbox.items(me.key).single;
    expect((asked.state, asked.why), (OutboxState.ask, 'maybe_sent'));
    Outbox.retry(asked);
    await Outbox.flush([me]);
    expect(posts, hasLength(1));
  });

  test('a refusal is kept with its reason and does not stop the next one', () async {
    await message('bad');
    await message('good');
    answer = (r) async => r.body.contains('bad') ? http.Response('{"error":"dm.not_allowed"}', 403) : created(r);
    final r = await Outbox.flush([me]);
    expect(r.failed.single.refusal.code, 'dm.not_allowed');
    expect(Outbox.items(me.key).single.state, OutboxState.failed);
    expect(sent(), ['bad', 'good']);
  });

  test('an expired session keeps what waits', () async {
    await message('hi');
    answer = (_) async => http.Response('{}', 401);
    expect((await Outbox.flush([me])).expired, {me.key});
    expect(Outbox.items(me.key).single.state, OutboxState.waiting);
  });

  test('an earlier one holds back its own conversation only', () async {
    await message('one');
    answer = (_) async => http.Response('', 503);
    await Outbox.flush([me]);
    posts.clear();
    answer = (r) async => created(r);
    await message('two');
    await message('elsewhere', chat: 'd');
    await Outbox.flush([me]);
    expect(sent(), ['elsewhere']);
    expect(Outbox.dueIn([me]), greaterThan(20000)); // not again and again until then
  });

  test('one sender at a time', () async {
    await message('hi');
    await Future.wait([Outbox.flush([me]), Outbox.flush([me])]);
    expect(posts, hasLength(1));
  });

  test('a post keeps its own copy of a file, uploads it again when the server dropped it, then deletes it', () async {
    final photo = File('${dir.path}/photo.jpg')..writeAsStringSync('x');
    await Outbox.add(
      account: me.key,
      kind: 'post',
      thread: 'posts',
      data: {...Api.postBody(content: 'look'), '_reply': {'id': 'private'}},
      files: [OutboxFile(path: photo.path, alt: 'a cat', mediaId: 'm1', type: 'image')],
    );
    photo.deleteSync();
    final copy = File(Outbox.items(me.key).single.files.single.path!);
    expect(copy.existsSync(), isTrue);
    await Outbox.flush([me]);
    final body = jsonDecode(posts.single.body) as Map;
    expect(body['media_ids'], ['m2']);
    expect(body.containsKey('_reply'), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(copy.existsSync(), isFalse);
  });

  test('asks before publishing a post whose time has passed', () async {
    await Outbox.add(
        account: me.key, kind: 'post', thread: 'posts', data: Api.postBody(content: 'late', scheduledAt: DateTime.now().subtract(const Duration(hours: 1))));
    await Outbox.flush([me]);
    expect(posts, isEmpty);
    Outbox.retry(Outbox.items(me.key).single);
    await Outbox.flush([me]);
    expect((jsonDecode(posts.single.body) as Map).containsKey('scheduled_at'), isFalse);
  });

  Future<void> boost(bool on, Object error) => Outbox.toggle(me, 'boost', 'p1', value: on, was: !on, call: () async => throw error);
  const offline = SocketException('Failed host lookup');

  test('of reactions and follows only the last choice is sent, and none when it is back as it was', () async {
    await boost(true, offline);
    await boost(false, offline);
    expect(Outbox.dueIn([me]), isNull);

    for (final (value, was) in [('love', null), ('haha', 'love')]) {
      await Outbox.toggle(me, 'react', 'p1', value: value, was: was, call: () async => throw offline);
    }
    expect(Outbox.items(me.key), isEmpty); // not in the list of posts and messages
    answer = (_) async => http.Response('{"error":"status.not_found"}', 404);
    expect((await Outbox.flush([me])).failed, isEmpty); // the post is gone: no word of it
    expect(jsonDecode(posts.single.body), {'type': 'haha'});
    expect(Outbox.dueIn([me]), isNull);
  });

  test('an action that may have arrived is not cancelled by its opposite', () async {
    await boost(true, http.ClientException('Connection closed'));
    await boost(false, offline);
    await Outbox.flush([me]);
    expect((posts.single.method, posts.single.url.path), ('DELETE', '/api/v1/statuses/p1/boost'));
  });

  test('a refused action is not kept on the device', () async {
    await expectLater(Outbox.toggle(me, 'boost', 'p1', value: true, was: false, call: () async => throw ApiException(403, 'no')), throwsA(isA<ApiException>()));
    expect(Outbox.dueIn([me]), isNull);
  });

  test('an unfinished post is updated in place, keeps its files, and is not sent', () async {
    final a = File('${dir.path}/a.jpg')..writeAsStringSync('a');
    final b = File('${dir.path}/b.jpg')..writeAsStringSync('b');
    Future<OutboxItem> save(int? id, String text, List<String> paths) => Outbox.keepUnfinished(
        id: id, account: me.key, thread: 'posts', data: Api.postBody(content: text), files: [for (final p in paths) OutboxFile(path: p)], key: 'k');
    final one = await save(null, 'one', [a.path]);
    final kept = one.files.single.path!;
    final two = await save(one.id, 'two', [kept, b.path]);
    expect((two.id, two.text, two.files.first.path), (one.id, 'two', kept));
    expect(File(kept).readAsStringSync(), 'a');
    await save(one.id, 'three', [two.files.last.path!]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(File(kept).existsSync(), isFalse);
    await Outbox.flush([me], now: true);
    expect(posts, isEmpty);
    expect(Outbox.items(me.key).single.why, 'editing');
  });

  test('nothing on the device can be read without the key', () async {
    final key = 'ab' * 32;
    Outbox.openAt(dir, key: key);
    await message('a private message');
    Outbox.keep(me.key, 'conversations', [{'last': 'a private message'}]);
    for (final f in dir.listSync().whereType<File>()) {
      final raw = latin1.decode(f.readAsBytesSync());
      expect(raw.contains('private message'), isFalse, reason: f.path);
      expect(raw.startsWith('SQLite format 3'), isFalse, reason: f.path);
    }
    Outbox.openAt(dir, key: key);
    expect(Outbox.kept(me.key, 'conversations'), [{'last': 'a private message'}]);

    // Another key means the first was lost: a new, empty database.
    Outbox.openAt(dir, key: 'cd' * 32);
    expect(Outbox.items(me.key), isEmpty);
    expect(Outbox.kept(me.key, 'conversations'), isNull);
    await message('works');
    expect(Outbox.items(me.key), hasLength(1));
  });

  test('signing out deletes only that account', () async {
    await message('mine');
    await message('theirs', as: other);
    Outbox.setChatDraft(me.key, 'chat:c', 'typed');
    expect(Outbox.chatDraft(me.key, 'chat:c'), 'typed');
    Outbox.keep(me.key, 'chat:c', {});
    Outbox.forgetKept(me.key);
    expect(Outbox.kept(me.key, 'chat:c'), isNull);
    Outbox.clearAccount(me.key);
    expect(Outbox.chatDraft(me.key, 'chat:c'), '');
    expect(Outbox.items(me.key), isEmpty);
    expect(Outbox.items(other.key), hasLength(1));
  });
}
