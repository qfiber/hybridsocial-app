import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../core/image_cache.dart';
import '../core/models.dart';
import '../core/open_external.dart';
import '../l10n/strings.dart';

const _types = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp', 'avif': 'image/avif', 'heic': 'image/heic',
  'mp4': 'video/mp4', 'webm': 'video/webm', 'mov': 'video/quicktime', 'm4v': 'video/mp4', 'ogv': 'video/ogg',
  'mp3': 'audio/mpeg', 'ogg': 'audio/ogg', 'oga': 'audio/ogg', 'opus': 'audio/ogg', 'm4a': 'audio/mp4', 'wav': 'audio/wav', 'flac': 'audio/flac',
};

/// The name and type a file is saved under: "image-<id>.png", with the
/// extension its address has (or the usual one for its kind). [id] names it
/// instead of the media's own id, such as the post's.
({String name, String mime}) savedName(Media m, {String? id}) {
  final segs = Uri.tryParse(m.url)?.pathSegments ?? const <String>[];
  final last = segs.isEmpty ? '' : segs.last;
  final dot = last.lastIndexOf('.');
  var ext = dot > 0 ? last.substring(dot + 1).toLowerCase() : '';
  if (!_types.containsKey(ext)) ext = switch (m.type) { 'image' => 'jpg', 'audio' => 'mp3', _ => 'mp4' };
  final kind = switch (m.type) { 'image' => 'image', 'audio' => 'audio', _ => 'video' };
  final clean = (id ?? m.id).replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
  final stem = clean.isEmpty || clean.length > 40 ? '${m.url.hashCode & 0x7fffffff}' : clean;
  return (name: '$kind-$stem.$ext', mime: _types[ext]!);
}

/// Asks where to save [m], then writes it there: a picture from the copy
/// already shown, a video or a sound as it downloads. When that fails it
/// opens in the browser, to be saved from there.
Future<void> saveMedia(BuildContext context, Media m, {String? id}) async {
  final s = S.of(context);
  final messenger = ScaffoldMessenger.of(context);
  void say(String t) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));
  final (:name, :mime) = savedName(m, id: id);
  final url = Uri.parse(m.url);
  final client = http.Client();
  try {
    say(s('downloading'));
    Object? saved; // where it went, or null when the person cancelled
    if (m.type == 'image') {
      final file = await AppImageCache.instance.getSingleFile(m.url).timeout(const Duration(seconds: 60));
      saved = await FilePicker.saveFile(fileName: name, mimeType: mime, bytes: await file.readAsBytes());
    } else {
      final r = await client.send(http.Request('GET', url)).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}', url);
      saved = FilePicker.supportsSaveFileFromStream
          ? await FilePicker.saveFileFromStream(fileName: name, mimeType: mime, data: r.stream.map(Uint8List.fromList))
          : await FilePicker.saveFile(fileName: name, mimeType: mime, bytes: await r.stream.toBytes());
    }
    saved == null ? messenger.hideCurrentSnackBar() : say(s(switch (m.type) { 'image' => 'imageSaved', 'audio' => 'fileSaved', _ => 'downloaded' }));
  } catch (_) {
    say(s(m.type == 'image' || m.type == 'audio' ? 'downloadFallbackFile' : 'downloadFallback'));
    openExternal(url);
  } finally {
    client.close();
  }
}
