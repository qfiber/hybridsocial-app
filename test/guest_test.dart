import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/explore_screen.dart';
import 'package:hybridsocial/ui/guest.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:hybridsocial/ui/welcome_screen.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _App extends AppState {
  final requests = <http.Request>[];
  @override
  late final Api api = Api('example.social', client: MockClient((r) async {
    requests.add(r);
    if (!r.url.path.contains('timelines')) return http.Response('[]', 200);
    return http.Response(
        jsonEncode([
          {
            'id': 'p1',
            'content': '<p>hello</p>',
            'created_at': '2026-01-01T00:00:00Z',
            'visibility': 'public',
            'account': {'id': 'u', 'handle': 'u'},
          }
        ]),
        200);
  }));
}

ServerInfo info({bool community = false}) => ServerInfo.fromJson('example.social', {
      'title': 'Example',
      'configuration': {
        'feeds': {'community': community},
      },
    });

void main() {
  Future<void> show(WidgetTester t, AppState app, Widget page, {String lang = 'en'}) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        locale: Locale(lang),
        supportedLocales: S.supported,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: page,
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 15));
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a visit has no account, sends no token, and gives back the account before it', () async {
    final app = AppState();
    final mine = app.active = Session(domain: 'home.social', token: 't', accountId: 'me', handle: 'me');
    expect((app.guest, app.signedIn), (false, true));
    app.active = Session(domain: 'example.social', token: '', accountId: '', handle: '');
    expect((app.guest, app.signedIn, app.api.token), (true, false, null));
    expect(await app.handleUnauthorized(), false);
    expect(app.guest, true, reason: 'an answer of 401 does not end the visit');
    app.active = mine;
    expect(app.api.token, 't');
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('a visitor reads posts, and is asked to sign in before taking part ($lang)', (t) async {
      final app = _App()..active = Session(domain: 'example.social', token: '', accountId: '', handle: '');
      app.server = info(community: true);
      await show(t, app, const GuestShell(), lang: lang);
      expect(find.byType(PostCard), findsWidgets);
      expect(t.takeException(), isNull);
      await t.tap(find.byIcon(Symbols.more_horiz).first);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byIcon(Symbols.bookmark).first);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(ServerSheet), findsOneWidget);
      expect(app.requests.where((r) => r.method != 'GET'), isEmpty);
      await t.tapAt(const Offset(180, 5));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(ServerSheet), findsNothing);
      await t.tap(find.text(S(lang)('guestJoin')));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(ServerSheet), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('Shared is in Explore when the server has it, and Trending stays first to open', (t) async {
    final app = _App()..active = Session(domain: 'example.social', token: '', accountId: '', handle: '');
    app.server = info();
    await show(t, app, const Scaffold(body: ExploreView()));
    expect(find.text('Shared'), findsNothing);
    app.server = info(community: true);
    app.requests.clear();
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.notifyListeners();
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(app.requests.map((r) => r.url.path), everyElement(isNot(contains('community'))));
    await t.tap(find.text('Shared'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(app.requests.last.url.path, '/api/v1/timelines/community');
    expect(t.takeException(), isNull);
    await close(t);
  });
}
