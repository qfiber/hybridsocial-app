import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/models.dart';

Map<String, dynamic> post(String id, {Map<String, dynamic>? reblogOf}) => {
      'id': id,
      'content': '<p>hi $id</p>',
      'created_at': '2026-12-14T07:00:00Z',
      'account': {'id': 'a1', 'username': 'u', 'acct': 'u', 'display_name': 'U'},
      'replies_count': 1,
      'reblogs_count': 2,
      'favourites_count': 3,
      if (reblogOf != null) 'reblog': reblogOf,
    };

void main() {
  test('toCache round-trips and keeps user changes', () {
    final p = Post.fromJson(post('1'));
    p.reactionCount = 9;
    p.myReaction = 'love';
    p.isBookmarked = true;
    final back = Post.fromJson(p.toCache()!);
    expect(back.id, '1');
    expect(back.reactionCount, 9);
    expect(back.myReaction, 'love');
    expect(back.isBookmarked, isTrue);
    expect(back.replyCount, 1);
  });

  test('boost rows keep their wrapper id and booster', () {
    final row = post('w9', reblogOf: post('7'));
    final p = Post.fromJson(row);
    expect(p.id, '7');
    expect(p.boostedBy, isNotNull);
    p.boostCount = 5;
    final j = p.toCache()!;
    expect(j['id'], 'w9');
    final back = Post.fromJson(j);
    expect(back.id, '7');
    expect(back.boostCount, 5);
    expect(back.boostedBy, isNotNull);
  });
}
