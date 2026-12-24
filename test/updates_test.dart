import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/updates.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> release(String tag, {bool pre = false, List<String> files = const ['HybridSocial-{v}-amd64.deb'], int size = 1000}) {
  final v = tag.substring(1);
  return {
    'tag_name': tag,
    'prerelease': pre,
    'draft': false,
    'html_url': 'https://github.com/qfiber/hybridsocial-app/releases/tag/$tag',
    'body': 'notes',
    'assets': [
      for (final f in files) {'name': f.replaceAll('{v}', v), 'size': size, 'browser_download_url': 'https://github.com/qfiber/hybridsocial-app/releases/download/$tag/${f.replaceAll('{v}', v)}'},
      {'name': 'SHA256SUMS.txt', 'size': 100, 'browser_download_url': 'https://github.com/qfiber/hybridsocial-app/releases/download/$tag/SHA256SUMS.txt'},
    ],
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('versions are ordered as semantic versioning says', () {
    Version v(String s) => Version.parse(s)!;
    expect(v('0.1.0-beta.10') > v('0.1.0-beta.9'), isTrue);
    expect(v('0.1.0') > v('0.1.0-beta.13'), isTrue);
    expect(v('v1.0.0') > v('0.9.9'), isTrue);
    expect(v('0.1.0-beta.13+17'), v('0.1.0-beta.13'));
    expect(v('0.1.0-alpha.5') > v('0.1.0-beta.1'), isFalse);
    expect(v('1.0.0').stable, isTrue);
    expect(v('1.0.0-beta.1').stable, isFalse);
    expect(Version.parse('latest'), isNull);
  });

  test('the newest version of the kinds asked for, with this copy\'s file', () async {
    final list = [
      release('v0.1.0-beta.15', pre: true),
      release('v0.1.0', files: const []),
      release('v0.1.0-beta.14', pre: true),
      release('v0.1.0-beta.12', pre: true),
    ];
    final u = Updates(current: '0.1.0-beta.13', kind: InstallKind.deb, client: MockClient((_) async => http.Response('', 500)));
    expect((await u.check(releases: list))?.tag, 'v0.1.0-beta.15');
    expect(u.file?.name, 'HybridSocial-0.1.0-beta.15-amd64.deb');
    expect(u.stableSeen, isTrue, reason: 'the stable one has no file for this copy, but it is out');
    await u.setBeta(false);
    expect(await u.check(releases: list), isNull, reason: 'the stable release has no .deb');
    expect(u.step, UpdateStep.upToDate);
    await u.setStable(false);
    expect(await u.check(releases: list), isNull);
    expect(u.step, UpdateStep.idle, reason: 'both off: nothing is asked');
  });

  test('a phone gets the APK for its own processor', () async {
    final list = [release('v0.2.0', files: const ['HybridSocial-{v}-arm64-v8a.apk', 'HybridSocial-{v}-armeabi-v7a.apk', 'HybridSocial-{v}-x86_64.apk'])];
    final u = Updates(current: '0.1.0', kind: InstallKind.apk, abi: () async => 'armeabi-v7a', client: MockClient((_) async => http.Response('', 500)));
    await u.check(releases: list);
    expect(u.file?.name, 'HybridSocial-0.2.0-armeabi-v7a.apk');
  });

  test('tells once that stable versions have begun, only while test ones are on', () async {
    final u = Updates(current: '0.1.0-beta.13', kind: InstallKind.deb, client: MockClient((_) async => http.Response('', 500)));
    await u.load();
    await u.check(releases: [release('v0.1.0-beta.14', pre: true)]);
    expect(await u.shouldTellStable(), isFalse);
    await u.check(releases: [release('v0.1.0')]);
    expect(await u.shouldTellStable(), isTrue);
    await u.toldStable();
    expect(await u.shouldTellStable(), isFalse);
  });

  group('downloads', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('updates'));
    tearDown(() => dir.delete(recursive: true));

    final body = List<int>.generate(1000, (i) => i % 251);
    final sum = sha256.convert(body).toString();

    test('a download that breaks off goes on from where it stopped, and is checked', () async {
      final ranges = <String?>[];
      var calls = 0;
      final client = MockClient.streaming((req, _) async {
        final name = req.url.pathSegments.last;
        if (name == 'SHA256SUMS.txt') return http.StreamedResponse(Stream.value(utf8.encode('$sum  HybridSocial-0.2.0-amd64.deb\n')), 200);
        ranges.add(req.headers['range']);
        calls++;
        if (calls == 1) {
          // Half the file, then the connection drops.
          final c = StreamController<List<int>>();
          c.add(body.sublist(0, 400));
          c.addError(const SocketException('dropped'));
          c.close();
          return http.StreamedResponse(c.stream, 200, contentLength: 1000);
        }
        final from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(req.headers['range']!)![1]!);
        return http.StreamedResponse(Stream.value(body.sublist(from)), 206);
      });
      final u = Updates(current: '0.1.0', kind: InstallKind.deb, client: client, dir: () async => dir);
      await u.check(releases: [release('v0.2.0')]);
      await u.download();
      expect(u.step, UpdateStep.ready, reason: u.error);
      expect(ranges, [null, 'bytes=400-']);
      expect(await File(u.readyPath!).readAsBytes(), body);
      expect(File('${u.readyPath}.part').existsSync(), isFalse);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('what an earlier run left is picked up, and a server that sends it all again starts it over', () async {
      await File('${dir.path}/HybridSocial-0.2.0-amd64.deb.part').writeAsBytes(body.sublist(0, 300));
      String? range;
      final client = MockClient.streaming((req, _) async {
        if (req.url.pathSegments.last == 'SHA256SUMS.txt') return http.StreamedResponse(Stream.value(utf8.encode('$sum *HybridSocial-0.2.0-amd64.deb\n')), 200);
        range = req.headers['range'];
        return http.StreamedResponse(Stream.value(body), 200);
      });
      final u = Updates(current: '0.1.0', kind: InstallKind.deb, client: client, dir: () async => dir);
      await u.check(releases: [release('v0.2.0')]);
      expect(u.got, 300, reason: 'shown as already downloaded');
      await u.download();
      expect(range, 'bytes=300-');
      expect(u.step, UpdateStep.ready, reason: u.error);
      expect(await File(u.readyPath!).readAsBytes(), body);
    });

    test('a file that does not match its checksum is thrown away', () async {
      final client = MockClient.streaming((req, _) async {
        if (req.url.pathSegments.last == 'SHA256SUMS.txt') return http.StreamedResponse(Stream.value(utf8.encode('${'0' * 64}  HybridSocial-0.2.0-amd64.deb\n')), 200);
        return http.StreamedResponse(Stream.value(body), 200);
      });
      final u = Updates(current: '0.1.0', kind: InstallKind.deb, client: client, dir: () async => dir);
      await u.check(releases: [release('v0.2.0')]);
      await u.download();
      expect((u.step, u.error, u.readyPath), (UpdateStep.failed, 'checksum', null));
      expect(dir.listSync(), isEmpty);
    });

    test('only GitHub: a redirect elsewhere is refused', () async {
      final client = MockClient.streaming((req, _) async {
        if (req.url.pathSegments.last == 'SHA256SUMS.txt') return http.StreamedResponse(Stream.value(utf8.encode('$sum  HybridSocial-0.2.0-amd64.deb\n')), 200);
        return http.StreamedResponse(const Stream.empty(), 302, headers: {'location': 'https://evil.example/file.deb'});
      });
      final u = Updates(current: '0.1.0', kind: InstallKind.deb, client: client, dir: () async => dir);
      await u.check(releases: [release('v0.2.0')]);
      await u.download();
      expect((u.step, u.readyPath), (UpdateStep.failed, null));
    });
  });
}
