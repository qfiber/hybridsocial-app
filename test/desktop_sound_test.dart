import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/mpv_sound.dart';
import 'package:hybridsocial/core/sound.dart';

import 'sounds.dart';

/// Whether libmpv is on this computer. On GitHub it must be.
bool get _mpv {
  if (Platform.environment['CI'] == 'true') return true;
  for (final name in ['libmpv.so', 'libmpv.so.2', 'libmpv-2.dll']) {
    try {
      DynamicLibrary.open(name);
      return true;
    } catch (_) {}
  }
  return false;
}

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('mpv sound');
    Sound.measure = mpvLevels;
  });
  tearDown(() {
    Sound.measure = null;
    dir.deleteSync(recursive: true);
  });

  test('samples become the mean height of each 20 ms', () {
    final f = File('${dir.path}/x')..writeAsBytesSync([for (var i = 0; i < 160; i++) ...[0xF6, 0xFF], for (var i = 0; i < 160; i++) ...[0x00, 0x80], 1, 2, 3]);
    expect(measurePcm(f), [10, 32767]);
  });

  group('libmpv', skip: _mpv ? null : 'no libmpv here', () {
    test('measures what browsers and the app record, also when asked at once', () async {
      expect(await Future.wait([for (final name in sounds.keys) checkSound(name, dir)]), everyElement(isNull));
      expect(dir.listSync(), isEmpty, reason: 'the samples are gone');
    });

    test('reads no playlist and nothing broken, and goes on after them', () async {
      final sound = File('${dir.path}/sound.mp4')..writeAsBytesSync(sounds['app.m4a']!);
      final list = File('${dir.path}/list')..writeAsStringSync('#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2,\n${sound.path}\n#EXT-X-ENDLIST\n');
      expect(await mpvLevels(list.path), isNull);
      final names = File('${dir.path}/names')..writeAsStringSync('${sound.path}\n');
      expect(await mpvLevels(names.path), isNull);
      final broken = File('${dir.path}/broken.mp4')..writeAsBytesSync(sounds['app.m4a']!.sublist(0, 900));
      expect(await mpvLevels(broken.path) ?? const [], isEmpty);
      expect(await mpvLevels('${dir.path}/none'), isNull);
      expect(await mpvLevels(sound.path), isNotEmpty);
    });
  });
}
