import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'private_dir.dart';

/// How far an upload is: first the file may be made ready ([preparing], in
/// percent), then it is sent (in bytes). All sent, the server works on it.
class UploadStep {
  final bool preparing;
  final int done, total;
  const UploadStep(this.done, this.total, {this.preparing = false});

  int get percent => total <= 0 ? 0 : (done * 100 ~/ total).clamp(0, 100);
}

/// What kind of file this is, from how it starts. The server needs to be told:
/// it holds a file without a kind to the limit for pictures. Null for sound,
/// which it knows by the name; [unknownMedia] when it could be anything.
Future<String?> mediaKind(File file) async {
  final name = file.path.toLowerCase();
  if (RegExp(r'\.(mp3|wav|ogg|oga|opus|flac|aac|m4a|weba)$').hasMatch(name)) return null;
  final f = await file.open();
  final Uint8List b;
  try {
    b = await f.read(16);
  } finally {
    await f.close();
  }
  bool at(int i, List<int> mark) => b.length >= i + mark.length && listEquals(b.sublist(i, i + mark.length), mark);
  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (at(0, 'GIF8'.codeUnits)) return 'image/gif';
  if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return 'image/webp';
  if (at(0, const [0x1A, 0x45, 0xDF, 0xA3])) return 'video/webm';
  if (!at(4, 'ftyp'.codeUnits) || b.length < 12) return unknownMedia;
  return switch (String.fromCharCodes(b.sublist(8, 12))) {
    'avif' || 'avis' => 'image/avif',
    'heic' || 'heix' || 'mif1' || 'msf1' => 'image/heic',
    'M4A ' => null,
    'qt  ' => 'video/quicktime',
    _ => 'video/mp4',
  };
}

const unknownMedia = 'application/octet-stream';

/// Makes a smaller copy of a file above [maxBytes], and an MP4 (H.264 and AAC)
/// of a video in a format that browsers don't all play. Null when the file is
/// fine as it is or nothing can be done; the caller deletes the copy.
///
/// shortcut: only Android; elsewhere files go as they are, or are refused when
/// too large. iOS and macOS have AVAssetExportSession for this.
Future<File?> Function(File file, {required String kind, int? maxBytes, void Function(int percent)? onPercent, Future<void>? cancel})? fitMedia =
    !kIsWeb && Platform.isAndroid ? _fitOnAndroid : null;

const _channel = MethodChannel('hybridsocial/media');
final _percents = <int, void Function(int)>{};
var _jobs = 0;

Future<File?> _fitOnAndroid(File file, {required String kind, int? maxBytes, void Function(int)? onPercent, Future<void>? cancel}) async {
  final image = kind.startsWith('image/');
  final tooBig = maxBytes != null && await file.length() > maxBytes;
  if (image && (kind == 'image/gif' || !tooBig && kind != 'image/heic')) return null;
  final id = DateTime.now().microsecondsSinceEpoch + _jobs++;
  final out = File('${(await privateTempDir()).path}/upload-$id');
  if (onPercent != null) _percents[id] = onPercent;
  _channel.setMethodCallHandler((call) async {
    final a = call.arguments as Map;
    _percents[a['id']]?.call(a['percent'] as int);
  });
  var running = true;
  cancel?.whenComplete(() {
    if (running) _channel.invokeMethod('cancel', {'id': id}).ignore();
  }).ignore();
  File? ready;
  try {
    final ok = await _channel.invokeMethod<bool>('fit', {'id': id, 'path': file.path, 'out': out.path, 'image': image, 'maxBytes': maxBytes});
    if (ok == true) ready = out;
  } on MissingPluginException {
    // Sending in the background: there is no activity to ask.
  } on PlatformException catch (e) {
    debugPrint('fit: $e');
  } finally {
    running = false;
    _percents.remove(id);
    if (ready == null && out.existsSync()) out.deleteSync();
  }
  return ready;
}

/// A picture from near the start of a video on this device; null where the system
/// gives none (only Android is asked).
Future<Uint8List?> videoFrame(String path) async {
  if (kIsWeb || !Platform.isAndroid) return null;
  try {
    return await _channel.invokeMethod<Uint8List>('frame', {'path': path});
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// A form with a file that tells how much of it has been handed over, and can be
/// stopped.
class UploadRequest extends http.MultipartRequest with http.Abortable {
  final void Function(int sent, int total) onSent;
  @override
  final Future<void>? abortTrigger;
  UploadRequest(Uri url, {required this.onSent, this.abortTrigger}) : super('POST', url);

  @override
  http.ByteStream finalize() {
    final total = contentLength;
    var sent = 0;
    return http.ByteStream(super.finalize().map((part) {
      sent += part.length;
      onSent(sent, total);
      return part;
    }));
  }
}
