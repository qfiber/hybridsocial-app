import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/media_viewer.dart';
import 'package:hybridsocial/ui/streams_screen.dart';
import 'package:hybridsocial/ui/volume.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Players that only note what they were told, and end when asked.
class _Players extends VideoPlayerPlatform {
  static Size size = const Size(9, 16);
  final urls = <int, String>{};
  final playing = <int>{};
  final volume = <int, double>{};
  final position = <int, Duration>{};
  final _events = <int, StreamController<VideoEvent>>{};

  /// The address of each clip now playing.
  List<String> get on => [for (final id in playing) urls[id]!.split('/').last];
  void end(int id) => _events[id]!.add(VideoEvent(eventType: VideoEventType.completed));

  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions o) async {
    final id = urls.length;
    urls[id] = o.dataSource.uri!;
    position[id] = Duration.zero;
    (_events[id] = StreamController()).add(VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(seconds: 20), size: size));
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int id) => _events[id]!.stream;
  @override
  Future<void> dispose(int id) async => playing.remove(id);
  @override
  Future<void> play(int id) async => playing.add(id);
  @override
  Future<void> pause(int id) async => playing.remove(id);
  @override
  Future<void> setVolume(int id, double v) async => volume[id] = v;
  @override
  Future<void> seekTo(int id, Duration p) async => position[id] = p;
  @override
  Future<Duration> getPosition(int id) async => position[id] = position[id]! + const Duration(milliseconds: 100);
  @override
  Future<void> setLooping(int id, bool v) async {}
  @override
  Future<void> setPlaybackSpeed(int id, double v) async {}
  @override
  Future<void> setMixWithOthers(bool v) async {}
  @override
  Widget buildViewWithOptions(VideoViewOptions o) => const SizedBox.expand();
}

Map<String, dynamic> _clip(int i) => {
      'id': 'p$i',
      'content': 'caption $i',
      'created_at': '2026-01-01T00:00:00Z',
      'visibility': 'public',
      'account': {'id': 'u', 'handle': 'u'},
      'media_attachments': [
        {'id': 'm$i', 'type': i == 2 ? 'image' : 'video', 'url': 'https://example.social/$i.mp4', 'meta': {'original': {'width': 9, 'height': 16}}},
      ],
    };

class _App extends AppState {
  final requests = <http.Request>[];
  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async {
    requests.add(r);
    if (!r.url.path.endsWith('streams')) return http.Response('{}', 200);
    final from = r.url.queryParameters['max_id'] == null ? 0 : 20;
    return http.Response(jsonEncode([for (var i = from; i < (from == 0 ? 20 : 23); i++) _clip(i)]), 200);
  }));
  Iterable<http.Request> to(String end) => requests.where((r) => r.url.path.endsWith(end));
}

void main() {
  late _Players players;
  late _App app;
  late ValueNotifier<bool> shown;

  Future<void> open(WidgetTester t, {bool tab = true}) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    VideoPlayerPlatform.instance = players = _Players();
    app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    shown = ValueNotifier(tab);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        supportedLocales: const [Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: ValueListenableBuilder(valueListenable: shown, builder: (_, on, _) => TickerMode(enabled: on, child: const StreamsView()))),
      ),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
  }

  Future<void> swipe(WidgetTester t) async {
    await t.fling(find.byType(PageView), const Offset(0, -300), 1500);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('nothing loads before the tab is opened; leaving it pauses the clip', (t) async {
    await open(t, tab: false);
    expect(app.requests, isEmpty);
    shown.value = true;
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(app.to('streams').single.url.queryParameters, {'orientation': 'portrait', 'limit': '20'});
    expect(players.on, ['0.mp4']);
    shown.value = false;
    await t.pump();
    expect(players.on, isEmpty);
    shown.value = true;
    await t.pump();
    expect(players.on, ['0.mp4']);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('a swipe moves one clip, plays only that one, and skips posts without a video', (t) async {
    await open(t);
    await swipe(t);
    expect(players.on, ['1.mp4']);
    await swipe(t);
    expect(players.on, ['3.mp4']);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('the mouse wheel turns one clip a notch, also from the margins', (t) async {
    await open(t);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    var at = const Duration(seconds: 1);
    Future<void> notch(double dy) async {
      at += const Duration(seconds: 1);
      await t.sendEventToBinding(mouse.hover(const Offset(180, 320), timeStamp: at));
      // A quick spin: the rest of it is let go.
      for (var i = 0; i < 3; i++) {
        await t.sendEventToBinding(mouse.scroll(Offset(0, dy), timeStamp: at += const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 40));
      }
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 50));
    }

    await notch(53);
    expect(players.on, ['1.mp4']);
    expect(t.getTopLeft(find.byType(PageView)).dy, lessThanOrEqualTo(t.getTopLeft(find.byType(StreamClip).first).dy));
    await notch(120);
    expect(players.on, ['3.mp4']);
    await notch(-53);
    expect(players.on, ['1.mp4']);
    await close(t);
  });

  testWidgets('a wide clip turns the screen, with the same player, and back', (t) async {
    final calls = <List>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'SystemChrome.setPreferredOrientations') calls.add(c.arguments as List);
      return null;
    });
    await open(t);
    expect(find.byIcon(Icons.screen_rotation), findsNothing, reason: 'a tall clip');
    await close(t);
    _Players.size = const Size(16, 9);
    addTearDown(() => _Players.size = const Size(9, 16));
    await open(t);
    await t.tap(find.byIcon(Icons.screen_rotation));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(calls.last, ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
    expect(players.urls, hasLength(1));
    expect(players.on, ['0.mp4'], reason: 'plays on');
    await t.tap(find.byIcon(Icons.stay_current_portrait));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(calls.last, ['DeviceOrientation.portraitUp']);
    expect(players.on, ['0.mp4']);
    await t.pump(const Duration(seconds: 3));
    expect(calls.last, isEmpty);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('a view is sent at the start, at the end, and marked as a replay after that', (t) async {
    await open(t);
    await t.pump(const Duration(milliseconds: 600));
    List<Map> sent() => [for (final r in app.to('view')) jsonDecode(r.body) as Map];
    expect(sent().single, {'watch_duration': 0, 'total_duration': 20, 'completed': false, 'replayed': false, 'source': 'streams_feed'});
    players.end(0);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    expect(sent(), hasLength(2));
    expect((sent().last['completed'], sent().last['replayed']), (true, false));

    await t.tapAt(const Offset(180, 320));
    await t.pump(const Duration(milliseconds: 600));
    expect(players.on, ['0.mp4']);
    players.end(0);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    expect((sent().last['completed'], sent().last['replayed']), (true, true));
    await close(t);
  });

  bool bare(WidgetTester t) => t.widget<AnimatedOpacity>(find.descendant(of: find.byType(StreamClip).first, matching: find.byType(AnimatedOpacity)).first).opacity == 0;

  testWidgets('what lies over a playing clip hides after 3 seconds; a touch or the mouse brings it back', (t) async {
    await open(t);
    await t.pump(const Duration(milliseconds: 200));
    expect(bare(t), isFalse);
    // The time is one of them, without a touch on the ring.
    expect(find.descendant(of: find.byType(AnimatedOpacity).first, matching: find.textContaining('/ 0:20')), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(milliseconds: 300));
    expect(bare(t), isTrue);
    // Hidden buttons can't be hit, and the first tap doesn't pause.
    await t.tapAt(t.getCenter(find.bySemanticsLabel('Unmute')));
    await t.pump(const Duration(milliseconds: 300));
    expect((bare(t), players.volume[0]), (false, 0));
    expect(players.on, ['0.mp4']);
    await t.pump(const Duration(seconds: 4));
    expect(bare(t), isTrue);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(180, 300));
    await mouse.moveTo(const Offset(180, 330));
    await t.pump();
    expect(bare(t), isFalse);
    await mouse.removePointer();
    // Paused, it stays.
    await t.tapAt(const Offset(180, 320));
    await t.pump(const Duration(milliseconds: 600));
    expect(players.on, isEmpty);
    await t.pump(const Duration(seconds: 5));
    expect(bare(t), isFalse);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('what is hidden stays hidden from one clip to the next, until a tap', (t) async {
    await open(t);
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(seconds: 4));
    expect(bare(t), isTrue);
    await swipe(t);
    expect(players.on, ['1.mp4']);
    expect(bare(t), isTrue);
    await t.tapAt(const Offset(180, 320));
    await t.pump(const Duration(milliseconds: 300));
    expect(bare(t), isFalse);
    expect(players.on, ['1.mp4']);
    await t.tap(find.byTooltip('Moving on to the next clip by itself: off').first);
    await t.pump(const Duration(seconds: 4));
    await t.pump();
    expect(bare(t), isTrue);
    players.end(1);
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 80));
      expect(bare(t), isTrue);
    }
    expect(players.on, ['3.mp4']);
    // At an end it doesn't move on from, the buttons are back for good.
    showModalBottomSheet<void>(context: t.element(find.byType(StreamsView)), useRootNavigator: true, builder: (_) => const Text('sheet'));
    await t.pump(const Duration(milliseconds: 800));
    players.end(2);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(seconds: 5));
    expect(bare(t), isFalse);
    expect(t.takeException(), isNull);
    await close(t);
  });

  Finder slider() => find.descendant(of: find.byType(VolumePanel), matching: find.byType(Slider));

  testWidgets('holding a clip, or the right mouse button, opens its volume, kept for the next', (t) async {
    addTearDown(() => MediaVolume.level.value = 1);
    await open(t);
    await t.longPressAt(const Offset(180, 320));
    await t.pump();
    expect(slider(), findsOneWidget);
    expect(t.getSize(find.byType(VolumePanel)).height, lessThan(80));
    expect(players.on, ['0.mp4']);
    await t.tap(slider());
    await t.pump();
    expect(players.volume[0], closeTo(.5, .02));
    expect((await SharedPreferences.getInstance()).getBool('streams_muted'), false);
    expect((await SharedPreferences.getInstance()).getDouble('media_volume'), closeTo(.5, .02));
    await t.tapAt(const Offset(180, 480)); // beside it: closes, and doesn't pause
    await t.pump(const Duration(milliseconds: 100));
    expect(slider(), findsNothing);
    expect(players.on, ['0.mp4']);
    await swipe(t);
    expect(players.volume[1], closeTo(.5, .02));
    await t.tapAt(const Offset(180, 320), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(slider(), findsOneWidget);
    expect(players.on, ['1.mp4']);
    await t.pump(const Duration(seconds: 4));
    await t.pump();
    expect(slider(), findsNothing);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets("a post's video has the same", (t) async {
    addTearDown(() => MediaVolume.level.value = 1);
    await open(t);
    await close(t);
    VideoPlayerPlatform.instance = players = _Players();
    MediaVolume.level.value = .8;
    await t.pumpWidget(const MaterialApp(
      supportedLocales: [Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: Player(url: 'https://example.social/a.mp4')),
    ));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(players.on, ['a.mp4']);
    expect(players.volume[0], .8);
    await t.longPressAt(const Offset(180, 320));
    await t.pump();
    await t.tap(slider());
    await t.pump();
    expect(players.volume[0], closeTo(.5, .02));
    expect(players.on, ['a.mp4']);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('a finger on the clip or an open search keeps it all there', (t) async {
    await open(t);
    final g = await t.startGesture(t.getTopLeft(find.byType(StreamClip)) + const Offset(64, 40));
    await t.pump(const Duration(seconds: 5));
    expect(bare(t), isFalse);
    await g.up();
    await t.tap(find.byTooltip('Search streams').first);
    await t.pump(const Duration(seconds: 5));
    expect(bare(t), isFalse);
    await t.tap(find.byTooltip('Close search'));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(seconds: 4));
    expect(bare(t), isTrue);
    await close(t);
  });

  testWidgets('moving on to the next clip is off until chosen, and remembered', (t) async {
    Future<void> end(int id) async {
      players.end(id);
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 80));
      }
    }

    await open(t);
    await end(0);
    expect(players.urls, hasLength(1), reason: 'off at first');
    await t.tap(find.byTooltip('Moving on to the next clip by itself: off').first);
    await t.pump();
    expect((await SharedPreferences.getInstance()).getBool('streams_advance'), true);
    await t.tapAt(const Offset(180, 320)); // again from the start
    await t.pump(const Duration(milliseconds: 600));
    await end(0);
    expect(players.on, ['1.mp4']);
    // Not from under the comments.
    showModalBottomSheet<void>(context: t.element(find.byType(StreamsView)), useRootNavigator: true, builder: (_) => const Text('sheet'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    await end(1);
    expect(players.urls, hasLength(2));
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('starts muted; sound is one choice for all clips', (t) async {
    await open(t);
    expect(players.volume[0], 0);
    await t.tap(find.bySemanticsLabel('Unmute'));
    await t.pump();
    expect(players.volume[0], 1);
    await swipe(t);
    expect(players.volume[1], 1);
    expect((await SharedPreferences.getInstance()).getBool('streams_muted'), false);
    await close(t);
  });

  testWidgets('dragging the ring seeks and does not turn the page', (t) async {
    await open(t);
    // Centre of the ring: 12 px inside the frame, 28 to its middle.
    final box = t.getTopLeft(find.byType(StreamClip));
    final c = box + const Offset(40, 40);
    final g = await t.startGesture(c + const Offset(24, 0)); // 3 o'clock
    expect(players.position[0]!.inSeconds, 5);
    await g.moveTo(c + const Offset(0, 24)); // 6 o'clock
    await g.moveTo(c + const Offset(0, 200));
    await t.pump();
    expect(players.position[0]!.inSeconds, 10);
    expect(t.getTopLeft(find.byType(StreamClip).first), box);
    await g.up();
    await close(t);
  });

  testWidgets('filters go to the server as on the web', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Vertical only (9:16)'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byTooltip('Fediverse videos off').first);
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byTooltip('Sort clips by').first);
    await t.pump();
    await t.tap(find.text('Newest'));
    await t.pump(const Duration(milliseconds: 100));
    expect(app.to('streams').last.url.queryParameters, {'orientation': 'all', 'include_federated': 'true', 'sort': 'newest', 'limit': '20'});
    await t.tap(find.byTooltip('Search streams').first);
    await t.pump();
    await t.enterText(find.byType(TextField), '#غزة');
    await t.pump(const Duration(milliseconds: 400));
    expect(app.to('streams').last.url.queryParameters['q'], '#غزة');
    expect(t.takeException(), isNull);
    await close(t);
  });

  test('the handle stops at 12 o’clock instead of going round', () {
    expect(dialProgress(.9, .1), 1);
    expect(dialProgress(1, .3), 1);
    expect(dialProgress(1, .8), .8);
    expect(dialProgress(.1, .9), 0);
    expect(dialProgress(.4, .6), .6);
  });

  test('autoplay is on unless the account turned it off', () {
    expect(Capabilities.fromJson({}).autoplay, true);
    expect(Capabilities.fromJson({'me': {'preferences': {'auto_play_media': false}}}).autoplay, false);
  });
}
