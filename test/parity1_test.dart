import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/incoming.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/core/notify.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:hybridsocial/ui/media_viewer.dart';
import 'package:hybridsocial/ui/profile_screen.dart';
import 'package:hybridsocial/ui/voice.dart';
import 'package:record/record.dart';
import 'package:hybridsocial/ui/stories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _who(int i) => {'id': 'u$i', 'handle': 'user$i', 'display_name': 'Person $i'};

class _App extends AppState {
  final requests = <Uri>[];
  @override
  Api get api => Api('example.social', token: 't', client: MockClient((r) async {
        requests.add(r.url);
        final p = r.url.path;
        Object body = [];
        if (p.endsWith('/followers')) {
          final from = int.parse(r.url.queryParameters['offset'] ?? '0');
          // 45 followers: a full page of 40, then 5.
          body = [for (var i = from; i < (from + 40).clamp(0, 45); i++) _who(i)];
        } else if (p == '/api/v1/announcements') {
          body = [
            {'id': 'a1', 'content': 'Maintenance tonight'},
            {'id': 'a2', 'content': 'Welcome!'},
          ];
        } else if (p == '/api/v2/search') {
          body = {
            'accounts': [],
            'statuses': [],
            'hashtags': [],
            'groups': [
              {'id': 'g1', 'name': 'Linux users', 'member_count': 12},
            ],
          };
        }
        return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
      }));
}

void main() {
  late _App app;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
  });

  Future<void> open(WidgetTester t, Widget page) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(locale: const Locale('en'), supportedLocales: S.supported, localizationsDelegates: GlobalMaterialLocalizations.delegates, home: page),
    ));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  test('links to profiles: mentions here, and profile pages elsewhere', () {
    String? acct(String url) => acctOfLink(Uri.parse(url), 'example.social');
    expect(acct('/@amal'), 'amal');
    expect(acct('https://example.social/@amal@other.social'), 'amal@other.social');
    expect(acct('https://mastodon.social/@bob'), 'bob@mastodon.social');
    expect(acct('https://pleroma.site/users/bob'), 'bob@pleroma.site');
    expect(acct('https://example.social/explore'), isNull);
    expect(acct('https://example.social/@a/../b'), isNull);
    expect(acct('https://news.site/2026/story'), isNull);
    expect(acct('/@bad%2F..'), isNull);
  });

  test('a notification says where a tap leads, and nothing else is trusted', () {
    final t = Notify.parseTap(Notify.payload('me@example.social', id: 'n1'));
    expect((t!.account, t.id, t.outbox), ('me@example.social', 'n1', false));
    final o = Notify.parseTap(Notify.payload('me@example.social', outbox: true))!;
    expect((o.outbox, o.id), (true, null));
    final p = Notify.parseTap(Notify.payload('x', targetType: 'post', targetId: 'p1'))!;
    expect((p.targetType, p.targetId), ('post', 'p1'));
    final m = Notify.parseTap(Notify.payload('x', type: 'direct_message', targetType: 'conversation', targetId: 'c1'))!;
    expect((m.type, m.targetType, m.targetId), ('direct_message', 'conversation', 'c1'));
    expect(Notify.parseTap('not json'), isNull);
    expect(Notify.parseTap('{"n":"1"}'), isNull);
  });

  test('what another app shares: text, a single link, files', () {
    final s = Shared.fromMap({'subject': 'A title', 'text': 'https://example.social/@amal', 'files': []});
    expect(s.text, 'A title\n\nhttps://example.social/@amal');
    expect(s.onlyLink, isNull); // a title with it: a post to write
    expect(Shared.fromMap({'text': 'https://example.social/@amal'}).onlyLink?.host, 'example.social');
    expect(Shared.fromMap({'text': 'just words'}).onlyLink, isNull);
    final f = Shared.fromMap({'files': ['/a.jpg', 3]});
    expect(f.files, ['/a.jpg']);
    expect(f.isEmpty, isFalse);
    expect(Shared.fromMap({}).isEmpty, isTrue);
  });

  test('search keeps the groups', () async {
    final r = await app.api.search('linux');
    expect(r.groups.single.name, 'Linux users');
    expect(r.groups.single.members, 12);
  });

  testWidgets('followers load page after page', (t) async {
    final a = Account.fromJson({'id': 'amal', 'handle': 'amal', 'display_name': 'Amal', 'followers_count': 45});
    await open(t, ConnectionsScreen(account: a, followers: true));
    expect(find.text('Person 0'), findsOneWidget);
    await t.dragUntilVisible(find.text('Person 44'), find.byType(Scrollable).first, const Offset(0, -400));
    expect(find.text('Person 44'), findsOneWidget);
    final offsets = [for (final u in app.requests) if (u.path.endsWith('/followers')) u.queryParameters['offset']];
    expect(offsets, ['0', '40']);
  });

  testWidgets('announcements show above Home, and a dismissed one stays away', (t) async {
    await open(t, const Scaffold(body: Announcements()));
    expect(find.text('Maintenance tonight'), findsOneWidget);
    await t.tap(find.byTooltip('Dismiss announcement').first);
    await t.pump();
    expect(find.text('Maintenance tonight'), findsNothing);
    expect(find.text('Welcome!'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await open(t, const Scaffold(body: Announcements()));
    expect(find.text('Maintenance tonight'), findsNothing);
    expect(find.text('Welcome!'), findsOneWidget);
  });

  test('the video bar tells the time as a clock', () {
    expect(VideoBar.clock(const Duration(seconds: 7)), '0:07');
    expect(VideoBar.clock(const Duration(minutes: 12, seconds: 34)), '12:34');
    expect(VideoBar.clock(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    expect(VideoBar.clock(const Duration(seconds: -2)), '0:00');
  });

  test('a clean voice message goes through the phone\'s processing for calls', () {
    final clean = CleanVoiceSwitch.config(true), plain = CleanVoiceSwitch.config(false);
    expect((clean.noiseSuppress, clean.echoCancel, clean.autoGain), (true, true, true));
    expect(clean.androidConfig.audioSource, AndroidAudioSource.voiceCommunication);
    expect((plain.noiseSuppress, plain.echoCancel, plain.autoGain), (false, false, false));
    expect(plain.androidConfig.audioSource, AndroidAudioSource.defaultSource);
  });

  testWidgets('sending a voice message at once is off until turned on', (t) async {
    final voice = _QuietApp()..active = app.active;
    expect(voice.sendVoiceAtOnce, isFalse);
    app = voice;
    await open(t, const Scaffold(body: SendVoiceSwitch()));
    expect(find.text('Send voice messages as soon as recording stops'), findsOneWidget);
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await t.tap(find.byType(SwitchListTile));
    await t.pump();
    expect(voice.sendVoiceAtOnce, isTrue);
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
  });
}

/// Keeps the choice in memory: these tests don't load the saved settings.
class _QuietApp extends _App {
  @override
  Future<void> setSendVoiceAtOnce(bool on) async {
    sendVoiceAtOnce = on;
    notifyListeners();
  }
}
