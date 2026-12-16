import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Where cached images and voice recordings go. The temporary directory is
/// private to the app everywhere but on Linux, where it is /tmp, which every
/// user of the computer can read.
Future<Directory> privateTempDir() => _dir ??= _find();

Future<Directory>? _dir;

Future<Directory> _find() async {
  if (!Platform.isLinux) return getTemporaryDirectory();
  final dir = await getApplicationCacheDirectory();
  await dir.create(recursive: true);
  await Process.run('chmod', ['700', dir.path]);
  return dir;
}
