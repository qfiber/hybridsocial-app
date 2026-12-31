import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/notify.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:unifiedpush_platform_interface/unifiedpush_platform_interface.dart';

class _Push extends UnifiedPushPlatform {
  String? used;
  final registered = <String>{};

  @override
  Future<bool> tryUseCurrentOrDefaultDistributor() async {
    used ??= Notify.google;
    return true;
  }

  @override
  Future<List<String>> getDistributors(List<String> features) async => [Notify.google, 'io.heckel.ntfy'];
  @override
  Future<String?> getDistributor() async => used;
  @override
  Future<void> saveDistributor(String distributor) async => used = distributor;
  @override
  Future<void> register(String instance, List<String> features, String? messageForDistributor, String? vapid) async => registered.add(instance);
  @override
  Future<void> unregister(String instance) async {
    registered.remove(instance);
    if (registered.isEmpty) used = null;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _App extends AppState {
  final chosen = <String?>[];
  @override
  Future<void> reloadPrefs() async {}
  @override
  bool pushOk(Session s) => true;
  @override
  Future<void> choosePush(String? distributor) async {
    chosen.add(distributor);
    (UnifiedPushPlatform.instance as _Push).used = distributor;
  }
}

void main() {
  testWidgets('the push page offers Google, the installed apps and the periodic check', (t) async {
    UnifiedPushPlatform.instance = _Push()..used = Notify.google;
    Notify.isAndroid = true;
    addTearDown(() => Notify.isAndroid = false);
    final app = _App()..sessions = [Session(domain: 'example.social', token: 'a', accountId: 'a', handle: 'a')];
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(supportedLocales: const [Locale('en')], localizationsDelegates: GlobalMaterialLocalizations.delegates, home: const PushPage()),
    ));
    await t.pumpAndSettle();
    expect(find.text('Google · On'), findsOneWidget);
    expect(find.text('io.heckel.ntfy'), findsOneWidget);

    await t.tap(find.text('Periodic check'));
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(app.chosen, [null]);
    expect(find.byIcon(Icons.refresh), findsNothing);

    await t.tap(find.text('Google'));
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(app.chosen, [null, Notify.google]);
    expect(find.text('Google · On'), findsOneWidget);
  });

  test('the periodic check, once chosen, holds for later sign-ins until a service is chosen', () async {
    SharedPreferences.setMockInitialValues({});
    final push = _Push();
    UnifiedPushPlatform.instance = push;
    Notify.isAndroid = true;
    addTearDown(() => Notify.isAndroid = false);
    final a = Session(domain: 'example.social', token: 'a', accountId: 'a', handle: 'a');
    final b = Session(domain: 'example.social', token: 'b', accountId: 'b', handle: 'b');

    expect(await Notify.registerPush(a, 'key'), isTrue);
    expect(await Notify.distributor(), Notify.google);

    await Notify.usePolling([a]);
    expect(push.registered, isEmpty);
    expect(await Notify.registerPush(b, 'key'), isFalse);
    expect(await Notify.distributor(), isNull);

    expect(await Notify.registerPush(b, 'key', distributor: 'io.heckel.ntfy'), isTrue);
    expect(await Notify.registerPush(a, 'key'), isTrue);
    expect(await Notify.distributor(), 'io.heckel.ntfy');
    expect(push.registered, {a.key, b.key});
  });
}
