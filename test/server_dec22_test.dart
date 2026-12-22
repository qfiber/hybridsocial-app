import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';

void main() {
  test('a server tells whether @everyone notifies followers', () {
    Map<String, dynamic> raw(Object? enabled) => {
          'instance': {'everyone_mention': {'enabled': enabled, 'max_per_day': 1}},
        };
    expect(Capabilities.fromJson(raw(true)).everyone, isTrue);
    expect(Capabilities.fromJson(raw(false)).everyone, isFalse);
    expect(Capabilities.fromJson(const {}).everyone, isFalse, reason: 'an older server');
  });

  test('a story says whether it was seen, and a video has its still', () {
    final s = Story.fromJson({
      'id': 's1',
      'viewed': true,
      'published_at': '2026-12-22T10:00:00Z',
      'expires_at': '2026-12-23T10:00:00Z',
      'media': {'url': 'https://x/v.mp4', 'content_type': 'video/mp4', 'preview_url': 'https://x/v.jpg'},
    });
    expect((s.viewed, s.isVideo, s.previewUrl), (true, true, 'https://x/v.jpg'));
    final old = Story.fromJson({'id': 's2', 'published_at': '2026-12-22T10:00:00Z', 'expires_at': '2026-12-23T10:00:00Z', 'media': {'url': 'https://x/p.jpg'}});
    expect((old.viewed, old.previewUrl), (false, null));
  });

  test('the new notifications have words in both languages', () {
    for (final lang in ['ar', 'en']) {
      final s = S(lang);
      for (final k in ['n_mention_everyone', 'n_direct_message', 'everyoneHint', 'storyYours', 'e.trust.everyone_limit_reached', 'settings.notif_mention_everyone_desc', 'settings.notif_direct_message_desc']) {
        expect(s.t(k), isNot(k), reason: '$lang $k');
      }
      expect(s.f('n_direct_message', {'name': 'Amal'}), contains('Amal'));
    }
  });
}
