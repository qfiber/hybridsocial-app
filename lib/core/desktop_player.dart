import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'mpv_sound.dart';
import 'sound.dart';

/// video_player on Linux and Windows, where it has no player of its own:
/// libmpv, through media_kit. The app's screens don't know the difference.
///
/// Addresses come from other people's posts, so mpv gets to do less than it
/// can: it opens them itself or not at all (never through yt-dlp, which it
/// would run for any it can't play), and what it opens can't lead it to
/// files on this computer.
class DesktopPlayer extends VideoPlayerPlatform {
  static void register() {
    if (kIsWeb || !(Platform.isLinux || Platform.isWindows)) return;
    MediaKit.ensureInitialized();
    VideoPlayerPlatform.instance = DesktopPlayer();
    Sound.measure = mpvLevels;
  }

  final _open = <int, _Playing>{};
  int _last = 0;

  @override
  Future<void> init() async {
    for (final id in _open.keys.toList()) {
      await dispose(id);
    }
  }

  @override
  Future<int?> create(DataSource dataSource) async {
    final uri = dataSource.uri;
    if (uri == null) throw UnsupportedError('${dataSource.sourceType}');
    final id = ++_last;
    final p = _open[id] = _Playing();
    unawaited(p.start(uri, dataSource.httpHeaders));
    return id;
  }

  @override
  Future<void> dispose(int playerId) async => _open.remove(playerId)?.close();

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _open[playerId]!.events.stream;

  @override
  Future<void> setLooping(int playerId, bool looping) async => _open[playerId]?.player.setPlaylistMode(looping ? PlaylistMode.single : PlaylistMode.none);

  @override
  Future<void> play(int playerId) async => _open[playerId]?.player.play();

  @override
  Future<void> pause(int playerId) async => _open[playerId]?.player.pause();

  @override
  Future<void> setVolume(int playerId, double volume) async => _open[playerId]?.player.setVolume(volume * 100);

  @override
  Future<void> seekTo(int playerId, Duration position) async => _open[playerId]?.player.seek(position);

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async => _open[playerId]?.player.setRate(speed);

  @override
  Future<Duration> getPosition(int playerId) async => _open[playerId]?.player.state.position ?? Duration.zero;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildView(int playerId) {
    final p = _open[playerId];
    if (p == null) return const SizedBox.shrink();
    return Video(
      key: ValueKey(playerId),
      controller: p.video,
      controls: NoVideoControls,
      fill: const Color(0x00000000),
      wakelock: false,
      pauseUponEnteringBackgroundMode: false,
    );
  }
}

class _Playing {
  /// No answer within this is a failure: the screens then offer the browser.
  static const _patience = Duration(seconds: 30);

  final player = Player(
    configuration: const PlayerConfiguration(
      title: 'HybridSocial',
      protocolWhitelist: ['http', 'https', 'tcp', 'tls', 'crypto', 'data'],
    ),
  );
  late final video = VideoController(player);

  /// Keeps its events until video_player listens.
  final events = StreamController<VideoEvent>();
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _late, _settle;
  bool _ready = false, _closed = false;

  Future<void> start(String uri, Map<String, String> headers) async {
    final s = player.stream;
    video.rect.addListener(_check);
    _subs.addAll([
      s.duration.listen((_) => _check()),
      s.videoParams.listen((_) => _check()),
      s.tracks.listen((_) => _check()),
      s.playing.listen((on) => _tell(VideoEvent(eventType: VideoEventType.isPlayingStateUpdate, isPlaying: on))),
      s.completed.listen((done) {
        if (done) _tell(VideoEvent(eventType: VideoEventType.completed));
      }),
      s.buffering.listen((on) => _tell(VideoEvent(eventType: on ? VideoEventType.bufferingStart : VideoEventType.bufferingEnd))),
      s.buffer.listen((to) => _tell(VideoEvent(eventType: VideoEventType.bufferingUpdate, buffered: [DurationRange(Duration.zero, to)]))),
      s.error.listen((e) {
        // mpv also reports hiccups it gets over by itself.
        if (e.startsWith('Failed to ')) _fail(e);
      }),
    ]);
    _late = Timer(_patience, () => _fail('timeout'));
    try {
      final native = player.platform;
      if (native is NativePlayer) await native.setProperty('ytdl', 'no');
      if (_closed) return;
      video; // where the picture goes must be there before the file opens
      await player.open(Media(uri, httpHeaders: headers), play: false);
    } catch (e) {
      _fail('$e');
    }
  }

  void _check() {
    if (_ready || _closed) return;
    final st = player.state;
    final w = st.videoParams.dw ?? 0, h = st.videoParams.dh ?? 0;
    // Every file has the tracks "auto" and "no"; sound alone has no others.
    final soundOnly = st.tracks.video.length <= 2 && st.tracks.audio.length > 2;
    if (st.duration <= Duration.zero || !(soundOnly || (w > 0 && h > 0))) return;
    if (soundOnly) return _done(Size.zero);
    // The size of the picture as the view draws it. mpv's first numbers can
    // be another shape (a 9:16 clip told as nearly square), and the clip then
    // shows small inside a frame cut to the wrong shape.
    final r = video.rect.value;
    if (r != null && r.width > 0 && r.height > 0) return _done(r.size);
    _settle ??= Timer(const Duration(milliseconds: 1500), () => _done(Size(w.toDouble(), h.toDouble())));
  }

  void _done(Size size) {
    if (_ready || _closed) return;
    _late?.cancel();
    _settle?.cancel();
    _ready = true;
    events.add(VideoEvent(eventType: VideoEventType.initialized, duration: player.state.duration, size: size));
  }

  void _tell(VideoEvent e) {
    if (_ready && !_closed) events.add(e);
  }

  void _fail(String why) {
    if (_ready || _closed || events.isClosed) return;
    _late?.cancel();
    events.addError(PlatformException(code: 'VideoError', message: why));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _late?.cancel();
    _settle?.cancel();
    video.rect.removeListener(_check);
    for (final s in _subs) {
      await s.cancel();
    }
    unawaited(events.close());
    await player.dispose();
  }
}
