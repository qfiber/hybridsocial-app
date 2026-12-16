import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../core/image_cache.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import 'desktop.dart';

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
            onPressed: () => launchUrl(Uri.parse(cur.url), mode: LaunchMode.externalApplication),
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
                    onPressed: () => launchUrl(Uri.parse(m.url), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(s('openInBrowser')),
                  ),
                );
              }
              return InteractiveViewer(
                maxScale: 5,
                child: Center(child: CachedNetworkImage(cacheManager: AppImageCache.instance, imageUrl: m.url, fit: BoxFit.contain, placeholder: (_, _) => const CircularProgressIndicator())),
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

  @override
  State<Player> createState() => _PlayerState();
}

class _PlayerState extends State<Player> {
  late final VideoPlayerController _c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
  Object? _error;

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) {
      if (!mounted) return;
      _c.setLooping(widget.looping);
      if (widget.autoplay) _c.play();
      setState(() {});
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e);
    });
    _c.addListener(_tick);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_tick);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: FilledButton.icon(
          onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new),
          label: Text(S.of(context)('openInBrowser')),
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
          const Icon(Icons.graphic_eq, size: 96, color: Colors.white54)
        else
          AspectRatio(aspectRatio: _c.value.aspectRatio, child: VideoPlayer(_c)),
        if (!playing) const Icon(Icons.play_circle_fill, size: 72, color: Colors.white70),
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
