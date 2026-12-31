import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/import_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _App extends AppState {
  final sent = <http.Request>[];
  _App() {
    active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
  }
  @override
  Api get api => Api('example.social', token: 't', client: MockClient((r) async {
        sent.add(r);
        return http.Response('{"queued":2,"started":true}', 200);
      }));
}

void main() {
  test('accounts are found in the files servers and spreadsheets write', () {
    expect(accountsInCsv('Account address,Show boosts,Notify on new posts,Languages\namal@one.example,true,false,\r\nb.adr_1@two.example,true,false,"ar, en"\n'), ['amal@one.example', 'b.adr_1@two.example']);
    expect(accountsInCsv('"@amal@one.example";"true"\n\n# note\namal@one.example\tx\n'), ['amal@one.example'], reason: 'quotes, other separators, twice the same');
    expect(accountsInCsv(utf8.decode([0xEF, 0xBB, 0xBF, ...utf8.encode('amal@one.example')])), ['amal@one.example'], reason: 'the mark some programs start a file with');
    expect(accountsInCsv('#domain,#severity\nbad.example,suspend\n'), isEmpty, reason: 'a list of servers');
    expect(accountsInCsv('PNG\u0000\u0001 @ x@y\nhello world'), isEmpty);
  });

  testWidgets('nothing is sent before the number of accounts is confirmed', (t) async {
    final app = _App();
    var csv = 'Account address\namal@one.example\nbadr@two.example';
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        supportedLocales: const [Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => importAccounts(c, 'blocks', csv), child: const Text('go')))),
      ),
    ));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('Accounts in the file: 2. Block them all?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(app.sent, isEmpty);

    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    await t.tap(find.text('Import'));
    await t.pumpAndSettle();
    expect(app.sent.single.url.path, '/api/v1/import');
    expect(jsonDecode(app.sent.single.body), {'type': 'blocks', 'data': 'amal@one.example\nbadr@two.example'});
    await t.pumpAndSettle(const Duration(seconds: 5));

    csv = 'nothing here';
    await t.tap(find.text('go'));
    await t.pump();
    expect(find.textContaining('There are no accounts'), findsOneWidget);
    expect(app.sent, hasLength(1));
    await t.pumpAndSettle(const Duration(seconds: 5));
  });
}
