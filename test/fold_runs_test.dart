import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:hybridsocial/ui/timeline.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

List<Object> fold(List<String> items, {int after = 2, Set<String> unfolded = const {}}) =>
    foldRuns(items, after: after, idOf: (x) => x, authorOf: (x) => (id: x[0], name: x[0]), unfolded: unfolded);

List<String> shape(List<Object> rows) => [for (final r in rows) r is FoldedRun ? '+${r.ids.length}${r.name}' : '$r'];

void main() {
  test('a run is folded after its first posts, and starts again after someone else', () {
    expect(shape(fold(['a1', 'a2', 'a3', 'a4', 'b1', 'a5', 'a6', 'a7'])), ['a1', 'a2', '+2a', 'b1', 'a5', 'a6', '+1a']);
    expect(shape(fold(['a1', 'a2', 'a3'], after: 0)), ['a1', 'a2', 'a3']);
    expect(fold([]), isEmpty);
  });

  test('unfolded posts stay when a newer one arrives on top', () {
    expect(shape(fold(['a0', 'a1', 'a2', 'a3', 'a4'], unfolded: {'a3', 'a4'})), ['a0', 'a1', '+1a', 'a3', 'a4']);
  });

  test('the limit is the server admin\'s', () {
    ServerInfo info(Map<String, dynamic> j) => ServerInfo.fromJson('x', j);
    expect(info({'configuration': {'feeds': {'collapse_author_runs_after': 2}}}).foldRunsAfter, 2);
    expect(info({}).foldRunsAfter, 0);
  });

  test('Arabic plurals', () {
    final s = S('ar');
    expect([for (final n in [1, 2, 5, 14, 100]) morePostsFrom(s, n, 'سارة')], [
      'عرض منشور آخر من سارة',
      'عرض منشورين آخرين من سارة',
      'عرض 5 منشورات أخرى من سارة',
      'عرض 14 منشورًا آخر من سارة',
      'عرض 100 منشور آخر من سارة',
    ]);
  });

  testWidgets('the button shows the rest of the run, in its place', (t) async {
    t.view.physicalSize = const Size(360, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Post p(String id, String by) => Post(id: id, contentHtml: '<p>text $id</p>', createdAt: DateTime(2026), account: Account(id: by, handle: by, displayName: by));
    final app = AppState()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: S.supported,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: PostList(
            foldAfter: 2,
            load: (_) async => ResultPage([for (var i = 0; i < 5; i++) p('$i', 'Sara'), p('9', 'Omar')], null),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byType(PostCard), findsNWidgets(3));
    await t.tap(find.text('عرض 3 منشورات أخرى من Sara'));
    await t.pumpAndSettle();
    expect(find.byType(PostCard), findsNWidgets(6));
    expect(find.byType(OutlinedButton), findsNothing);
    expect(t.takeException(), isNull);
  });
}
