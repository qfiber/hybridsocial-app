import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _App extends AppState {
  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async => http.Response('{}', 200)));
}

Post pagePost({required bool canEdit, bool pinned = false}) => Post.fromJson({
      'id': 'p1',
      'content': '<p>hello</p>',
      'created_at': '2026-12-24T00:00:00Z',
      'visibility': 'public',
      'is_pinned': pinned,
      'pin_scope': 'page',
      'account': {'id': 'page1', 'handle': 'kadaya', 'account_type': 'page'},
      'page': {'id': 'page1', 'name': 'Kadaya', 'can_edit': canEdit},
    });

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a page post says whether the viewer may run it, and where it pins', () {
    expect((pagePost(canEdit: true).meta.pageCanEdit, pagePost(canEdit: true).meta.pinScope), (true, 'page'));
    expect(pagePost(canEdit: false).meta.pageCanEdit, isFalse);
    final plain = Post.fromJson({'id': 'p2', 'content': '', 'created_at': '2026-12-24T00:00:00Z', 'account': {'id': 'u', 'handle': 'u'}});
    expect((plain.meta.pageCanEdit, plain.meta.pinScope), (false, 'profile'));
    final inGroup = Post.fromJson({'id': 'p3', 'content': '', 'created_at': '2026-12-24T00:00:00Z', 'account': {'id': 'u', 'handle': 'u'}, 'group': {'id': 'g', 'name': 'G'}});
    expect(inGroup.meta.pinScope, 'group', reason: 'an older server without pin_scope');
  });

  for (final lang in ['en', 'ar']) {
    for (final canEdit in [true, false]) {
      testWidgets('a page manager may pin, edit and delete the page\'s post, others may report it ($lang, $canEdit)', (t) async {
        t.view.physicalSize = const Size(400, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final s = S(lang);
        final app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
        await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: app,
          child: MaterialApp(
            locale: Locale(lang),
            supportedLocales: S.supported,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(body: SingleChildScrollView(child: PostCard(post: pagePost(canEdit: canEdit)))),
          ),
        ));
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.byIcon(Symbols.more_horiz).first);
        await t.pump(const Duration(milliseconds: 500));
        await t.pump(const Duration(milliseconds: 500));
        final manage = [s.f('pinOnNamed', {'name': 'Kadaya'}), s('editPost'), s('delete')];
        for (final label in manage) {
          expect(find.text(label), canEdit ? findsOneWidget : findsNothing, reason: label);
        }
        expect(find.text(s('report')), canEdit ? findsNothing : findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 15));
      });
    }
  }
}
