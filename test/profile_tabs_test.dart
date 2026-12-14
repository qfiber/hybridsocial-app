import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';

Map<String, dynamic> _account(String id) => {'id': id, 'handle': id, 'display_name': id};
Map<String, dynamic> _post(String id, String by) =>
    {'id': id, 'content': 'hi', 'account': _account(by), 'created_at': '2026-12-01T00:00:00Z'};

void main() {
  test('the Boosts tab asks for only_boosts and reads boost entries', () async {
    late Uri asked;
    final api = Api('example.social', token: 't', client: MockClient((r) async {
      asked = r.url;
      return http.Response(
          jsonEncode([
            {'id': 'b1', 'type': 'boost', 'created_at': '2026-12-02T00:00:00Z', 'account': _account('me'), 'post': _post('p1', 'ann')},
          ]),
          200);
    }));
    final page = await api.accountPosts('me', filter: 'boosts');
    expect(asked.queryParameters['only_boosts'], 'true');
    expect(page.items.single.id, 'p1');
    expect(page.items.single.boostedBy?.id, 'me');
    expect(page.items.single.account.id, 'ann');
  });

  test('the Replies tab asks the server for only_replies', () async {
    late Uri asked;
    final api = Api('example.social', token: 't', client: MockClient((r) async {
      asked = r.url;
      return http.Response('[]', 200);
    }));
    await api.accountPosts('me', filter: 'replies');
    expect(asked.queryParameters['only_replies'], 'true');
    expect(asked.queryParameters.containsKey('exclude_replies'), isFalse);
  });
}
