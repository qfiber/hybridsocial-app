import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/models.dart';

void main() {
  test('native notification with a post preview keeps its post', () {
    final n = AppNotification.fromJson({
      'id': 'n1',
      'type': 'reaction',
      'created_at': '2026-12-14T08:00:00Z',
      'read': false,
      'account': {'id': 'a1', 'handle': 'sam', 'display_name': 'Sam'},
      'target_type': 'post',
      'target_id': 'p1',
      'reaction_type': 'love',
      'post': {'id': 'p1', 'content': '<p>hi</p>', 'media_attachments': []},
    });
    expect(n.post?.id, 'p1');
    expect(n.reaction, 'love');
  });

  test('a broken post does not drop the notification', () {
    final n = AppNotification.fromJson({
      'id': 'n2',
      'type': 'follow',
      'account': {'id': 'a1', 'handle': 'sam'},
      'post': {'id': 5, 'content': 7},
    });
    expect(n.id, 'n2');
  });
}
