import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/settings_screen.dart';
import 'package:hybridsocial/ui/stories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _story(String id, {bool own = false, String? reaction}) => {
      'id': id,
      'caption': 'caption $id',
      'duration_hours': 24,
      'view_count': 2,
      'published_at': DateTime.now().toUtc().subtract(const Duration(hours: 6)).toIso8601String(),
      'expires_at': DateTime.now().toUtc().add(const Duration(hours: 18)).toIso8601String(),
      'media': {'id': 'm$id', 'content_type': 'image/jpeg', 'url': 'https://example.social/$id.jpg'},
      'is_own': own,
      'user_reaction': reaction,
    };

Map<String, dynamic> _group(String who, List<Map<String, dynamic>> stories, {bool self = false}) => {
      'identity': {'id': who, 'handle': who, 'display_name': who},
      'stories': stories,
      'all_viewed': false,
      'is_self': self,
    };

void main() {
  late List<http.Request> requests;
  late int status;

  Api api() => Api('example.social', token: 't', client: MockClient((r) async {
        requests.add(r);
        if (status != 200) return http.Response('{"error":"story.limit_reached","limit":1}', status);
        if (r.url.path.endsWith('/viewers')) {
          return http.Response(jsonEncode({'viewers': [{'viewed_at': '2026-01-01T00:00:00Z', 'account': {'id': 'v', 'handle': 'vera'}}]}), 200);
        }
        if (r.url.path.endsWith('/stories') && r.method == 'GET') {
          return http.Response.bytes(utf8.encode(jsonEncode({'groups': [
            _group('me', [_story('o1', own: true)], self: true),
            _group('amal', [_story('a1'), _story('a2')]),
            _group('badr', [_story('b1', reaction: '🔥')]),
          ]})), 200);
        }
        return http.Response(r.method == 'GET' ? '[]' : '{}', 200);
      }));

  Iterable<String> sent(String method) => requests.where((r) => r.method == method).map((r) => r.url.path.replaceFirst('/api/v1/stories', ''));

  Future<void> open(WidgetTester t, Widget page, {String lang = 'en', AppState? app}) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final state = app ?? (AppState()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me'));
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        locale: Locale(lang),
        supportedLocales: S.supported,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: page),
      ),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
  }

  /// Lets a picture that can't load in tests run out of time, so it starts.
  Future<void> started(WidgetTester t) async {
    await t.pump(const Duration(seconds: 11));
    await t.pump(const Duration(milliseconds: 16));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
  }

  setUp(() {
    requests = [];
    status = 200;
  });

  final groups = [
    StoryGroup.fromJson(_group('amal', [_story('a1'), _story('a2')])),
    StoryGroup.fromJson(_group('badr', [_story('b1', reaction: '🔥')])),
  ];

  testWidgets('the strip shows the own tile first, then authors, and goes away on an old server', (t) async {
    final store = StoriesStore(api());
    await open(t, StoriesStrip(store: store));
    expect(find.text('Create story'), findsOneWidget);
    await store.load();
    await t.pump();
    // With stories of its own, the own tile says so.
    expect(find.text('Create story'), findsNothing);
    expect(t.getTopLeft(find.text('amal')).dx, greaterThan(t.getTopLeft(find.text('Your story')).dx));
    expect(find.text('badr'), findsOneWidget);
    expect(t.takeException(), isNull);
    status = 500;
    await store.load();
    await t.pump();
    expect(find.text('amal'), findsOneWidget);
    status = 404;
    await store.load();
    await t.pump();
    expect(find.text('Your story'), findsNothing);
    await close(t);
  });

  testWidgets('plays on by itself through every author, counts views, then closes', (t) async {
    await open(t, StoryViewer(api: api(), groups: groups));
    expect(find.text('caption a1'), findsOneWidget);
    await started(t);
    await t.pump(const Duration(seconds: 6));
    await t.pump();
    expect(find.text('caption a2'), findsOneWidget);
    await started(t);
    await t.pump(const Duration(seconds: 6));
    await t.pump();
    expect(find.text('caption b1'), findsOneWidget);
    expect(sent('POST'), ['/a1/view', '/a2/view', '/b1/view']);
    expect(t.takeException(), isNull);
    await close(t);
  });

  for (final (lang, forward) in [('en', 340.0), ('ar', 20.0)]) {
    testWidgets('tapping the sides goes on and back, the way the language reads ($lang)', (t) async {
      await open(t, StoryViewer(api: api(), groups: groups), lang: lang);
      await t.tapAt(Offset(forward, 320));
      await t.pump();
      expect(find.text('caption a2'), findsOneWidget);
      await t.tapAt(Offset(360 - forward, 320));
      await t.pump();
      expect(find.text('caption a1'), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('a finger holds the story, and letting go does not turn it', (t) async {
    await open(t, StoryViewer(api: api(), groups: groups));
    await started(t);
    final g = await t.startGesture(const Offset(340, 320));
    await t.pump(const Duration(seconds: 20));
    expect(find.text('caption a1'), findsOneWidget);
    await g.up(timeStamp: const Duration(seconds: 20));
    await t.pump();
    expect(find.text('caption a1'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pump();
    expect(find.text('caption a2'), findsOneWidget);
    await close(t);
  });

  testWidgets('a reaction is given, and taken back by the same tap', (t) async {
    await open(t, StoryViewer(api: api(), groups: groups, start: 1));
    await t.tap(find.text('😂'));
    await t.pump();
    expect(jsonDecode(requests.last.body), {'emoji': '😂'});
    await t.tap(find.text('😂'));
    await t.pump();
    expect(sent('DELETE'), ['/b1/reactions']);
    await close(t);
  });

  testWidgets('own story: no view counted, viewers listed, delete asks first', (t) async {
    await open(t, StoryViewer(api: api(), groups: [StoryGroup.fromJson(_group('me', [_story('o1', own: true)], self: true))]));
    expect(sent('POST'), isEmpty);
    await t.tap(find.text('Viewers: 2'));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('@vera'), findsOneWidget);
    await t.tapAt(const Offset(180, 20));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.tap(find.byTooltip('Delete story'));
    await t.pump(const Duration(milliseconds: 300));
    expect(sent('DELETE'), isEmpty);
    await t.tap(find.text('Delete'));
    await t.pump(const Duration(milliseconds: 300));
    expect(sent('DELETE'), ['/o1']);
    await close(t);
  });

  test('a new story is sent as on the web', () async {
    await api().createStory(mediaId: 'm', caption: '  hi ', hours: 8);
    expect(jsonDecode(requests.single.body), {'media_id': 'm', 'caption': 'hi', 'duration_hours': 8});
  });

  testWidgets('the composer needs a file, and fits a small phone', (t) async {
    await open(t, StoryComposer(api: api()), lang: 'ar');
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'نشر')).onPressed, isNull);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('settings: every style shows all sections on a small phone, and the choice is kept', (t) async {
    final app = AppState()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    await open(t, const SettingsScreen(), lang: 'ar', app: app);
    final s = S('ar');
    expect(app.settingsStyle, SettingsScreen.styles.first);
    expect(SettingsScreen.styles, ['server', 'list', 'simple', 'colors']);
    for (final style in SettingsScreen.styles) {
      await t.tap(find.text(s('setStyle_$style')));
      await t.pumpAndSettle();
      for (final k in ['accounts', 'settings.nav_blocks', 'about']) {
        await t.scrollUntilVisible(find.text(s(k)), 100, scrollable: find.byType(Scrollable).first);
      }
      expect(t.takeException(), isNull, reason: style);
      expect((await SharedPreferences.getInstance()).getString('settings_style'), style);
      await t.drag(find.byType(CustomScrollView), const Offset(0, 3000));
      await t.pumpAndSettle();
    }
    await close(t);
  });

  testWidgets('appearance: mode and language come first, folded, and only one opens at a time', (t) async {
    await open(t, const AppearancePage(), lang: 'ar');
    final s = S('ar');
    final dark = find.text(s('mode_dark')), english = find.text('English');
    expect(dark, findsNothing);
    expect(english, findsNothing);
    expect(t.getTopLeft(find.text(s('language'))).dy, lessThan(t.getTopLeft(find.text(s('settings.feed_media_title'))).dy));

    await t.tap(find.text(s('themeMode')));
    await t.pumpAndSettle();
    expect(dark, findsOneWidget);
    await t.ensureVisible(find.text(s('language')));
    await t.tap(find.text(s('language')));
    await t.pumpAndSettle();
    expect(english, findsOneWidget);
    expect(dark, findsNothing);
    expect(t.takeException(), isNull);
    await close(t);
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('appearance: no mode\'s name is broken inside a word ($lang)', (t) async {
      await open(t, const AppearancePage(), lang: lang);
      final s = S(lang);
      await t.tap(find.text(s('themeMode')));
      await t.pumpAndSettle();
      final one = t.getSize(find.text(s('mode_light'))).height;
      for (final m in ['mode_system', 'mode_dark']) {
        // The test font is twice as wide as a real one: lines may turn between words only.
        expect(t.getSize(find.text(s(m))).height, lessThanOrEqualTo(one * s(m).split(' ').length));
      }
      expect(t.takeException(), isNull);
      await close(t);
    });
  }
}
