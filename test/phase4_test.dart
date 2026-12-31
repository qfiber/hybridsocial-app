import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/filters.dart';
import 'package:hybridsocial/core/live.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/social.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/l10n/strings_social.dart';
import 'package:hybridsocial/l10n/strings_web.dart';
import 'package:hybridsocial/ui/account_settings.dart' show domainFrom;
import 'package:hybridsocial/ui/messages_screen.dart' show LinkedText, previewOf;

Post _post(String html, {String? cw}) => Post.fromJson({
      'id': '1',
      'content_html': html,
      'spoiler_text': cw,
      'account': {'id': 'a', 'handle': 'amal'},
    });

void main() {
  late List<http.Request> sent;
  Api api(Object? Function(http.Request r) answer, {int status = 200}) {
    sent = [];
    return Api('example.social', token: 't', client: MockClient((r) async {
      sent.add(r);
      final a = answer(r);
      return a is http.Response ? a : http.Response.bytes(utf8.encode(jsonEncode(a)), status);
    }));
  }

  Map<String, dynamic> body() => (jsonDecode(sent.last.body) as Map).cast();
  String last() => '${sent.last.method} ${sent.last.url.path}';

  group('live stream', () {
    test('events come out whole, whatever way the bytes are cut', () async {
      const text = ':heartbeat\n\nevent: update\ndata: {"id":"1","content":"مرحبا"}\n\nevent: delete\ndata: 0190-abc\n\n:heartbeat\n\n';
      final bytes = utf8.encode(text);
      for (final size in [1, 3, 7, bytes.length]) {
        final chunks = [for (var i = 0; i < bytes.length; i += size) bytes.sublist(i, i + size > bytes.length ? bytes.length : i + size)];
        final events = await parseEvents(Stream.fromIterable(chunks)).toList();
        expect(events.map((e) => e.name), ['update', 'delete'], reason: 'chunks of $size');
        expect(events.first.map['content'], 'مرحبا');
        expect(events.last.data, '0190-abc');
      }
    });

    testWidgets('dials again after a drop, waiting longer each time, until stopped', (t) async {
      var dials = 0;
      final got = <String>[];
      final live = LiveStream(
        api: () => Api('example.social', token: 't', client: MockClient.streaming((r, _) async {
              dials++;
              expect(r.headers['Authorization'], 'Bearer t');
              return http.StreamedResponse(dials == 1 ? Stream.value(utf8.encode('event: update\ndata: 1\n\n')) : const Stream.empty(), 200);
            })),
        path: '/api/v1/streaming/user',
        onEvent: (e) => got.add(e.name),
      );
      live.start();
      await t.pump();
      await t.pump();
      expect((dials, got.length), (1, 1));
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(dials, 2);
      await t.pump(const Duration(seconds: 1));
      expect(dials, 2, reason: 'the second wait is longer');
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(dials, 3);
      live.stop();
      await t.pump(const Duration(minutes: 2));
      expect(dials, 3);
    });

    testWidgets('a stream that was stopped may end with an error', (t) async {
      final body = StreamController<List<int>>();
      final live = LiveStream(
        api: () => Api('example.social', client: MockClient.streaming((_, _) async => http.StreamedResponse(body.stream, 200))),
        path: '/x',
        onEvent: (_) {},
      )..start();
      await t.pump();
      expect(live.connected, isTrue);
      live.stop();
      body.addError(http.ClientException('Connection closed while receiving data'));
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    });

    testWidgets('a server without the stream is left alone', (t) async {
      var dials = 0;
      final live = LiveStream(
        api: () => Api('old.example', client: MockClient((_) async {
          dials++;
          return http.Response('{}', 404);
        })),
        path: '/x',
        onEvent: (_) {},
      )..start();
      await t.pump(const Duration(minutes: 5));
      expect(dials, 1);
      live.stop();
    });
  });

  group('filters', () {
    ContentFilter f(String p, {bool whole = true, bool hide = false, List<String> at = filterContexts, DateTime? until}) =>
        ContentFilter(phrase: p, wholeWord: whole, hide: hide, contexts: at, expiresAt: until);

    test('whole words, in Arabic as in English', () {
      expect(f('حرب').matches('أخبار الحرب اليوم'), isFalse);
      expect(f('حرب').matches('قال: حرب، ثم سكت'), isTrue);
      expect(f('الحرب').matches('أخبار الحرب اليوم'), isTrue);
      expect(f('حرب', whole: false).matches('أخبار الحرب اليوم'), isTrue);
      expect(f('cat').matches('concatenate'), isFalse);
      expect(f('CAT').matches('a cat.'), isTrue);
      expect(f('#غزة').matches('صور #غزة'), isTrue);
      expect(f('#غز').matches('صور #غزة'), isFalse);
      expect(f('c++').matches('I like c++ a lot'), isTrue);
    });

    test('hide beats warn; place, expiry and the warning text count', () {
      final p = _post('<p>one <b>two</b></p><p>three</p>', cw: 'spoiler');
      expect(filterFor(p, [f('one'), f('two', hide: true)], 'home')!.hide, isTrue);
      expect(filterFor(p, [f('one', at: ['thread'])], 'home'), isNull);
      expect(filterFor(p, [f('one', until: DateTime(2020))], 'home'), isNull);
      expect(filterFor(p, [f('spoiler')], 'home')!.phrase, 'spoiler');
      expect(filterFor(p, [f('two three')], 'home'), isNotNull, reason: 'paragraphs stay apart by a space');
      expect(filterFor(p, [f('b')], 'home'), isNull, reason: 'markup is not text');
    });
  });

  test('errors keep the server\'s name for them', () async {
    final a = api((_) => {'error': 'dm.not_supported_by_peer', 'recipient': {'handle': 'x'}}, status: 422);
    try {
      await a.startConversation(['x']);
      fail('should throw');
    } on ApiException catch (e) {
      expect((e.status, e.code), (422, 'dm.not_supported_by_peer'));
      expect((e.body['recipient'] as Map)['handle'], 'x');
    }
  });

  test('settings requests', () async {
    final a = api((r) => r.url.path.endsWith('/filters') && r.method == 'GET'
        ? [{'id': 'f', 'phrase': 'x', 'action': 'hide', 'whole_word': true, 'context': ['home'], 'expires_at': null}]
        : r.url.path.endsWith('/mutes')
            ? [{'id': 'u', 'handle': 'h', 'muted_until': '2030-01-01T00:00:00Z'}]
            : {});
    expect((await a.filters()).single.hide, isTrue);
    expect((await a.mutedAccounts()).single.$2, isNotNull);
    await a.saveFilter(ContentFilter(phrase: 'كلمة', contexts: const ['home']));
    expect(last(), 'POST /api/v1/accounts/filters');
    expect(body(), {'phrase': 'كلمة', 'action': 'warn', 'whole_word': true, 'context': ['home'], 'expires_at': null});
    await a.saveFilter(ContentFilter(id: 'f', phrase: 'x'));
    expect(last(), 'PUT /api/v1/accounts/filters/f');
    await a.unblockDomain('bad.example');
    expect(last(), 'DELETE /api/v1/accounts/domain_blocks');
    expect(body(), {'domain': 'bad.example'});
    await a.setNotificationPref('follow', {'in_app': true, 'push': false, 'email': true});
    expect(body(), {'type': 'follow', 'in_app': true, 'push': false, 'email': true});
    await a.answerFollowRequest('r', false);
    expect(last(), 'POST /api/v1/follow_requests/r/reject');
  });

  test('lists and messages requests', () async {
    final a = api((r) => r.url.path.endsWith('/reactions')
        ? {'action': 'added', 'reactions': [{'emoji': 'love', 'count': 1, 'accounts': [{'id': 'me'}]}]}
        : {'id': 'm1', 'content': 'hi', 'created_at': '2026-01-01T00:00:00Z', 'sender': {'id': 'me', 'handle': 'me'}});
    await a.removeFromList('l', 'u');
    expect(last(), 'DELETE /api/v1/lists/l/accounts');
    expect(body(), {'account_ids': ['u']});
    final m = await a.sendMessage('c', text: 'hi', mediaId: 'f', replyToId: 'r');
    expect((m.id, m.sender!.id), ('m1', 'me'));
    expect(body(), {'content': 'hi', 'media_ids': ['f'], 'reply_to_id': 'r'});
    final r = await a.reactToMessage('c', 'm1', 'love');
    expect(r.single.emoji, 'love');
    expect(r.single.by, {'me'});
    await a.answerRequest('c', false);
    expect(last(), 'DELETE /api/v1/conversations/c/decline');
  });

  test('groups and pages requests', () async {
    final a = api((r) => r.url.path.endsWith('/join') ? http.Response('{"error":"group.already_applied"}', 409) : []);
    expect(await a.joinGroup('g'), isFalse);
    await a.groups(query: 'لينكس');
    expect(sent.last.url.queryParameters['q'], 'لينكس');
    await a.groups(mine: true);
    expect(sent.last.url.queryParameters['filter'], 'member');
    await a.setScreening('g', (questions: ['why?', ' '], minAgeDays: 3, needPicture: true));
    expect(body(), {'questions': [{'text': 'why?'}], 'min_account_age_days': 3, 'require_profile_image': true});
  });

  test('a conversation as the server sends it', () {
    Conversation c(Map<String, dynamic> more) => Conversation.fromJson({
          'id': 'c', 'type': 'direct', 'accepted': false, 'created_by_id': 'u', 'encryption_status': 'federated', 'unread_count': 2,
          'participants': [
            {'id': 'row1', 'identity_id': 'me', 'handle': 'me', 'notifications_enabled': false, 'left_at': null},
            {'id': 'row2', 'identity_id': 'u', 'handle': 'x_1', 'acct': 'x@remote.example', 'display_name': 'X'},
          ],
          ...more,
        });
    final x = c({'last_message': {'content': '', 'media_type': 'audio', 'sender_id': 'me', 'created_at': '2026-01-01T00:00:00Z'}});
    expect((x.title('me'), x.isRequestFor('me'), x.isRequestFor('u'), x.federated), ('X', true, false, true));
    expect((x.others('me').single.id, x.others('me').single.acct), ('u', '@x@remote.example'));
    expect(x.muted, {'me'});
    expect(previewOf(S('en'), x, 'me'), 'You: 🎤 Voice message');
    expect(previewOf(S('ar'), c({'last_message': null}), 'me'), '');
  });

  test('a group\'s membership', () {
    Group g(bool member, String? role) => Group.fromJson({'id': 'g', 'name': 'n', 'is_member': member, 'role': role});
    expect((g(true, 'admin').canManage, g(true, 'moderator').canManage, g(true, 'moderator').canModerate), (true, false, true));
    final waiting = g(false, 'member:pending');
    expect((waiting.pending, waiting.role, waiting.canModerate), (true, null, false));
  });

  test('links in a message', () {
    expect(LinkedText.split('انظر https://a.example/b?c=1، ثم (http://b.example).').map((x) => (x.$1, x.$2?.host)),
        [('انظر ', null), ('https://a.example/b?c=1', 'a.example'), ('، ثم (', null), ('http://b.example', 'b.example'), (').', null)]);
    expect(LinkedText.split('plain').single.$2, isNull);
  });

  test('a server from what someone pasted', () {
    expect(domainFrom('https://Bad.Example/@x'), 'bad.example');
    expect(domainFrom('@user@bad.example'), 'bad.example');
    expect(domainFrom(' bad.example '), 'bad.example');
    expect(domainFrom('not a server'), isNull);
    expect(domainFrom('localhost'), isNull);
  });

  test('both languages have the same texts and placeholders', () {
    final holes = RegExp(r'\{\w+\}');
    for (final m in [webStrings, socialStrings]) {
      expect(m['ar']!.keys.toSet(), m['en']!.keys.toSet());
      for (final k in m['en']!.keys) {
        expect(holes.allMatches(m['ar']![k]!).map((x) => x.group(0)).toSet(), holes.allMatches(m['en']![k]!).map((x) => x.group(0)).toSet(), reason: k);
      }
    }
  });
}
