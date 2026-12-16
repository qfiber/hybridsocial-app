import 'dart:io';

import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/secrets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Keyring extends FlutterSecureStoragePlatform {
  final held = <String, String>{};
  String? failure; // the code every call fails with

  void _check() {
    if (failure != null) throw PlatformException(code: failure!, message: 'no');
  }

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async {
    _check();
    return held[key];
  }

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    _check();
    held[key] = value;
  }

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    _check();
    held.remove(key);
  }

  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) async => held.containsKey(key);
  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async => held;
  @override
  Future<void> deleteAll({required Map<String, String> options}) async => held.clear();
}

void main() {
  late Directory dir;
  late _Keyring ring;
  Secrets open() => Secrets(mayLackKeyring: true, folder: () async => dir);
  File kept() => File('${dir.path}/secrets/accounts.json');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('secrets');
    FlutterSecureStoragePlatform.instance = ring = _Keyring();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('with a keyring, nothing is written to disk', () async {
    final s = open();
    await s.write('a', '1');
    expect(ring.held, {'a': '1'});
    expect(await s.inFile, false);
    expect(kept().existsSync(), false);
  });

  test('without one, the file is for its owner only and survives a restart', () async {
    ring.failure = 'Libsecret error';
    await open().write('a', '1');
    final s = open();
    expect(await s.read('a'), '1');
    expect(await s.inFile, true);
    expect(kept().statSync().modeString(), 'rw-------');
    expect(kept().parent.statSync().modeString(), 'rwx------');
    await s.delete('a');
    expect(await open().read('a'), null);
  }, testOn: 'linux');

  test('a keyring that appears later takes over what the file held', () async {
    ring.failure = 'Libsecret error';
    await open().write('a', '1');
    ring.failure = null;
    expect(await open().read('a'), '1');
    expect(ring.held, {'a': '1'});
    expect(kept().existsSync(), false);
  }, testOn: 'linux');

  test('a locked keyring says so, and opens on a second try', () async {
    ring.held['a'] = '1';
    ring.failure = 'KeyringLocked';
    final s = open();
    await expectLater(s.read('a'), throwsA(isA<KeyringLocked>()));
    ring.failure = null;
    expect(await s.read('a'), '1');
  });

  test('a keyring that held the accounts is never replaced by the file', () async {
    await open().write('a', '1');
    ring.failure = 'Libsecret error';
    await expectLater(open().read('a'), throwsA(isA<KeyringLocked>()));
    expect(kept().existsSync(), false);
  });
}
