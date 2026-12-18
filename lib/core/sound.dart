import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'api.dart' show appUserAgent;
import 'outbox.dart';
import 'private_dir.dart';

/// How loud a sound is from start to end, for drawing its waveform: measured
/// from the sound itself, as on the website. The server doesn't send it.
class Sound {
  /// 0 to 1, where 1 is the loudest part.
  final List<double> levels;
  final Duration length;
  const Sound(this.levels, this.length);

  static const _points = 120;

  /// What a file may weigh to be fetched only for its waveform, and when the
  /// listener asked to play it.
  static const unasked = 3 << 20, asked = 20 << 20;

  static const _channel = MethodChannel('hybridsocial/sound');

  /// Whether the phone can take the noise out of a recording as it is made.
  static final Future<bool> canReduceNoise =
      _channel.invokeMethod<bool>('canReduceNoise').then((v) => v ?? false, onError: (_) => false);
  static final _known = <String, Sound>{};
  static final _coming = <(String, int), Future<Sound?>>{};

  /// shortcut: only Android measures; elsewhere the waveform stays a plain
  /// line. Add a decoder there when those apps need it.
  @visibleForTesting
  static Future<List<int>?> Function(String path)? measure =
      !kIsWeb && Platform.isAndroid ? (path) => _channel.invokeListMethod<int>('levels', {'path': path}) : null;

  @visibleForTesting
  static http.Client Function() client = http.Client.new;

  /// The sound at [url], or null when it can't be measured. Once measured it is
  /// remembered with [account]'s other copies, without the file.
  static Future<Sound?> of(String url, {String? account, int limit = unasked}) async {
    final known = _known[url];
    if (known != null || measure == null) return known;
    final kept = account == null ? null : Outbox.kept(account, 'sound:$url');
    if (kept case {'ms': final int ms, 'levels': final List levels}) {
      return _known[url] = Sound([for (final l in levels) (l as num) / 100], Duration(milliseconds: ms));
    }
    final s = await (_coming[(url, limit)] ??= _load(url, limit).whenComplete(() {
      _coming.remove((url, limit)); // not returned: it would wait for itself
    }));
    if (s == null) return null;
    if (account != null) Outbox.keep(account, 'sound:$url', {'ms': s.length.inMilliseconds, 'levels': [for (final l in s.levels) (l * 100).round()]});
    return _known[url] = s;
  }

  static int _files = 0;

  static Future<Sound?> _load(String url, int limit) async {
    final c = client();
    File? file;
    try {
      final r = await c.send(http.Request('GET', Uri.parse(url))..headers['User-Agent'] = appUserAgent).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200 || (r.contentLength ?? 0) > limit) return null;
      final bytes = BytesBuilder(copy: false);
      await for (final part in r.stream.timeout(const Duration(seconds: 30))) {
        bytes.add(part);
        if (bytes.length > limit) return null;
      }
      file = File('${(await privateTempDir()).path}/sound-${_files++}');
      await file.writeAsBytes(bytes.takeBytes());
      final raw = await measure!(file.path);
      return raw == null || raw.isEmpty ? null : Sound(squeeze(raw), Duration(milliseconds: raw.length * 20));
    } catch (e) {
      debugPrint('sound: $e');
      return null;
    } finally {
      c.close();
      file?.delete().ignore();
    }
  }

  /// [raw] as at most [_points] levels, against the loudest.
  @visibleForTesting
  static List<double> squeeze(List<int> raw) {
    final l = resample([for (final v in raw) v.toDouble()], math.min(raw.length, _points));
    final top = l.fold(0.0, math.max);
    // A hiss isn't speech: silence stays flat.
    return [for (final v in l) top < 30 ? 0 : v / top];
  }

  /// [n] values from [from], each the mean of its part.
  static List<double> resample(List<double> from, int n) => [
        for (var i = 0; i < n; i++)
          if (from.isEmpty) 0 else _mean(from, i * from.length ~/ n, math.max(i * from.length ~/ n + 1, (i + 1) * from.length ~/ n)),
      ];

  static double _mean(List<double> of, int start, int end) {
    var sum = 0.0;
    for (var i = start; i < end; i++) {
      sum += of[i];
    }
    return sum / (end - start);
  }
}
