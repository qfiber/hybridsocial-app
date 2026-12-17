import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/open_external.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:hybridsocial/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _App extends AppState {
  _App(this.answer) {
    active = Session(domain: 'example.social', token: 't', accountId: '1', handle: 'me', refreshToken: 'r');
    sessions = [active!];
  }
  final Future<Session> Function(Session s) answer;
  int refreshes = 0;
  bool signedOut = false;

  @override
  Future<Session> refreshSession(Session s) {
    refreshes++;
    return answer(s);
  }

  @override
  Future<void> signOut(Session s, {bool revoke = true}) async => signedOut = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});

  test('only web and mail links leave the app', () {
    for (final ok in ['https://a.example/x', 'http://a.example', 'mailto:me@a.example']) {
      expect(canOpenExternal(Uri.parse(ok)), isTrue, reason: ok);
    }
    for (final bad in ['file:///etc/passwd', 'intent://x#Intent;end', 'smb://a/b', 'javascript:alert(1)', 'https:', '/x']) {
      expect(canOpenExternal(Uri.parse(bad)), isFalse, reason: bad);
    }
  });

  test('requests refused together share one refresh', () async {
    final gate = Completer<void>();
    final app = _App((s) async {
      await gate.future;
      return s.copyWith(token: 'new', refreshToken: 'r2');
    });
    final both = Future.wait([app.handleUnauthorized(), app.handleUnauthorized()]);
    gate.complete();
    expect(await both, [true, true]);
    expect(app.refreshes, 1);
    expect(app.active!.token, 'new');
  });

  test('a lost connection does not sign out, a refusal does', () async {
    for (final e in [http.ClientException('offline'), ApiException(502, 'bad gateway')]) {
      final app = _App((_) async => throw e);
      expect(await app.handleUnauthorized(), isFalse);
      expect(app.signedOut, isFalse);
    }
    final app = _App((_) async => throw ApiException(400, 'invalid_grant'));
    expect(await app.handleUnauthorized(), isFalse);
    expect(app.signedOut, isTrue);
  });

  testWidgets('images in text wait too when remote media is off', (t) async {
    final app = _App((s) async => s)..remoteMedia = false;
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: const MaterialApp(home: Material(child: HtmlBody('<p>hi <img src="https://spy.example/x.png" alt="cat"></p>'))),
    ));
    expect(find.byType(Image), findsNothing);
    expect(find.text('cat'), findsOneWidget);
  });

  testWidgets('a link can not walk out of its API path', (t) async {
    final app = _App((s) async => s);
    late BuildContext context;
    final pushed = <Route>[];
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        navigatorObservers: [_Observer(pushed)],
        home: Builder(builder: (c) {
          context = c;
          return const SizedBox();
        }),
      ),
    ));
    pushed.clear();
    openLink(context, Uri.parse('https://example.social/post/..%2F..%2Faccounts%2Fblocks'));
    openLink(context, Uri.parse('https://example.social/tags/x%2F..%2Fy'));
    expect(pushed, isEmpty);
  });
}

class _Observer extends NavigatorObserver {
  _Observer(this.pushed);
  final List<Route> pushed;
  @override
  void didPush(Route route, Route? previousRoute) => pushed.add(route);
}
