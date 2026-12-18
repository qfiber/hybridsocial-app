import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/sound.dart';
import '../core/image_cache.dart';
import '../core/models.dart';
import '../core/open_external.dart';
import '../l10n/strings.dart';
import 'desktop.dart';
import 'voice.dart';

/// Full-screen swipeable media: images zoom, videos and audio play in the
/// app. On a computer the arrows turn the pages and Esc closes.
class MediaViewer extends StatefulWidget {
  final List<Media> media;
  final int index;
  const MediaViewer({super.key, required this.media, this.index = 0});
  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  late final _pc = PageController(initialPage: widget.index);
  late int _i = widget.index;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cur = widget.media[_i];
    // Pages run along the reading direction, so in Arabic left is the next.
    final onward = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    void turn(int by) {
      final to = _i + by;
      if (to >= 0 && to < widget.media.length) _pc.animateToPage(to, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }

    return PageKeys(
      keys: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => turn(onward),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => turn(-onward),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
      },
      child: _page(context, s, cur),
    );
  }

  Widget _page(BuildContext context, S s, Media cur) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: widget.media.length > 1 ? Text('${_i + 1} / ${widget.media.length}', textDirection: TextDirection.ltr) : null,
        actions: [
          IconButton(
            tooltip: s('openInBrowser'),
            icon: const Icon(Icons.open_in_new),
            onPressed: () => openExternal(Uri.tryParse(cur.url)),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: _pc,
            itemCount: widget.media.length,
            onPageChanged: (i) => setState(() => _i = i),
            itemBuilder: (_, i) {
              final m = widget.media[i];
              if (!m.isImage && Player.supported) return Player(key: ValueKey(m.url), url: m.url, audio: m.type == 'audio');
              if (!m.isImage) {
                return Center(
                  child: FilledButton.icon(
                    onPressed: () => openExternal(Uri.tryParse(m.url)),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(s('openInBrowser')),
                  ),
                );
              }
              return InteractiveViewer(
                maxScale: 5,
                child: Center(child: CachedNetworkImage(cacheManager: AppImageCache.instance, imageUrl: m.url, fit: BoxFit.contain, placeholder: (_, _) => const CircularProgressIndicator(), errorWidget: (_, _, _) => Text(s('checkConnection'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)))),
              );
            },
          ),
        ),
        if (cur.description != null)
          Container(
            width: double.infinity,
            color: Colors.black87,
            padding: const EdgeInsets.all(12),
            child: Text(cur.description!, style: const TextStyle(color: Colors.white)),
          ),
      ]),
    );
  }
}

/// A wide video over the whole screen with the phone turned on its side, also
/// where the phone's own rotation is locked. A button turns it back. It goes on
/// with the player it was opened from, so nothing loads or starts again.
class WideVideo extends StatefulWidget {
  final VideoPlayerController player;
  const WideVideo({super.key, required this.player});

  /// Phones and tablets only: a computer's screen is wide already.
  static bool offeredFor(VideoPlayerController c) =>
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && c.value.isInitialized && c.value.aspectRatio > 1;

  /// Ends once the page is gone, its transition included.
  static Future<void> open(BuildContext context, VideoPlayerController c) {
    final route = MaterialPageRoute<void>(builder: (_) => WideVideo(player: c), fullscreenDialog: true);
    Navigator.of(context, rootNavigator: true).push(route);
    return route.completed;
  }

  @override
  State<WideVideo> createState() => _WideVideoState();
}

class _WideVideoState extends State<WideVideo> {
  static Timer? _release;
  Timer? _hide;
  bool _controls = true;

  VideoPlayerController get _c => widget.player;

  @override
  void initState() {
    super.initState();
    _release?.cancel();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _c.addListener(_tick);
    _hideSoon();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _c.removeListener(_tick);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    // Upright first, then as the phone is held and set to again.
    _release = Timer(const Duration(seconds: 3), () => SystemChrome.setPreferredOrientations(const []));
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _tap() {
    // The first tap only brings the buttons back.
    if (_controls || !_c.value.isPlaying) _c.value.isPlaying ? _c.pause() : _c.play();
    setState(() => _controls = true);
    _hideSoon();
  }

  @override
  Widget build(BuildContext context) {
    final playing = _c.value.isPlaying;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: Stack(fit: StackFit.expand, children: [
          Center(child: AspectRatio(aspectRatio: _c.value.aspectRatio, child: VideoPlayer(_c))),
          if (!playing) const Center(child: Icon(Icons.play_circle_fill, size: 72, color: Colors.white70)),
          if (_controls || !playing) ...[
            PositionedDirectional(
              top: 12,
              end: 12,
              child: SafeArea(
                child: IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                  tooltip: S.of(context)('turnUpright'),
                  icon: const Icon(Icons.stay_current_portrait),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: VideoProgressIndicator(_c, allowScrubbing: true, padding: const EdgeInsets.fromLTRB(12, 8, 12, 16)),
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Plays one video or audio file, looping GIF-like videos, with a tap to
/// pause and a seek bar.
class Player extends StatefulWidget {
  final String url;
  final bool audio;
  final bool autoplay;
  final bool looping;
  const Player({super.key, required this.url, this.audio = false, this.autoplay = true, this.looping = false});

  /// Linux and Windows play through libmpv (see main.dart).
  static bool get supported => !kIsWeb;

  /// Whether the file's server answers at all: a file that doesn't play for
  /// lack of a connection won't open in the browser either.
  static Future<bool> Function(String url) reachable = _reachable;

  static Future<bool> _reachable(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      await (await c.headUrl(Uri.parse(url))).close().timeout(const Duration(seconds: 8));
      return true;
    } catch (_) {
      return false;
    } finally {
      c.close(force: true);
    }
  }

  @override
  State<Player> createState() => _PlayerState();
}

class _PlayerState extends State<Player> {
  late VideoPlayerController _c;
  bool _failed = false, _offline = false;

  /// Asked for by hand, so it plays even where nothing starts by itself.
  bool _retried = false;
  Sound? _sound;

  @override
  void initState() {
    super.initState();
    if (widget.audio) {
      soundOf(context, widget.url, limit: Sound.asked).then((s) {
        if (mounted) setState(() => _sound = s);
      });
    }
    _open();
  }

  /// [at] is where it stopped, when the connection was lost on the way.
  Future<void> _open([Duration at = Duration.zero]) async {
    final c = _c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    c.addListener(_tick);
    try {
      await c.initialize();
      if (!mounted || c != _c) return;
      c.setLooping(widget.looping);
      if (at > Duration.zero) await c.seekTo(at);
      if (!mounted || c != _c) return;
      if (widget.autoplay || _retried) c.play();
      setState(() {});
    } catch (_) {
      _fail(c);
    }
  }

  bool _checking = false;

  Future<void> _fail(VideoPlayerController c) async {
    if (_checking || !mounted || c != _c) return;
    _checking = true;
    final there = await Player.reachable(widget.url);
    _checking = false;
    if (!mounted || c != _c) return;
    setState(() {
      _failed = true;
      _offline = !there;
    });
  }

  void _retry() {
    final old = _c;
    old.removeListener(_tick);
    setState(() {
      _failed = false;
      _retried = true;
      _open(old.value.position);
    });
    old.dispose();
  }

  void _tick() {
    if (!mounted) return;
    if (_c.value.hasError && !_failed) _fail(_c);
    setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_tick);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      final s = S.of(context);
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 16, children: [
            Icon(_offline ? Icons.cloud_off : Icons.error_outline, size: 56, color: Colors.white70),
            Text(s(_offline ? 'mediaOffline' : 'mediaFailed'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
            FilledButton.icon(onPressed: _retry, icon: const Icon(Icons.refresh), label: Text(s('retry'))),
            if (!_offline)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () => openExternal(Uri.tryParse(widget.url)),
                icon: const Icon(Icons.open_in_new),
                label: Text(s('openInBrowser')),
              ),
          ]),
        ),
      );
    }
    if (!_c.value.isInitialized) return const Center(child: CircularProgressIndicator(color: Colors.white));
    final playing = _c.value.isPlaying;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => playing ? _c.pause() : _c.play(),
      child: Stack(alignment: Alignment.center, children: [
        if (widget.audio)
          _sound == null
              ? const Icon(Icons.graphic_eq, size: 96, color: Colors.white54)
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Waveform(
                    levels: _sound!.levels,
                    progress: _c.value.duration <= Duration.zero ? 0 : (_c.value.position.inMilliseconds / _c.value.duration.inMilliseconds).clamp(0, 1),
                    color: Colors.white,
                    height: 140,
                    onSeek: (to) => _c.seekTo(_c.value.duration * to),
                  ),
                )
        else
          AspectRatio(aspectRatio: _c.value.aspectRatio, child: VideoPlayer(_c)),
        if (!playing) const Icon(Icons.play_circle_fill, size: 72, color: Colors.white70),
        if (!widget.audio && WideVideo.offeredFor(_c))
          PositionedDirectional(
            top: 8,
            end: 8,
            child: IconButton.filled(
              style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
              tooltip: S.of(context)('turnWide'),
              icon: const Icon(Icons.screen_rotation),
              onPressed: () => WideVideo.open(context, _c),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: VideoProgressIndicator(_c, allowScrubbing: true, padding: const EdgeInsets.fromLTRB(12, 8, 12, 16)),
          ),
        ),
      ]),
    );
  }
}
