import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/social.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/deleted_screen.dart';
import 'package:hybridsocial/ui/groups_screen.dart';
import 'package:hybridsocial/ui/notifications_screen.dart';
import 'package:hybridsocial/ui/pages_screen.dart';
import 'package:hybridsocial/ui/profile_screen.dart';
import 'package:hybridsocial/ui/takedowns_screen.dart';
import 'package:hybridsocial/ui/verification_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _App extends AppState {
  /// Method and path of each request, with what was sent.
  final sent = <(String, Map)>[];

  /// Answers that replace the ones below, by method and path.
  final answers = <String, (int, Object)>{};

  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async {
    final p = r.url.path.replaceFirst('/api/v1/', '');
    sent.add(('${r.method} $p', r.body.isEmpty ? {} : jsonDecode(r.body) as Map));
    final (status, body) = answers['${r.method} $p'] ??
        (200, switch (p) {
          'accounts/amal' => {'id': 'amal', 'handle': 'amal', 'display_name': 'Amal'},
          'accounts/relationships' => [{'id': 'amal'}],
          _ => [],
        });
    return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
  }));

  Iterable<Map> bodies(String request) => [for (final (r, b) in sent) if (r == request) b];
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
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(key: UniqueKey(), locale: Locale(lang), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
    ));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t);
  }

  Map<String, dynamic> removed(String id, String status, {String type = 'post', Duration left = const Duration(days: 5, hours: 2)}) => {
        'id': id,
        'target_type': type,
        'status': status,
        'reason': 'reason of $id',
        'purge_after': DateTime.now().add(left).toUtc().toIso8601String(),
        'created_at': '2026-01-01T00:00:00Z',
      };

  test('a takedown takes the newest appeal, and stands without the appeals', () async {
    app.answers['GET takedowns'] = (200, {'data': [removed('t1', 'active'), removed('t2', 'restored')]});
    app.answers['GET appeals'] = (200, {
      'data': [
        {'id': 'a2', 'takedown_id': 't1', 'status': 'rejected', 'response': 'It stays.', 'created_at': '2026-01-03T00:00:00Z'},
        {'id': 'a1', 'takedown_id': 't1', 'status': 'pending', 'created_at': '2026-01-02T00:00:00Z'},
      ],
    });
    final l = await app.api.takedowns();
    expect([for (final t in l) (t.id, t.appeal, t.answer)], [('t1', 'rejected', 'It stays.'), ('t2', null, null)]);
    expect(l.first.daysLeft(DateTime.now()), 5);
    expect(l.first.daysLeft(DateTime.now().add(const Duration(days: 30))), 0);

    app.answers['GET appeals'] = (500, {'error': 'x'});
    expect(await app.api.takedowns(), hasLength(2));
    app.answers['GET takedowns'] = (500, {'error': 'x'});
    await expectLater(app.api.takedowns(), throwsA(anything));
  });

  testWidgets('an appeal needs a reason, keeps the text when refused, and is sent once', (t) async {
    app.answers['GET takedowns'] = (200, {'data': [removed('t1', 'active'), removed('t2', 'purged', type: 'something_new')]});
    app.answers['POST takedowns/t1/appeal'] = (409, {'error': 'appeal.already_pending'});
    await open(t, const TakedownsPage());
    expect(find.textContaining('reason of t1'), findsOneWidget);
    expect(find.textContaining('5 days'), findsOneWidget);
    expect(find.text('Content'), findsOneWidget, reason: 'a kind the app does not know');
    expect(find.text('Appeal this'), findsOneWidget, reason: 'only what is still active');

    await tap(t, find.text('Appeal this'));
    final send = find.widgetWithText(FilledButton, 'Submit appeal');
    await t.enterText(find.byType(TextField), 'short');
    await settle(t);
    expect(t.widget<FilledButton>(send).onPressed, isNull);
    await t.enterText(find.byType(TextField), 'It broke no rule.');
    await settle(t);
    await tap(t, send);
    expect(find.text('You already have an appeal under review for this.'), findsOneWidget);
    expect(find.text('It broke no rule.'), findsOneWidget);

    app.answers['POST takedowns/t1/appeal'] = (201, {'data': {'id': 'a1'}});
    app.answers['GET takedowns'] = (200, {'data': [removed('t1', 'appealed')]});
    await tap(t, send);
    expect(app.bodies('POST takedowns/t1/appeal').last, {'reason': 'It broke no rule.'});
    expect(find.text('Appeal under review'), findsOneWidget);
    expect(find.text('Appeal this'), findsNothing);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('a request for verification is sent by its kind, then followed', (t) async {
    app.answers['GET verification/status'] = (200, {'status': 'rejected', 'type': 'manual'});
    await open(t, const VerificationPage());
    expect(find.textContaining('Your last request was declined'), findsOneWidget);
    await tap(t, find.text('Verification type'));
    await tap(t, find.text('Peer vouching').last);
    app.answers['GET verification/status'] = (200, {'status': 'pending', 'type': 'peer_vouch', 'vouch_count': 2});
    await tap(t, find.text('Submit application'));
    expect(app.bodies('POST verification/apply'), [{'type': 'peer_vouch'}]);
    expect(find.textContaining('Vouches so far: 2'), findsOneWidget);
    expect(find.text('Submit application'), findsNothing);
    await t.pump(const Duration(seconds: 5));

    app.answers['GET verification/status'] = (200, {'status': 'approved', 'verified_at': '2026-01-01T12:00:00Z'});
    await open(t, const VerificationPage());
    expect(find.text('Verified'), findsOneWidget);
  });

  testWidgets('vouching asks first, and the profile shows who is vouched for', (t) async {
    await open(t, const ProfileScreen(accountId: 'amal'));
    expect(find.byType(VouchBanner), findsNothing);
    await tap(t, find.byTooltip('More'));
    await tap(t, find.text('Vouch for identity'));
    expect(app.bodies('POST verification/vouch/amal'), isEmpty);
    app.answers['GET verification/vouches/amal'] = (200, {
      'count': 1,
      'required': 3,
      'vouches': [{'id': 'v', 'voucher': {'id': 'me', 'handle': 'me'}}],
    });
    await tap(t, find.widgetWithText(FilledButton, 'Vouch for identity'));
    expect(app.bodies('POST verification/vouch/amal'), hasLength(1));
    expect(find.text('1 / 3 vouches'), findsOneWidget);
    expect(find.descendant(of: find.byType(VouchBanner), matching: find.byType(OutlinedButton)), findsNothing, reason: 'already vouched');
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('each notification has its text and opens its page', (t) async {
    AppNotification n(String type) => AppNotification.fromJson({
          'id': type,
          'type': type,
          'read': true,
          'created_at': '2026-01-01T00:00:00Z',
          'actor': {'id': 'mod', 'handle': 'mod'},
          // The server points at the post that is gone.
          if (type == 'moderation_takedown') ...{'target_type': 'post', 'target_id': 'p1'},
        });
    for (final (type, text, page) in [
      ('moderation_takedown', 'A moderator removed something of yours', TakedownsPage),
      ('verification_approved', 'Your account is verified', VerificationPage),
      ('verification_rejected', 'Your verification request was declined', VerificationPage),
    ]) {
      await open(t, Scaffold(body: NotificationRow(n: n(type))));
      await tap(t, find.textContaining(text, findRichText: true));
      expect(find.byType(page), findsOneWidget, reason: type);
    }
  });

  testWidgets('a page shows the look its managers give it', (t) async {
    final page = <String, dynamic>{'id': 'p1', 'handle': 'garden', 'display_name': 'Garden', 'viewer_role': 'admin'};
    app.answers['GET pages/p1'] = (200, page);
    await open(t, PageManageScreen(page: SocialPage.fromJson(page)));
    await tap(t, find.text('Page look'));
    expect(find.text('Remove the logo and cover'), findsNothing);
    app.answers['GET pages/p1'] = (200, {...page, 'branding': {'theme_color': '#0F766E', 'logo_url': null}});
    await tap(t, find.byTooltip('#0F766E'));
    expect(app.bodies('PATCH pages/p1/branding'), [{'theme_color': '#0F766E'}]);

    await tap(t, find.text('Another colour'));
    await t.enterText(find.byType(TextField), 'green');
    await settle(t);
    await tap(t, find.text('Save'));
    expect(app.bodies('PATCH pages/p1/branding'), hasLength(1), reason: 'not a colour');
    await t.pump(const Duration(seconds: 5));

    await open(t, const SocialPageScreen(id: 'p1'));
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Follow')).style?.backgroundColor?.resolve({}), const Color(0xFF0F766E));
  });

  testWidgets('only staff are offered the deleted groups, and restore one after asking', (t) async {
    expect(Capabilities.fromJson({'me': {'permissions': []}}).staff, isFalse);
    expect(Capabilities.fromJson({'me': {'permissions': ['groups.manage']}}).staff, isTrue);
    await open(t, const GroupsScreen());
    expect(find.byTooltip('Deleted groups'), findsNothing);
    app.caps = const Capabilities(staff: true);
    app.answers['GET groups/deleted'] = (200, [{'id': 'g1', 'name': 'Gardeners'}]);
    await open(t, const GroupsScreen());
    await tap(t, find.byTooltip('Deleted groups'));
    expect(find.byType(DeletedScreen), findsOneWidget);
    await tap(t, find.text('Restore'));
    expect(app.bodies('POST groups/g1/restore'), isEmpty);
    app.answers['GET groups/deleted'] = (200, []);
    await tap(t, find.widgetWithText(FilledButton, 'Restore'));
    expect(app.bodies('POST groups/g1/restore'), hasLength(1));
    expect(find.text('Nothing is deleted'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('the new pages fit a narrow screen in Arabic', (t) async {
    app.answers['GET takedowns'] = (200, {'data': [removed('t1', 'active', type: 'account_badge'), removed('t2', 'appealed')]});
    app.answers['GET verification/status'] = (200, {'status': 'none'});
    app.answers['GET pages/deleted'] = (200, [{'id': 'p1', 'handle': 'garden', 'display_name': 'اسم طويل جدًا لصفحة لا يتسع لها سطر واحد في الشاشة'}]);
    for (final page in const [TakedownsPage(), VerificationPage(), DeletedScreen(pages: true)]) {
      await open(t, page, lang: 'ar');
      expect(t.takeException(), isNull, reason: '$page');
    }
    expect(find.text('@garden'), findsOneWidget);
  });
}
