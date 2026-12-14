import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/models.dart';

void main() {
  test('a poll is sent as the web sends it, not as Mastodon poll {}', () async {
    late Map<String, dynamic> sent;
    final api = Api('example.social', token: 't', client: MockClient((r) async {
      sent = jsonDecode(r.body) as Map<String, dynamic>;
      return http.Response('{"id":"s1","scheduled_at":"2030-01-01T00:00:00Z"}', 200);
    }));
    final at = DateTime.utc(2030);
    final p = await api.createPost(
      content: 'which?',
      pollOptions: ['a', 'b'],
      pollMultiple: true,
      pollDuration: const Duration(hours: 6),
      scheduledAt: at,
      expiresIn: const Duration(days: 1),
      markdown: false,
      sensitive: true,
    );
    expect(p, isNull); // a scheduled post isn't a post yet
    expect(sent['post_type'], 'poll');
    expect(sent['options'], ['a', 'b']);
    expect(sent['multiple_choice'], isTrue);
    expect(sent.containsKey('poll'), isFalse);
    expect(DateTime.parse(sent['expires_at']).isAfter(DateTime.now().toUtc()), isTrue);
    expect(sent['scheduled_at'], at.toIso8601String());
    expect(sent['expires_in'], 86400);
    expect(sent['markdown'], isFalse);
    expect(sent['sensitive'], isTrue);
  });

  test('tier limits come from /auth/me', () {
    final l = ComposeLimits.fromJson({
      'limits': {'char_limit': 800, 'media_per_post': 2, 'poll_options': 2, 'scheduled_posts': false, 'post_expiry': true, 'markdown': 'none'},
      'post_expiry_bounds': {'min': 3600, 'max': 604800},
    });
    expect(l.chars, 800);
    expect(l.media, 2);
    expect(l.schedule, isFalse);
    expect(l.expiry, isTrue);
    expect(l.markdown, 'none');
    expect(l.expiryMin, const Duration(hours: 1));
    expect(l.expiryMax, const Duration(days: 7));
  });
}
