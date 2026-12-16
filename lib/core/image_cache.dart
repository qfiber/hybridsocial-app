import 'dart:io';

import 'package:file/file.dart' as f;
import 'package:file/local.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

import 'private_dir.dart';

/// The one cache for avatars, headers and post media.
///
/// Limits, whichever is reached first:
///  * age: a file not fetched for 7 days is stale and dropped;
///  * size: past 500 MB the least recently used files are deleted.
///
/// flutter_cache_manager only knows a file count, so the size limit is
/// enforced by [trim], run at start-up (files live in [privateTempDir]); a deleted file is simply fetched
/// again when shown (the cache checks that the file still exists).
class AppImageCache {
  static const key = 'hsImageCache';
  static const maxAge = Duration(days: 7);
  static const maxBytes = 500 * 1024 * 1024;

  static final CacheManager instance = CacheManager(
    Config(
      key,
      stalePeriod: maxAge,
      // A ceiling far above what 500 MB holds; the size rule acts first.
      maxNrOfCacheObjects: 20000,
      fileSystem: _PrivateFiles(),
    ),
  );

  /// Deletes files older than [maxAge], then the oldest ones until the
  /// cache is under [maxBytes]. Safe to call any time; errors are ignored.
  static Future<void> trim() async {
    try {
      // Earlier versions kept it in /tmp on Linux.
      final old = Directory('${(await getTemporaryDirectory()).path}/$key');
      if (Platform.isLinux && await old.exists()) await old.delete(recursive: true);
      final dir = Directory('${(await privateTempDir()).path}/$key');
      if (!await dir.exists()) return;
      final files = <(File, FileStat)>[];
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) files.add((e, await e.stat()));
      }
      final now = DateTime.now();
      var total = 0;
      final keep = <(File, FileStat)>[];
      for (final f in files) {
        if (now.difference(f.$2.modified) > maxAge) {
          await _delete(f.$1);
        } else {
          keep.add(f);
          total += f.$2.size;
        }
      }
      if (total <= maxBytes) return;
      // Oldest first: modified is when the file was (re)downloaded,
      // accessed when it was last read where the filesystem records it.
      DateTime used(FileStat s) => s.accessed.isAfter(s.modified) ? s.accessed : s.modified;
      keep.sort((a, b) => used(a.$2).compareTo(used(b.$2)));
      for (final f in keep) {
        if (total <= maxBytes) break;
        await _delete(f.$1);
        total -= f.$2.size;
      }
    } catch (e) {
      debugPrint('image cache trim: $e');
    }
  }

  /// Signing out: what this account looked at must not stay on the device.
  static Future<void> clear() async {
    try {
      await instance.emptyCache();
    } catch (e) {
      debugPrint('image cache clear: $e');
    }
  }

  static Future<void> _delete(File f) async {
    try {
      await f.delete();
    } catch (_) {}
  }
}

class _PrivateFiles implements FileSystem {
  @override
  Future<f.File> createFile(String name) async {
    final dir = const LocalFileSystem().directory('${(await privateTempDir()).path}/${AppImageCache.key}');
    await dir.create(recursive: true);
    return dir.childFile(name);
  }
}
