import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// How loud each 20 ms of a sound is, on Linux and Windows: the libmpv that
/// plays videos there writes the sound out as plain samples, which are then
/// measured. Null when it can't read the file.
///
/// One at a time: a conversation can hold many voice messages.
Future<List<int>?> mpvLevels(String path) => _last = _last.then((_) => Isolate.run(() => _levels(path))).catchError((_) => null);

Future<List<int>?> _last = Future.value();

/// Samples a second, and how many of them make 20 ms.
const _rate = 8000, _step = _rate ~/ 50;

/// The names media_kit looks for, so both use the same one.
DynamicLibrary _open() {
  final names = [?Platform.environment['LIBMPV_LIBRARY_PATH'], if (Platform.isWindows) ...['libmpv-2.dll', 'mpv-2.dll'] else ...['libmpv.so', 'libmpv.so.2', 'libmpv.so.1']];
  for (final name in names) {
    try {
      return DynamicLibrary.open(name);
    } on ArgumentError {
      continue;
    }
  }
  throw UnsupportedError('no libmpv');
}

final class _Event extends Struct {
  @Int32()
  external int id;
  @Int32()
  external int error;
  @Uint64()
  external int reply;
  external Pointer<Int32> data;
}

List<int>? _levels(String path) {
  final lib = _open();
  final create = lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('mpv_create');
  final setOption = lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>), int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)>('mpv_set_option_string');
  final initialize = lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('mpv_initialize');
  final command = lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Pointer<Utf8>>), int Function(Pointer<Void>, Pointer<Pointer<Utf8>>)>('mpv_command');
  final waitEvent = lib.lookupFunction<Pointer<_Event> Function(Pointer<Void>, Double), Pointer<_Event> Function(Pointer<Void>, double)>('mpv_wait_event');
  final destroy = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('mpv_terminate_destroy');

  // The sound comes from someone's post. Only these kinds of file are read, so
  // that a playlist can't make mpv open other files or addresses.
  const kinds = 'matroska,mov,ogg,mp3,wav,flac,aac';
  final samples = File('$path.pcm');
  final options = {
    'config': 'no',
    'load-scripts': 'no',
    'ytdl': 'no',
    'terminal': 'no',
    'access-references': 'no',
    'demuxer': 'lavf',
    'demuxer-lavf-o': 'protocol_whitelist=file,format_whitelist=%${kinds.length}%$kinds',
    'vid': 'no',
    'sid': 'no',
    'ao': 'pcm',
    'ao-pcm-file': samples.path,
    'ao-pcm-waveheader': 'no',
    'audio-format': 's16',
    'audio-samplerate': '$_rate',
    'audio-channels': 'mono',
    'length': '1800', // half an hour is plenty
  };
  return using((memory) {
    final mpv = create();
    if (mpv == nullptr) return null;
    var done = false;
    try {
      // "ytdl" is missing where mpv is built without scripts.
      for (final o in options.entries) {
        if (setOption(mpv, o.key.toNativeUtf8(allocator: memory), o.value.toNativeUtf8(allocator: memory)) < 0 && o.key != 'ytdl') throw UnsupportedError(o.key);
      }
      if (initialize(mpv) < 0) return null;
      final words = memory<Pointer<Utf8>>(3);
      words[0] = 'loadfile'.toNativeUtf8(allocator: memory);
      words[1] = path.toNativeUtf8(allocator: memory);
      words[2] = nullptr;
      if (command(mpv, words) < 0) return null;
      final clock = Stopwatch()..start();
      while (!done && clock.elapsed < const Duration(minutes: 1)) {
        final e = waitEvent(mpv, 1).ref;
        if (e.id == 1) return null; // shut down
        if (e.id != 7) continue;
        if (e.data.value != 0) return null; // it ended, and not at its end
        done = true;
      }
    } finally {
      destroy(mpv); // writes out what is left
      if (!done && samples.existsSync()) samples.deleteSync();
    }
    if (!done || !samples.existsSync()) return null;
    try {
      return measurePcm(samples);
    } finally {
      samples.deleteSync();
    }
  });
}

/// The mean height, 0 to 32767, of each 20 ms of 16-bit samples.
List<int> measurePcm(File file) {
  final bytes = file.readAsBytesSync();
  final heights = bytes.buffer.asInt16List(bytes.offsetInBytes, bytes.length ~/ 2);
  return [
    for (var i = 0; i + _step <= heights.length; i += _step)
      () {
        var sum = 0;
        for (var k = i; k < i + _step; k++) {
          sum += heights[k].abs();
        }
        return (sum ~/ _step).clamp(0, 32767);
      }(),
  ];
}
