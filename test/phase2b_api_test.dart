import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/models.dart';

void main() {
  late List<http.Request> sent;
  Api api(Object? Function(http.Request r) answer) {
    sent = [];
    return Api('example.social', token: 't', client: MockClient((r) async {
      sent.add(r);
      final a = answer(r);
      return a == null ? http.Response('{}', 404) : http.Response.bytes(utf8.encode(jsonEncode(a)), 200);
    }));
  }

  Map<String, dynamic> body() => jsonDecode(sent.last.body) as Map<String, dynamic>;

  test('an Arabic tag is encoded once', () async {
    final a = api((r) => r.url.path.endsWith('status') ? {'following': true, 'muted': false} : []);
    await a.hashtag('وسم');
    expect(sent.last.url.pathSegments.last, 'وسم');
    final st = await a.tagStatus('وسم');
    expect(sent.last.url.pathSegments, ['api', 'v1', 'accounts', 'tags', 'وسم', 'status']);
    expect((st.following, st.muted), (true, false));
  });

  test('following and muting a tag use the web routes', () async {
    final a = api((r) => {});
    await a.followTag('news', true);
    expect((sent.last.method, sent.last.url.path, body()['name']), ('POST', '/api/v1/accounts/followed_tags', 'news'));
    await a.followTag('news', false);
    expect((sent.last.method, sent.last.url.path), ('DELETE', '/api/v1/accounts/followed_tags/news'));
    await a.muteTag('news', true);
    expect((sent.last.method, sent.last.url.path), ('POST', '/api/v1/accounts/muted_tags/news'));
  });

  test('capabilities: preferences, tier, translation, premium reactions', () async {
    final raw = await api((r) => switch (r.url.path) {
          '/api/v1/auth/me' => {
              'email': 'private@example.social',
              'preferences': {'reply_layout': 'flat'},
              'limits': {'custom_emoji': true},
            },
          '/api/v1/instance/info' => {'translation_enabled': true},
          _ => {
              'premium': [
                {'shortcode': 'fire', 'character': '🔥', 'image_url': null},
              ],
            },
        }).capabilities();
    expect(jsonEncode(raw), isNot(contains('private@'))); // it is cached on the device
    final c = Capabilities.fromJson(raw);
    expect((c.flatReplies, c.premiumAllowed, c.translation), (true, true, true));
    expect(c.premium.single.character, '🔥');
  });

  test('an older server without these endpoints gets the safe defaults', () async {
    final c = Capabilities.fromJson(await api((r) => null).capabilities());
    expect((c.flatReplies, c.premiumAllowed, c.translation, c.premium.length), (false, false, false, 0));
  });

  test('a draft keeps its group, so it is never posted to the profile', () async {
    final d = (await api((r) => {
          'drafts': [
            {'id': 'd1', 'content': 'hi', 'group_id': 'g1', 'group': {'id': 'g1', 'name': 'Linux'}, 'updated_at': '2026-12-01T00:00:00Z'},
          ],
        }).drafts())
        .single;
    expect((d.target?.groupId, d.target?.name), ('g1', 'Linux'));
    await api((r) => {}).createPost(content: d.content, target: d.target);
    expect(body()['group_id'], 'g1');
    expect(body().containsKey('page_id'), isFalse);
  });

  test('media posts say their type, as the web composer does', () async {
    final a = api((r) => {});
    await a.createPost(content: '', mediaIds: ['1'], mediaTypes: ['image']);
    expect(body()['post_type'], 'media');
    await a.createPost(content: 'clip', mediaIds: ['1'], mediaTypes: ['video']);
    expect(body()['post_type'], 'video_stream');
    await a.createPost(content: 'photo', mediaIds: ['1'], mediaTypes: ['image']);
    expect(body().containsKey('post_type'), isFalse);
  });

  test('scheduled posts: list and change the time', () async {
    final a = api((r) => r.method == 'GET'
        ? [
            {'id': 's1', 'content': 'later', 'visibility': 'public', 'scheduled_at': '2030-01-01T00:00:00Z'},
          ]
        : {});
    expect((await a.scheduledPosts()).single.scheduledAt?.toUtc(), DateTime.utc(2030));
    await a.updateScheduled('s1', content: 'later', at: DateTime.utc(2031));
    expect((sent.last.method, body()['scheduled_at']), ('PUT', '2031-01-01T00:00:00.000Z'));
  });

  test('deleted posts in a thread (tombstones) are left out', () async {
    final c = await api((r) => {
          'ancestors': [],
          'descendants': [
            {'id': 'x', 'tombstone': {'reason': 'deleted'}},
            {'id': 'y', 'content': 'hi', 'account': {'id': 'a', 'handle': 'a'}, 'parent_id': 'x'},
          ],
        }).context('p');
    expect(c.descendants.single.id, 'y');
  });

  test('no edit deadline means always editable', () {
    final j = {'id': '1', 'content': 'x', 'account': {'id': 'a', 'handle': 'a'}};
    expect(Post.fromJson(j).canEdit, isTrue);
    expect(Post.fromJson({...j, 'edit_expires_at': '2020-01-01T00:00:00Z'}).canEdit, isFalse);
  });
}
