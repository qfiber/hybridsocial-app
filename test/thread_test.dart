import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/thread.dart';
import 'package:hybridsocial/l10n/strings.dart';

Post _p(String id, String? parent, {String by = 'x', int minute = 0}) => Post(
      id: id,
      contentHtml: id,
      createdAt: DateTime(2026, 1, 1, 0, minute),
      parentId: parent,
      account: Account(id: by, handle: by),
    );

void main() {
  test('replies nest under their parent, with lines for later siblings', () {
    final rows = threadRows([_p('a', 'root'), _p('b', 'root'), _p('a1', 'a'), _p('a2', 'a'), _p('a1x', 'a1')]);
    expect([for (final r in rows) '${r.post.id}${r.depth}'], ['a0', 'a11', 'a1x2', 'a21', 'b0']);
    expect(rows[1].more, isTrue); // a2 follows a1
    expect(rows[2].through, [true, true]); // b and a2 are still to come
    expect(rows[3].through, [true]);
  });

  test('a reply whose parent was deleted is kept, at the top level', () {
    expect(threadRows([_p('a', 'gone')]).single.depth, 0);
  });

  test('deep replies wait behind "show more", which opens more levels', () {
    final chain = [_p('0', 'root'), for (var i = 1; i < 12; i++) _p('$i', '${i - 1}')];
    final rows = threadRows(chain);
    expect(rows.length, 5); // depths 0 to 4
    expect(rows.last.hidden, 7);
    final more = threadRows(chain, expanded: {'4': threadStep});
    expect(more.length, 10);
    expect(more.last.hidden, 2);
  });

  test('flat replies are oldest first and name who they answer', () {
    final flat = flatReplies([
      _p('c', 'b', by: 'cat', minute: 3),
      _p('b', 'root', by: 'bob', minute: 2),
      _p('a', 'root', by: 'ann', minute: 1),
    ], 'owner');
    expect([for (final f in flat) f.post.id], ['a', 'b', 'c']);
    expect([for (final f in flat) f.replyTo], [null, null, '@bob']);
  });

  test('Arabic plurals of "show more replies"', () {
    final ar = S('ar');
    expect(moreReplies(ar, 1), 'عرض ردّ آخر');
    expect(moreReplies(ar, 2), 'عرض ردّين آخرين');
    expect(moreReplies(ar, 7), 'عرض 7 ردود أخرى');
    expect(moreReplies(ar, 15), 'عرض 15 ردًّا آخر');
    expect(moreReplies(ar, 100), 'عرض 100 ردّ آخر');
    expect(moreReplies(S('en'), 2), 'Show 2 more replies');
  });
}
