import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/compose_screen.dart';
import 'package:hybridsocial/ui/post_actions.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:hybridsocial/ui/thread_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Post _p(String id, String? parent) =>
    Post(id: id, contentHtml: '<p>text $id</p>', createdAt: DateTime(2026), parentId: parent, account: Account(id: 'u$id', handle: 'user$id'));

Widget _app(AppState app, Widget home) => ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
      ),
    );

void main() {
  for (final flat in [false, true]) {
    testWidgets('a deep thread lays out on a small phone (flat: $flat)', (t) async {
      t.view.physicalSize = const Size(360, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final app = AppState()..caps = Capabilities(flatReplies: flat);
      final replies = [_p('0', 'root'), for (var i = 1; i < 8; i++) _p('$i', '${i - 1}')];
      await t.pumpWidget(_app(app, Scaffold(body: CustomScrollView(slivers: [ThreadReplies(root: _p('root', null), replies: replies, onRemoved: (_) {})]))));
      expect(t.takeException(), isNull);
      expect(find.byType(PostCard), findsNWidgets(flat ? 8 : 5));
      if (!flat) {
        await t.tap(find.text('عرض 3 ردود أخرى'));
        await t.pump();
        expect(find.byType(PostCard), findsNWidgets(8));
        expect(t.takeException(), isNull);
      }
    });
  }

  testWidgets('the dial offers premium reactions only to tiers that may use them', (t) async {
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final premium = [for (var i = 0; i < 9; i++) PremiumReaction('p$i', character: '🔥')];
    for (final allowed in [false, true]) {
      final app = AppState()..caps = Capabilities(premium: premium, premiumAllowed: allowed);
      final dial = ReactionDial();
      String? picked;
      late BuildContext ctx;
      await t.pumpWidget(_app(app, Builder(builder: (c) {
        ctx = c;
        return const SizedBox.expand();
      })));
      dial.open(ctx, const Offset(330, 500), null, (r) => picked = r);
      dial.release();
      await t.pump();
      final fires = find.text('🔥');
      expect(fires, findsNWidgets(allowed ? 7 : 0));
      if (allowed) {
        for (final e in fires.evaluate()) {
          final box = t.getRect(find.byWidget(e.widget).first);
          expect(box.left >= 0 && box.right <= 360 && box.top >= 0, isTrue);
        }
        // No two of the 12 buttons cover each other.
        final at = [for (final e in find.byType(AnimatedScale).evaluate()) t.getCenter(find.byElementPredicate((x) => x == e))];
        expect(at.length, 12);
        for (var i = 0; i < at.length; i++) {
          for (var j = 0; j < i; j++) {
            expect((at[i] - at[j]).distance, greaterThan(52), reason: '$j and $i');
          }
        }
        await t.tap(fires.first);
        expect(picked, 'p0');
      }
      dial.close();
      await t.pump();
    }
  });

  testWidgets('a draft opens with its text, warning, poll and group', (t) async {
    final app = AppState()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    final d = Draft(
      id: 'd1',
      content: 'نص المسودة',
      spoilerText: 'تحذير',
      pollOptions: const ['نعم', 'لا'],
      target: const PostTarget.group('g', 'لينكس'),
      updatedAt: DateTime(2026),
    );
    await t.pumpWidget(_app(app, ComposeScreen(draft: d, target: d.target)));
    await t.pump(const Duration(seconds: 1));
    for (final text in ['نص المسودة', 'تحذير', 'نعم', 'لا', 'النشر إلى لينكس', 'تحديث المسودة']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });
}
