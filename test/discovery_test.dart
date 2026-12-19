import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/compose_screen.dart';
import 'package:hybridsocial/ui/discover.dart';
import 'package:hybridsocial/ui/onboarding.dart';
import 'package:hybridsocial/ui/post_actions.dart';
import 'package:hybridsocial/ui/profile_screen.dart';
import 'package:hybridsocial/ui/suggest.dart';
import 'package:hybridsocial/ui/timeline.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _who(String id) => {'id': id, 'handle': id, 'display_name': 'Name of $id'};

class _App extends AppState {
  final sent = <http.Request>[];
  bool refuse = false;
  Map<String, dynamic> me = {..._who('me'), 'onboarded_at': null};
  List<String> familiar = const ['amal', 'badr', 'cyrus'];

  Object _answer(http.Request r) {
    final p = r.url.path.replaceFirst('/api/v1/', '');
    if (r.method != 'GET') {
      return switch (p) {
        'accounts/update_credentials' => me = {...me, ...(jsonDecode(r.body) as Map)},
        _ when p.endsWith('/follow') => {'following': true},
        _ => {},
      };
    }
    return switch (p) {
      'auth/me' => me,
      'accounts/me/following' => {'data': [_who('amal'), _who('badr')]},
      'accounts/suggestions' => [_who('amal'), _who('dina')],
      'directory/new' => [_who('dina'), _who('eman'), _who('me')],
      'accounts/relationships' => [
          {'id': 'amal', 'following': true},
          {'id': 'dina', 'following': false},
        ],
      'accounts/eman/familiar_followers' => [for (final f in familiar) _who(f)],
      'accounts/eman' => _who('eman'),
      'trends/tags' => [
          {'name': 'Linux', 'slug': 'linux', 'score': 3.1, 'metadata': {'post_count': 12, 'unique_accounts': 4}},
        ],
      'search' => r.url.queryParameters['type'] == 'hashtags'
          ? {'hashtags': [{'name': 'linux'}]}
          : {'accounts': [_who('amal'), {..._who('amr'), 'handle': 'amr@far.example'}]},
      'statuses/p/context' => {'ancestors': [], 'descendants': []},
      _ => [],
    };
  }

  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async {
    sent.add(r);
    if (refuse) return http.Response('{"error":"nope"}', 422);
    return http.Response.bytes(utf8.encode(jsonEncode(_answer(r))), 200);
  }));

  Iterable<http.Request> did(String method, String path) => sent.where((r) => r.method == method && r.url.path.endsWith(path));
}

void main() {
  late _App app;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> open(WidgetTester t, Widget page, {String lang = 'en'}) async {
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(locale: Locale(lang), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
    ));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
  }

  TextEditingValue at(String text, [int? cursor]) => TextEditingValue(text: text, selection: TextSelection.collapsed(offset: cursor ?? text.length));

  test('the name or tag at the cursor is found and completed', () {
    expect(SuggestBar.tokenIn(at('hello @am')), '@am');
    expect(SuggestBar.tokenIn(at('@')), '@');
    expect(SuggestBar.tokenIn(at('مرحبا #لين')), '#لين');
    expect(SuggestBar.tokenIn(at('#')), isNull);
    expect(SuggestBar.tokenIn(at('mail me@am')), isNull);
    expect(SuggestBar.tokenIn(at('@am ')), isNull);
    final v = SuggestBar.complete(at('hi @am there', 6), '@amal');
    expect(v.text, 'hi @amal  there');
    expect(v.selection.baseOffset, 9);
  });

  testWidgets('a comment completes a mention: "@" offers those followed, a name also asks the server', (t) async {
    final post = Post.fromJson({'id': 'p', 'content': 'x', 'created_at': '2026-01-01T00:00:00Z', 'visibility': 'public', 'account': _who('eman')});
    await open(t, Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showCommentsSheet(c, post), child: const Text('open')))));
    await t.tap(find.text('open'));
    await settle(t);
    await t.enterText(find.byType(TextField), '@');
    await settle(t);
    expect(find.text('@amal'), findsOneWidget);
    expect(find.text('@badr'), findsOneWidget);
    expect(app.did('GET', '/search'), isEmpty);
    await t.enterText(find.byType(TextField), 'Hi @am');
    await settle(t);
    expect(find.text('@badr'), findsNothing);
    expect(find.text('@amal'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('@amr@far.example'));
    await t.pump();
    await t.tap(find.text('@amr@far.example'));
    await settle(t);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'Hi @amr@far.example ');
    expect(find.byType(ActionChip), findsNothing);
    await close(t);
  });

  testWidgets('a post completes names and tags', (t) async {
    await open(t, const ComposeScreen());
    final field = find.byType(TextField).first;
    await t.enterText(field, '#li');
    await settle(t);
    await t.tap(find.widgetWithText(ActionChip, '#linux'));
    await settle(t);
    expect(t.widget<TextField>(field).controller!.text, '#linux ');
    await t.enterText(field, '@ba');
    await settle(t);
    await t.tap(find.text('@badr'));
    await settle(t);
    expect(t.widget<TextField>(field).controller!.text, '@badr ');
    await close(t);
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('Explore offers tags, suggestions and new members, without those followed ($lang)', (t) async {
      final store = DiscoverStore(app);
      await open(t, Scaffold(body: SingleChildScrollView(child: Discover(store))), lang: lang);
      await store.load();
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.textContaining('Linux'), findsOneWidget);
      expect(find.text('Name of amal'), findsNothing); // followed
      expect(find.text('Name of me'), findsNothing);
      expect(find.text('Name of dina'), findsOneWidget); // in both lists
      expect(find.text('Name of eman'), findsOneWidget);
      await t.tap(find.text(S(lang)('follow')).first);
      await settle(t);
      expect(app.did('POST', '/accounts/dina/follow'), hasLength(1));
      expect(find.text(S(lang)('followingBtn')), findsOneWidget);
      await t.tap(find.textContaining('Linux'));
      await settle(t);
      expect(find.byType(TagScreen), findsOneWidget);
      await close(t);
      store.dispose();
    });
  }

  testWidgets('a visitor is asked for nothing that needs an account', (t) async {
    app.active = Session(domain: 'example.social', token: '', accountId: '', handle: '');
    final store = DiscoverStore(app);
    await store.load();
    expect(app.did('GET', '/suggestions'), isEmpty);
    expect(app.did('GET', '/relationships'), isEmpty);
    expect(store.tags, hasLength(1));
    store.dispose();
  });

  testWidgets('a profile tells which of its followers you follow', (t) async {
    await open(t, const ProfileScreen(accountId: 'eman'));
    final line = find.textContaining('more you follow');
    expect(line, findsOneWidget);
    expect(t.widget<Text>(line).data, allOf(contains('Name of amal'), contains('Name of badr'), contains('and 1 more')));
    await t.tap(line);
    await settle(t);
    expect(find.text('Name of cyrus'), findsOneWidget);
    await close(t);
  });

  group('the first steps', () {
    Session me() => app.active!;

    test('are due only where the server says they were not taken', () async {
      expect(await Onboarding.due(app.api, me()), isNotNull);
      app.me = {..._who('me'), 'onboarded_at': '2026-01-01T00:00:00Z'};
      expect(await Onboarding.due(app.api, me()), isNull);
      SharedPreferences.setMockInitialValues({});
      app.me = _who('me');
      expect(await Onboarding.due(app.api, me()), isNull, reason: 'an old server');
    });

    test('stay away once done, and the server is told when it can be', () async {
      app.refuse = true;
      await Onboarding.finish(app.api, me());
      app.refuse = false;
      app.sent.clear();
      expect(await Onboarding.due(app.api, me()), isNull);
      expect(jsonDecode(app.did('PATCH', '/update_credentials').single.body), {'onboarded': true});
      app.sent.clear();
      expect(await Onboarding.due(app.api, me()), isNull);
      expect(app.sent, isEmpty);
    });

    for (final lang in ['en', 'ar']) {
      testWidgets('save the profile, then offer people ($lang)', (t) async {
        final s = S(lang);
        await open(t, OnboardingScreen(me: app.me), lang: lang);
        expect(t.takeException(), isNull);
        await t.enterText(find.byType(TextField).first, 'New name');
        await t.tap(find.text(s('continue')));
        await settle(t);
        expect(jsonDecode(app.did('PATCH', '/update_credentials').single.body), {'display_name': 'New name'});
        expect(find.text('Name of dina'), findsOneWidget);
        await t.tap(find.text(s('follow')).last);
        await settle(t);
        expect(app.did('POST', '/accounts/dina/follow'), hasLength(1));
        await t.tap(find.text(s('onboardStart')));
        await settle(t);
        expect(jsonDecode(app.did('PATCH', '/update_credentials').last.body), {'onboarded': true});
        expect(t.takeException(), isNull);
        await close(t);
      });
    }

    testWidgets('can be skipped', (t) async {
      await open(t, OnboardingScreen(me: app.me));
      await t.tap(find.text('Skip'));
      await settle(t);
      expect(jsonDecode(app.did('PATCH', '/update_credentials').single.body), {'onboarded': true});
      await close(t);
    });
  });
}
