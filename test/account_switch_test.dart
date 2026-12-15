import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/home_shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _App extends AppState {
  @override
  Api get api => Api(active!.domain, token: active!.token, client: MockClient((r) async {
        final who = active!.accountId;
        if (r.url.path.endsWith('/timelines/home')) {
          return http.Response(jsonEncode([
            {'id': 'p-$who', 'content': 'post for $who', 'created_at': '2026-01-01T00:00:00Z', 'visibility': 'public', 'account': {'id': 'u', 'handle': 'u'}},
          ]), 200);
        }
        return http.Response(r.url.path.endsWith('/stories') ? '{"groups":[]}' : '[]', 200);
      }));
  void use(String id) {
    active = Session(domain: 'example.social', token: id, accountId: id, handle: id);
    notifyListeners();
  }
}

void main() {
  testWidgets('switching accounts starts new pages, with the new account\'s posts', (t) async {
    SharedPreferences.setMockInitialValues({});
    final app = _App()..use('first');
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(supportedLocales: const [Locale('en')], localizationsDelegates: GlobalMaterialLocalizations.delegates, home: const HomeShell()),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    expect(find.textContaining('post for first', findRichText: true), findsWidgets);
    app.use('second');
    await settle();
    expect(find.textContaining('post for first', findRichText: true), findsNothing);
    expect(find.textContaining('post for second', findRichText: true), findsWidgets);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
