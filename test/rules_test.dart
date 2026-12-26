import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/rules.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _instance = {
  'title': 'Example',
  'vapid_public_key': 'k',
  'rules': [
    {'id': '1', 'text': 'Be kind', 'hint': 'No insults', 'translations': {'ar': {'text': 'كن لطيفًا', 'hint': ''}}},
    {'id': '2', 'text': 'No spam', 'hint': '', 'translations': {}},
  ],
};

class _App extends AppState {
  final left = <Session>[];
  @override
  Api get api => Api('example.social', token: 't', client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(_instance)), 200)));
  @override
  Future<void> signOut(Session s, {bool revoke = true}) async => left.add(s);
}

void main() {
  final me = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');

  /// The app as it starts, with what is kept about the rules for this account.
  Future<_App> start({bool? accepted, Map<String, dynamic> instance = _instance}) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'server:example.social': jsonEncode(instance), 'rules_accepted:${me.key}': ?accepted});
    await SessionStore.save([me]);
    final app = _App();
    await app.init();
    return app;
  }

  Future<void> open(WidgetTester t, AppState app, Widget page, String lang) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(locale: Locale(lang), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
    ));
    await t.pumpAndSettle();
  }

  test('a rule comes in the language asked for, else as written', () {
    final rules = ServerInfo.fromJson('x', _instance).rules;
    expect([rules[0].textIn('ar'), rules[0].hintIn('ar'), rules[1].textIn('ar')], ['كن لطيفًا', 'No insults', 'No spam']);
    expect(rules[0].textIn('en'), 'Be kind');
    expect(ServerInfo.fromJson('x', {}).rules, isEmpty);
  });

  testWidgets('the rules are due until the account accepts them', (t) async {
    await t.runAsync(() async {
      expect((await start(accepted: true)).rulesDue, isFalse);
      expect((await start(instance: {'title': 'x'})).rulesDue, isFalse, reason: 'no rules to accept');
      final app = await start();
      expect(app.rulesDue, isTrue);
      await app.acceptRules();
      expect(app.rulesDue, isFalse);
      expect((await SharedPreferences.getInstance()).getBool('rules_accepted:${me.key}'), isTrue);
    });
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('they can be accepted or declined, and read in the settings ($lang)', (t) async {
      final s = S(lang);
      final app = (await t.runAsync(() => start()))!;
      await open(t, app, const AcceptRulesScreen(), lang);
      expect(find.text(lang == 'ar' ? 'كن لطيفًا' : 'Be kind'), findsOneWidget);
      await t.tap(find.text(s('rulesDecline')));
      await t.pumpAndSettle();
      expect(app.left.single.key, me.key);
      expect(app.rulesDue, isTrue);
      await t.tap(find.text(s('rulesAccept')));
      await t.pumpAndSettle();
      expect(app.rulesDue, isFalse);

      await open(t, app, const ServerRulesPage(), lang);
      expect(find.text('No spam'), findsOneWidget);
      expect(find.text(s('rulesAccept')), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
