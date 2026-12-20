import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/upload.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/ui/forms.dart';

void main() {
  late Directory dir;
  late List<String> asked;
  String? form;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('upload');
    asked = [];
    form = null;
    fitMedia = null;
  });
  tearDown(() {
    fitMedia = null;
    dir.deleteSync(recursive: true);
  });

  const mp4 = [0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D, 0, 0, 0, 0];
  File make(String name, List<int> head, [int size = 64]) => File('${dir.path}/$name')..writeAsBytesSync([...head, ...List.filled(size - head.length, 7)]);

  Api api({int videoMb = 2, http.Response? answer}) => Api('example.social', token: 't', client: MockClient((r) async {
        asked.add(r.url.path);
        if (r.url.path == '/api/v1/auth/me') {
          return http.Response(jsonEncode({'limits': {'video_size_mb': videoMb, 'image_size_mb': 1}}), 200);
        }
        form = latin1.decode(r.bodyBytes);
        return answer ?? http.Response(jsonEncode({'id': 'm1', 'type': 'video', 'url': 'https://example.social/v.mp4'}), 201);
      }));

  test('the kind of a file is told by how it starts, and of a sound by its name', () async {
    List<int> ftyp(String brand) => [0, 0, 0, 24, ...'ftyp$brand'.codeUnits];
    Future<String?> of(String name, List<int> head) => mediaKind(make(name, head));
    expect(await of('a.mp4', mp4), 'video/mp4');
    expect(await of('a', ftyp('qt  ')), 'video/quicktime');
    expect(await of('a.mkv', [0x1A, 0x45, 0xDF, 0xA3]), 'video/webm');
    expect(await of('a.jpg', [0xFF, 0xD8, 0xFF]), 'image/jpeg');
    expect(await of('a.avif', ftyp('avif')), 'image/avif');
    expect(await of('a.heic', ftyp('heic')), 'image/heic');
    expect(await of('a.avi', 'RIFFxxxxAVI '.codeUnits), unknownMedia);
    expect(await of('voice.m4a', ftyp('isom')), isNull);
    expect(await mediaKind(File('${dir.path}/empty')..createSync()), unknownMedia);
  });

  test('a video is sent as a video, telling how far it is', () async {
    final steps = <UploadStep>[];
    final m = await api().uploadMedia(make('clip.mp4', mp4, 900000).path, onProgress: steps.add);
    expect(m.id, 'm1');
    expect(form, contains('content-type: video/mp4'));
    expect(form, contains('filename="clip.mp4"'));
    expect(asked, ['/api/v1/media'], reason: 'a small file needs no limits');
    expect(steps.length, greaterThan(2));
    expect(steps.last.percent, 100);
    expect([for (final s in steps) s.percent], orderedEquals([for (final s in steps) s.percent]..sort()));
  });

  test('a file above the limit is refused before it is sent, saying the limit', () async {
    final a = api();
    final big = make('big.mp4', mp4, 3 << 20);
    Object? error;
    try {
      await a.uploadMedia(big.path);
    } catch (e) {
      error = e;
    }
    expect(asked, ['/api/v1/auth/me']);
    expect(errorText(S(const Locale('ar')), error!), contains('2 ميغابايت'));
    await api(videoMb: 4).uploadMedia(big.path);
    expect(form, isNotNull);
  });

  test('a copy that fits goes instead, and is gone after', () async {
    final copy = make('copy', mp4, 5000);
    int? max;
    fitMedia = (file, {required kind, maxBytes, onPercent, cancel}) async {
      max = maxBytes;
      onPercent!(50);
      return copy;
    };
    final steps = <UploadStep>[];
    await api().uploadMedia(make('holiday.mkv', [0x1A, 0x45, 0xDF, 0xA3], 3 << 20).path, onProgress: steps.add);
    expect(max, 2 << 20);
    expect(form, allOf(contains('filename="holiday.mp4"'), contains('content-type: video/mp4')));
    expect((steps.first.preparing, steps.first.percent), (true, 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(copy.existsSync(), isFalse);
  });

  test('cancelling stops it, and a proxy that refuses the size is told apart', () async {
    final cancel = Completer<void>();
    final stuck = Api('example.social', client: MockClient((_) => Completer<http.Response>().future));
    final sending = stuck.uploadMedia(make('a.mp4', mp4).path, cancel: cancel.future);
    Timer(const Duration(milliseconds: 50), cancel.complete);
    await expectLater(sending, throwsA(isA<http.RequestAbortedException>()));

    await expectLater(api(answer: http.Response('<html>', 413)).uploadMedia(make('b.mp4', mp4).path), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'media.too_large_for_server')));
  });

  test('each step reads well', () {
    final s = S(const Locale('en'));
    expect(uploadText(s, const UploadStep(40, 100, preparing: true)), 'Preparing the file: 40%');
    expect(uploadText(s, const UploadStep(1 << 20, 4 << 20)), 'Uploading: 25% (1.0 of 4.0 MB)');
    expect(uploadText(s, const UploadStep(5, 5)), contains('working on it'));
  });
}
