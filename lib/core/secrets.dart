import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'linux_keyring.dart';

/// The computer's keyring is there but would not open: the user closed the
/// password prompt, or it stopped answering. What it holds is not lost.
class KeyringLocked implements Exception {
  const KeyringLocked();
}

/// Tokens, in the platform's keychain.
///
/// Linux may have no keyring at all (a bare window manager). There they go in
/// a file that only the user's own account can read, and move to the keyring
/// once there is one. A keyring that has held our data before is never
/// replaced by the file: that would look like being signed out.
class Secrets {
  Secrets({bool? mayLackKeyring, Future<Directory> Function()? folder, bool? ownLinuxKeyring})
      : _mayLackKeyring = mayLackKeyring ?? (!kIsWeb && Platform.isLinux),
        _folder = folder ?? getApplicationSupportDirectory,
        // Tests talk to the plugin's stand-in, not the computer's keyring.
        _keyring = (ownLinuxKeyring ?? (!kIsWeb && Platform.isLinux && !Platform.environment.containsKey('FLUTTER_TEST'))) ? _Libsecret() : const _Plugin();

  static final instance = Secrets();
  static const _usedKey = 'keyring_used';

  final _Store _keyring;
  final bool _mayLackKeyring;
  final Future<Directory> Function() _folder;

  Future<void>? _opening;

  /// What the file holds, when there is no keyring; null when there is one.
  Map<String, String>? _file;

  /// Whether tokens are in a file, for want of a keyring.
  Future<bool> get inFile async {
    await _open();
    return _file != null;
  }

  Future<String?> read(String key) async {
    await _open();
    final f = _file;
    return f != null ? f[key] : _guard(() => _keyring.read(key: key));
  }

  Future<void> write(String key, String value) async {
    await _open();
    if (_file == null) {
      try {
        await _guard(() => _keyring.write(key: key, value: value));
        return await _markUsed();
      } on PlatformException {
        // It reads (nothing) but can't store: as good as no keyring.
        if (!_mayLackKeyring || await _used()) rethrow;
        _file = {};
      }
    }
    _file![key] = value;
    await _save();
  }

  Future<void> delete(String key) async {
    await _open();
    final f = _file;
    if (f == null) return _guard(() => _keyring.delete(key: key));
    if (f.remove(key) != null) await _save();
  }

  Future<void> _open() async {
    if (!_mayLackKeyring) return;
    try {
      await (_opening ??= _choose());
    } catch (_) {
      _opening = null; // ask again next time
      rethrow;
    }
  }

  Future<void> _choose() async {
    final kept = await _load();
    try {
      await _keyring.read(key: _usedKey);
      await _keyring.moveFromPlugin();
      for (final e in kept.entries) {
        if (await _keyring.read(key: e.key) == null) await _keyring.write(key: e.key, value: e.value);
      }
      if (kept.isNotEmpty) {
        await _markUsed();
        await (await _path()).delete();
      }
      _file = null;
    } on PlatformException catch (e) {
      if (e.code == 'KeyringLocked' || await _used()) throw const KeyringLocked();
      debugPrint('no keyring: ${e.message}');
      _file = kept;
    }
  }

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on PlatformException catch (e) {
      if (e.code == 'KeyringLocked') throw const KeyringLocked();
      rethrow;
    }
  }

  Future<bool> _used() async => (await SharedPreferences.getInstance()).getBool(_usedKey) ?? false;

  Future<void> _markUsed() async {
    if (_mayLackKeyring && !await _used()) await (await SharedPreferences.getInstance()).setBool(_usedKey, true);
  }

  Future<File> _path() async => File('${(await _folder()).path}/secrets/accounts.json');

  Future<Map<String, String>> _load() async {
    try {
      return (jsonDecode(await (await _path()).readAsString()) as Map).cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  Future<void> _save() async {
    final f = await _path();
    // Closed to others before anything is written in it.
    await f.parent.create(recursive: true);
    final r = await Process.run('chmod', ['700', f.parent.path]);
    if (r.exitCode != 0) throw FileSystemException('chmod: ${r.stderr}', f.parent.path);
    // Replaced in one step: a crash midway must not lose the accounts.
    final tmp = File('${f.path}.new');
    await tmp.writeAsString(jsonEncode(_file), flush: true);
    await Process.run('chmod', ['600', tmp.path]);
    await tmp.rename(f.path);
  }
}

abstract class _Store {
  const _Store();
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
  Future<void> delete({required String key});

  /// Brings over what an earlier version left in the plugin's entry.
  Future<void> moveFromPlugin() async {}
}

class _Plugin extends _Store {
  const _Plugin();
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions());
  @override
  Future<String?> read({required String key}) => _storage.read(key: key);
  @override
  Future<void> write({required String key, required String value}) => _storage.write(key: key, value: value);
  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

/// GNU/Linux: one keyring entry per key ([LinuxKeyring]). Its failures come
/// out as the plugin's would, so [Secrets] treats both alike.
class _Libsecret extends _Store {
  static const _moved = 'moved_from_plugin';

  Future<T> _run<T>(T Function(LinuxKeyring k) call) async {
    try {
      return call(LinuxKeyring.open());
    } on LinuxKeyringError catch (e) {
      throw PlatformException(code: e.locked ? 'KeyringLocked' : 'Libsecret error', message: e.message);
    }
  }

  @override
  Future<String?> read({required String key}) => _run((k) => k.read(key));
  @override
  Future<void> write({required String key, required String value}) => _run((k) => k.write(key, value));
  @override
  Future<void> delete({required String key}) => _run((k) => k.delete(key));

  @override
  Future<void> moveFromPlugin() async {
    if (await read(key: _moved) != null) return;
    try {
      final old = await const FlutterSecureStorage().readAll();
      for (final e in old.entries) {
        if (await read(key: e.key) == null) await write(key: e.key, value: e.value);
      }
    } on PlatformException catch (e) {
      debugPrint('nothing moved from the old keyring entry: ${e.message}');
    }
    await write(key: _moved, value: '1');
  }
}
