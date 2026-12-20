import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/outbox.dart';
import 'package:hybridsocial/core/sound.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/voice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'sounds.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('levels are the mean of each part, against the loudest', () {
    expect(Sound.resample([1, 3, 5, 7], 2), [2, 6]);
    expect(Sound.resample([1, 2], 4), [1, 1, 2, 2]);
    expect(Sound.resample([], 2), [0, 0]);
    expect(Sound.squeeze([100, 200, 400]), [.25, .5, 1]);
    expect(Sound.squeeze([1, 2, 3]), [0, 0, 0], reason: 'silence');
    expect(Sound.squeeze(List.filled(5000, 900)), hasLength(120));
  });

  test('a file gets its ending from how it starts', () {
    expect([for (final s in sounds.values) Sound.ending(s)], ['.webm', '.mp4', '.mp4']);
    String of(List<int> b) => Sound.ending(Uint8List.fromList(b));
    expect([of([0xFF, 0xFB, 0x90]), of([0xFF, 0xF1, 0x50]), of('ID3'.codeUnits), of('OggS'.codeUnits)], ['.mp3', '.aac', '.mp3', '.ogg']);
    expect([of([]), of([0xFF]), of('<html>'.codeUnits)], ['', '', '']);
  });

  group('a waveform', () {
    late Directory dir;
    var asked = 0;
    // One folder for all: the app looks it up once.
    setUpAll(() {
      dir = Directory.systemTemp.createTempSync('sound');
      Outbox.openAt(dir);
      for (final name in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_linux']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (_) async => dir.path);
      }
    });
    setUp(() {
      asked = 0;
      Sound.client = () => MockClient((r) async {
            asked++;
            return http.Response.bytes(List.filled(1000, 1), 200);
          });
    });
    tearDown(() => Sound.measure = null);
    tearDownAll(() => dir.deleteSync(recursive: true));

    test('is measured once, kept for the account, and the file is not', () async {
      final files = <String>[];
      Sound.measure = (path) async {
        files.add(path);
        expect(File(path).lengthSync(), 1000);
        return [for (var i = 0; i < 100; i++) i * 100];
      };
      final both = await Future.wait([Sound.of('https://x/1', account: 'a'), Sound.of('https://x/1', account: 'a')]);
      expect((both.first!.length, both.first!.levels.last, asked), (const Duration(seconds: 2), 1.0, 1));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(File(files.single).existsSync(), isFalse);
      expect(Outbox.kept('a', 'sound:https://x/1'), containsPair('ms', 2000));
      Outbox.keep('a', 'sound:https://x/kept', {'ms': 500, 'levels': [0, 50, 100]});
      expect((await Sound.of('https://x/kept', account: 'a'))!.levels, [0, .5, 1]);
      expect(asked, 1);
    });

    test('is left out when the file is too large or cannot be read', () async {
      Sound.measure = (_) async => fail('too large');
      expect(await Sound.of('https://x/2', limit: 999), isNull);
      Sound.measure = (_) async => null;
      expect(await Sound.of('https://x/2'), isNull);
    });
  });

  for (final dir in TextDirection.values) {
    testWidgets('a voice message fits a narrow bubble and gives the part that was tapped (${dir.name})', (t) async {
      double? to;
      await t.pumpWidget(ChangeNotifierProvider(
        create: (_) => AppState(),
        child: MaterialApp(
          home: Directionality(
            textDirection: dir,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(width: 200, child: VoicePlayer(url: 'https://x/3', color: Colors.red)),
              const VoicePlayer(url: 'https://x/4', color: Colors.red, width: null),
              SizedBox(width: 200, child: Waveform(levels: const [0, .5, 1], progress: .5, color: Colors.red, onSeek: (v) => to = v)),
              const SizedBox(width: 200, child: Waveform(levels: [1, 1], color: Colors.red, live: true)),
            ]),
          ),
        ),
      ));
      await t.pump();
      expect(t.takeException(), isNull);
      final box = t.getRect(find.byType(Waveform).at(2));
      await t.tapAt(box.topLeft + Offset(box.width * .75, 10));
      expect(to, closeTo(.75, .01));
    });
  }
}
