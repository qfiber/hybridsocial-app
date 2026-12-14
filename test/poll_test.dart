import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/models.dart';

void main() {
  final json = {
    'id': 'p1',
    'content': '<p>?</p>',
    'created_at': '2026-12-14T08:00:00Z',
    'account': {'id': 'a1', 'handle': 'sam'},
    'is_muted': true,
    'edit_expires_at': '2099-01-01T00:00:00Z',
    'poll': {
      'id': 'q1',
      'multiple': false,
      'voted': false,
      'votes_count': 3,
      'voters_count': 3,
      'options': [
        {'title': 'A', 'votes_count': 2},
        {'title': 'B', 'votes_count': 1},
      ],
    },
  };

  test('poll, mute and edit window are parsed', () {
    final p = Post.fromJson(json);
    expect(p.poll!.options, [('A', 2), ('B', 1)]);
    expect(p.isMuted, isTrue);
    expect(p.canEdit, isTrue);
  });

  test('a vote survives the local cache', () {
    final p = Post.fromJson(json);
    p.poll = Poll(id: 'q1', voted: true, ownVotes: const [1], votesCount: 4, options: const [('A', 2), ('B', 2)]);
    final again = Post.fromJson(p.toCache()!);
    expect(again.poll!.voted, isTrue);
    expect(again.poll!.ownVotes, [1]);
    expect(again.poll!.options[1].$2, 2);
  });
}
