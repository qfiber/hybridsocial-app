import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../core/sound.dart';
import '../core/image_cache.dart';
import '../core/models.dart';
import '../core/open_external.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'desktop.dart';
import 'forms.dart';
import 'guest.dart';
import 'post_actions.dart';
import 'save_media.dart';
import 'voice.dart';
import 'volume.dart';
import 'widgets.dart';

/// Full-screen swipeable media: images zoom, videos and audio play in the
/// app. On a computer the arrows turn the pages and Esc closes.
class MediaViewer extends StatefulWidget {
  final List<Media> media;
  final int index;

  /// The post the media is in: its images can then be reacted to and
  /// commented on, one by one.
  final Post? post;
  const MediaViewer({super.key, required this.media, this.index = 0, this.post});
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
      child: SystemBars(color: Colors.black, child: _page(context, s, cur)),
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
            tooltip: s('download'),
            icon: const Icon(Icons.download),
            onPressed: () => saveMedia(context, cur),
          ),
          IconButton(
            tooltip: s('openInBrowser'),
            icon: const Icon(Icons.open_in_new),
            onPressed: () => openExternal(Uri.tryParse(cur.url)),
          ),
        ],
      ),
      // Keeps the video's buttons above the phone's own.
      body: SafeArea(
        top: false,
        child: Column(children: [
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
        if (widget.post != null && cur.isImage) ImageBar(key: ValueKey(cur.id), post: widget.post!, image: cur),
      ]),
      ),
    );
  }
}

/// Reactions and comments of one image of a post, under it in the viewer
/// (web: ImageLightbox.svelte).
class ImageBar extends StatefulWidget {
  final Post post;
  final Media image;
  const ImageBar({super.key, required this.post, required this.image});
  @override
  State<ImageBar> createState() => _ImageBarState();
}

class _ImageBarState extends State<ImageBar> {
  /// What the viewer gave since the app started, by account and image: the
  /// server counts these reactions but doesn't say which is one's own.
  static final _given = <String, String>{};

  final _dial = ReactionDial();
  final _tray = ReactionTray();
  bool _busy = false;

  late final _key = '${context.read<AppState>().active?.key}:${widget.image.id}';
  Map<String, int> get _counts => widget.post.meta.imageReactions;

  @override
  void dispose() {
    _dial.close();
    _tray.close();
    super.dispose();
  }

  Future<void> _react(String? type) async {
    if (_busy || needsAccount(context)) return;
    final id = widget.image.id, before = _given[_key], count = _counts[id] ?? 0;
    final next = type == before ? null : type;
    if (next == before) return;
    void show(String? mine, int n) {
      mine == null ? _given.remove(_key) : _given[_key] = mine;
      _counts[id] = n < 0 ? 0 : n;
    }

    _busy = true;
    setState(() => show(next, count + (next == null ? 0 : 1) - (before == null ? 0 : 1)));
    try {
      await context.read<AppState>().api.reactToImage(widget.post.id, id, next);
    } catch (e) {
      show(before, count);
      if (mounted) toast(context, errorText(S.of(context), e));
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final mine = _given[_key];
    Widget button(Widget icon, int n, String label, VoidCallback onTap) => Semantics(
          button: true,
          label: label,
          child: InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 64),
              child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, spacing: 8, children: [
                icon,
                if (n > 0) Text('$n', style: const TextStyle(color: Colors.white, fontSize: 15)),
              ]),
            ),
          ),
        );
    return Material(
      color: Colors.black,
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        // Held, it opens the same dial as a post's like button.
        Builder(
          builder: (likeButton) => MouseRegion(
            onEnter: (e) => _tray.hoverIn(likeButton, e, mine, _react),
            onExit: (_) => _tray.hoverOut(),
            child: GestureDetector(
              onLongPressStart: (d) {
                _tray.close();
                _dial.open(context, d.globalPosition, mine, _react);
              },
              onLongPressMoveUpdate: (d) => _dial.move(d.globalPosition),
              onLongPressEnd: (_) => _dial.release(),
              child: button(
                mine == null ? const Icon(Icons.thumb_up_outlined, color: Colors.white) : ReactionGlyph(mine, size: 22),
                _counts[widget.image.id] ?? 0,
                s('reactToImage'),
                () {
                  _tray.close();
                  _react(mine ?? 'like');
                },
              ),
            ),
          ),
        ),
        button(
          const Icon(Icons.mode_comment_outlined, color: Colors.white),
          widget.post.meta.imageReplies[widget.image.id] ?? 0,
          s('commentOnImage'),
          () => showCommentsSheet(context, widget.post, image: widget.image, onChanged: () {
            if (mounted) setState(() {});
          }),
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
      body: PlayerVolume(
        player: _c,
        child: GestureDetector(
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
                  child: VideoBar(player: _c, onUse: _hideSoon),
                ),
              ),
            ],
          ]),
        ),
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

  /// As it was, when it is loaded again.
  double? _volume;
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
      await MediaVolume.load();
      await c.setVolume(_volume ?? MediaVolume.level.value);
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
    if (old.value.isInitialized) _volume = old.value.volume;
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
    return PlayerVolume(player: _c, child: _face(context));
  }

  Widget _face(BuildContext context) {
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
          child: widget.audio
              ? Directionality(
                  textDirection: TextDirection.ltr,
                  child: VideoProgressIndicator(_c, allowScrubbing: true, padding: const EdgeInsets.fromLTRB(12, 8, 12, 16)),
                )
              : VideoBar(player: _c),
        ),
      ]),
    );
  }
}

/// The volume slider of [player], over [child]: see [VolumeArea].
class PlayerVolume extends StatelessWidget {
  final VideoPlayerController player;
  final Widget child;
  const PlayerVolume({super.key, required this.player, required this.child});

  static void set(VideoPlayerController player, double v) {
    player.setVolume(v);
    MediaVolume.set(v);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: player,
        builder: (_, v, child) => VolumeArea(value: v.volume, onChanged: (x) => set(player, x), child: child!),
        child: child,
      );
}

/// Play and pause, where the clip is, and its sound, along a video's foot.
class VideoBar extends StatelessWidget {
  final VideoPlayerController player;

  /// Told of each touch, so buttons that hide themselves stay a while.
  final VoidCallback? onUse;
  const VideoBar({super.key, required this.player, this.onUse});

  static final _before = Expando<double>();

  /// 0:07, 12:34 or 1:02:03.
  static String clock(Duration d) {
    final t = d.isNegative ? 0 : d.inSeconds;
    String two(int n) => n.toString().padLeft(2, '0');
    final h = t ~/ 3600, m = t % 3600 ~/ 60, sec = t % 60;
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final wide = defaultTargetPlatform == TargetPlatform.linux || defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS;
    const label = TextStyle(color: Colors.white, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]);
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (context, v, _) {
        final total = v.duration.inMilliseconds;
        final at = total > 0 ? v.position.inMilliseconds.clamp(0, total) : 0;
        final muted = v.volume == 0;
        void use(void Function() f) {
          f();
          onUse?.call();
        }

        return GestureDetector(
          // A touch between the buttons doesn't pause the clip behind them.
          behavior: HitTestBehavior.opaque,
          onTap: onUse ?? () {},
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black87, Colors.transparent]),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white30,
                  thumbColor: Colors.white,
                  overlayColor: Colors.white24,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
                  child: Row(children: [
                    IconButton(
                      color: Colors.white,
                      tooltip: s(v.isPlaying ? 'pause' : 'play'),
                      icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow),
                      onPressed: () => use(v.isPlaying ? player.pause : player.play),
                    ),
                    Text(clock(Duration(milliseconds: at)), style: label),
                    Expanded(
                      child: Slider(
                        value: total > 0 ? at / total : 0,
                        onChanged: total > 0 ? (x) => use(() => player.seekTo(Duration(milliseconds: (x * total).round()))) : null,
                      ),
                    ),
                    Text(clock(v.duration), style: label),
                    IconButton(
                      color: Colors.white,
                      tooltip: s(muted ? 'unmute' : 'mute'),
                      icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
                      onPressed: () => use(() {
                        if (!muted) _before[player] = v.volume;
                        player.setVolume(muted ? (_before[player] ?? MediaVolume.level.value) : 0);
                      }),
                    ),
                    // Phones have volume keys; computers get a slider.
                    if (wide) SizedBox(width: 96, child: Slider(value: v.volume.clamp(0, 1), onChanged: (x) => use(() => PlayerVolume.set(player, x)))),
                  ]),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
