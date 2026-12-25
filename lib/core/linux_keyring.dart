import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// A keyring call that failed. [locked]: the keyring is there but closed.
class LinuxKeyringError implements Exception {
  final bool locked;
  final String message;
  const LinuxKeyringError(this.message, {this.locked = false});
  @override
  String toString() => 'LinuxKeyringError: $message';
}

final class _Attribute extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int type;
}

final class _Schema extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int flags;
  @Array(32)
  external Array<_Attribute> attributes;
  @Int32()
  external int reserved;
  external Pointer<Void> reserved1, reserved2, reserved3, reserved4, reserved5, reserved6, reserved7;
}

final class _GError extends Struct {
  @Uint32()
  external int domain;
  @Int32()
  external int code;
  external Pointer<Utf8> message;
}

typedef _HashNew = Pointer<Void> Function(Pointer<Void>, Pointer<Void>);
typedef _HashInsertC = Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>);
typedef _HashInsert = int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>);
typedef _VoidPtrC = Void Function(Pointer<Void>);
typedef _VoidPtr = void Function(Pointer<Void>);
typedef _StoreC = Int32 Function(Pointer<_Schema>, Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, Pointer<Pointer<_GError>>);
typedef _Store = int Function(Pointer<_Schema>, Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, Pointer<Pointer<_GError>>);
typedef _LookupC = Pointer<Utf8> Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<_GError>>);
typedef _ClearC = Int32 Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<_GError>>);
typedef _Clear = int Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<_GError>>);
typedef _QuarkC = Uint32 Function();
typedef _Quark = int Function();

/// The desktop's keyring (Secret Service) through libsecret, one entry per
/// key under a schema of our own.
///
/// It replaces flutter_secure_storage on GNU/Linux. That plugin keeps every
/// key in one entry, rewritten whole on each write after reading it back; its
/// schema name points at freed memory, so a read can come back empty and the
/// next write then wipes the accounts. Here a failed read loses nothing.
class LinuxKeyring {
  LinuxKeyring._(this._secret, this._glib) {
    _schema = calloc<_Schema>();
    _schema.ref.name = 'com.qfiber.hybridsocial.Secret'.toNativeUtf8();
    _schema.ref.flags = 0;
    _schema.ref.attributes[0].name = 'app'.toNativeUtf8();
    _schema.ref.attributes[0].type = 0; // string
    _schema.ref.attributes[1].name = 'key'.toNativeUtf8();
    _schema.ref.attributes[1].type = 0;
    _hashNew = _glib.lookupFunction<_HashNew, _HashNew>('g_hash_table_new');
    _hashInsert = _glib.lookupFunction<_HashInsertC, _HashInsert>('g_hash_table_insert');
    _hashUnref = _glib.lookupFunction<_VoidPtrC, _VoidPtr>('g_hash_table_unref');
    _errorFree = _glib.lookupFunction<_VoidPtrC, _VoidPtr>('g_error_free');
    _strHash = _glib.lookup<Void>('g_str_hash');
    _strEqual = _glib.lookup<Void>('g_str_equal');
    _store = _secret.lookupFunction<_StoreC, _Store>('secret_password_storev_sync');
    _lookup = _secret.lookupFunction<_LookupC, _LookupC>('secret_password_lookupv_sync');
    _clear = _secret.lookupFunction<_ClearC, _Clear>('secret_password_clearv_sync');
    _free = _secret.lookupFunction<_VoidPtrC, _VoidPtr>('secret_password_free');
    _secretQuark = _secret.lookupFunction<_QuarkC, _Quark>('secret_error_get_quark')();
  }

  static LinuxKeyring? _instance;

  /// Throws [LinuxKeyringError] where libsecret is not installed.
  static LinuxKeyring open() {
    final done = _instance;
    if (done != null) return done;
    try {
      return _instance = LinuxKeyring._(DynamicLibrary.open('libsecret-1.so.0'), DynamicLibrary.open('libglib-2.0.so.0'));
    } on ArgumentError catch (e) {
      throw LinuxKeyringError('libsecret: ${e.message}');
    }
  }

  static const app = 'com.qfiber.hybridsocial';

  final DynamicLibrary _secret, _glib;
  late final Pointer<_Schema> _schema;
  late final _HashNew _hashNew;
  late final _HashInsert _hashInsert;
  late final _VoidPtr _hashUnref, _errorFree, _free;
  late final Pointer<Void> _strHash, _strEqual;
  late final _Store _store;
  late final _LookupC _lookup;
  late final _Clear _clear;
  late final int _secretQuark;

  static const _isLocked = 2; // SECRET_ERROR_IS_LOCKED

  T _call<T>(String key, T Function(Pointer<Void> attributes, Pointer<Pointer<_GError>> error) run) {
    final appName = app.toNativeUtf8(), keyName = 'key'.toNativeUtf8(), appAttr = 'app'.toNativeUtf8(), keyValue = key.toNativeUtf8();
    final table = _hashNew(_strHash, _strEqual);
    _hashInsert(table, appAttr, appName);
    _hashInsert(table, keyName, keyValue);
    final error = calloc<Pointer<_GError>>();
    try {
      final result = run(table, error);
      final e = error.value;
      if (e != nullptr) {
        final locked = e.ref.domain == _secretQuark && e.ref.code == _isLocked;
        final message = e.ref.message == nullptr ? 'libsecret error' : e.ref.message.toDartString();
        _errorFree(e.cast());
        throw LinuxKeyringError(message, locked: locked);
      }
      return result;
    } finally {
      _hashUnref(table);
      for (final p in [appName, keyName, appAttr, keyValue]) {
        calloc.free(p);
      }
      calloc.free(error);
    }
  }

  String? read(String key) => _call(key, (attributes, error) {
        final found = _lookup(_schema, attributes, nullptr, error);
        if (found == nullptr) return null;
        final value = found.toDartString();
        _free(found.cast());
        return value;
      });

  void write(String key, String value) => _call(key, (attributes, error) {
        final label = 'HybridSocial: $key'.toNativeUtf8(), secret = value.toNativeUtf8();
        try {
          _store(_schema, attributes, nullptr, label, secret, nullptr, error);
        } finally {
          calloc.free(label);
          calloc.free(secret);
        }
      });

  void delete(String key) => _call(key, (attributes, error) => _clear(_schema, attributes, nullptr, error));
}
