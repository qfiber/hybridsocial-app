import 'dart:io';
import 'dart:typed_data';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/upload.dart';
import '../l10n/strings.dart';
import 'media_viewer.dart';
import 'voice.dart' show clock;
import 'widgets.dart';

/// A file that is about to be sent: from this device at [path], or, for a
/// draft's media, from the server at [url]. [kind] is image, video or audio.
class LocalMedia {
  final String path, url, kind;
  const LocalMedia(this.path, {this.url = '', required this.kind});

  static final _video = RegExp(r'\.(mp4|mov|webm|mkv|m4v|3gp|avi|ts|flv|mpg|mpeg|wmv|ogv)$', caseSensitive: false);
  static final _audio = RegExp(r'\.(mp3|wav|ogg|oga|opus|flac|aac|m4a|weba)$', caseSensitive: false);

  static String kindOf(String path) => _video.hasMatch(path) ? 'video' : _audio.hasMatch(path) ? 'audio' : 'image';

  Widget picture({BoxFit fit = BoxFit.contain, int? cacheWidth}) {
    const none = Center(child: Icon(Symbols.image, size: 36, color: Colors.white54));
    return path.isEmpty ? NetImage(url, fit: fit, fallback: none) : Image.file(File(path), fit: fit, cacheWidth: cacheWidth, errorBuilder: (_, _, _) => none);
  }
}

/// Shows the file as large as the screen: a picture can be zoomed, a video or a
/// sound plays.
Future<void> showFilePreview(BuildContext context, LocalMedia media) => showDialog<void>(
      context: context,
      builder: (c) => SystemBars(
        color: Colors.black,
        child: Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: SafeArea(
            child: Stack(fit: StackFit.expand, children: [
              media.kind == 'image' ? InteractiveViewer(maxScale: 6, child: media.picture()) : FilePlayer(media, bar: true),
              PositionedDirectional(
                top: 8,
                start: 8,
                child: IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: const Color(0x80000000), foregroundColor: Colors.white),
                  onPressed: () => Navigator.pop(c),
                  icon: const Icon(Symbols.close),
                  tooltip: S.of(c)('closePreview'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );

/// A small picture of the file: for a video its first moment, where the system
/// gives one.
class FileThumb extends StatefulWidget {
  final LocalMedia media;
  const FileThumb(this.media, {super.key});
  @override
  State<FileThumb> createState() => _FileThumbState();
}

class _FileThumbState extends State<FileThumb> {
  Future<Uint8List?>? _frame;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FileThumb old) {
    super.didUpdateWidget(old);
    if (old.media.path != widget.media.path) _load();
  }

  void _load() => _frame = widget.media.kind == 'video' && widget.media.path.isNotEmpty ? videoFrame(widget.media.path) : null;

  @override
  Widget build(BuildContext context) {
    final m = widget.media;
    if (m.kind == 'image') return m.picture(fit: BoxFit.cover, cacheWidth: 800);
    final cs = Theme.of(context).colorScheme;
    if (m.kind == 'audio') return ColoredBox(color: cs.surfaceContainerHigh, child: Icon(Symbols.graphic_eq, color: cs.onSurfaceVariant, size: 32));
    return FutureBuilder(
      future: _frame,
      builder: (_, snap) => Stack(fit: StackFit.expand, children: [
        ColoredBox(color: cs.surfaceContainerHigh),
        if (snap.data != null) Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
        Center(child: Icon(Symbols.play_circle, size: 32, color: snap.data == null ? cs.onSurfaceVariant : Colors.white, shadows: snap.data == null ? null : const [Shadow(blurRadius: 6)])),
      ]),
    );
  }
}

/// Plays the file: a tap plays and pauses it. With a [bar] it starts by itself
/// and shows where it is.
class FilePlayer extends StatefulWidget {
  final LocalMedia media;
  final bool bar;
  const FilePlayer(this.media, {super.key, this.bar = false});
  @override
  State<FilePlayer> createState() => _FilePlayerState();
}

class _FilePlayerState extends State<FilePlayer> {
  VideoPlayerController? _c;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!Player.supported) {
      _failed = true;
      return;
    }
    final m = widget.media;
    final c = _c = m.path.isEmpty ? VideoPlayerController.networkUrl(Uri.parse(m.url)) : VideoPlayerController.file(File(m.path));
    c.initialize().then((_) {
      if (!mounted) return;
      c.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() {});
      if (widget.bar) c.play();
    }, onError: (_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  Future<void> _toggle(VideoPlayerController c) async {
    if (c.value.isPlaying) return c.pause();
    if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
    await c.play();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c, video = widget.media.kind == 'video';
    if (c == null || !c.value.isInitialized) {
      if (widget.bar && !_failed) return const Center(child: CircularProgressIndicator(color: Colors.white));
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
          Icon(video ? Symbols.movie : Symbols.graphic_eq, size: 56, color: Colors.white54),
          if (_failed && widget.bar) Text(S.of(context)('previewFailed'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        ]),
      );
    }
    final v = c.value;
    final picture = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggle(c),
      child: Stack(alignment: Alignment.center, children: [
        if (video) AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c)) else const Icon(Symbols.graphic_eq, size: 120, color: Colors.white24),
        if (!v.isPlaying) const Icon(Symbols.play_circle, size: 64, color: Colors.white70),
      ]),
    );
    if (!widget.bar) return picture;
    return Column(children: [
      Expanded(child: SizedBox(width: double.infinity, child: picture)),
      Directionality(
        textDirection: TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 16, 8),
          child: Row(spacing: 8, children: [
            IconButton(
              onPressed: () => _toggle(c),
              color: Colors.white,
              icon: Icon(v.isPlaying ? Symbols.pause : Symbols.play_arrow, fill: 1),
              tooltip: S.of(context)(v.isPlaying ? 'previewPause' : 'previewPlay'),
            ),
            Expanded(
              child: VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.symmetric(vertical: 16), colors: VideoProgressColors(playedColor: Theme.of(context).colorScheme.primary, bufferedColor: Colors.white38, backgroundColor: Colors.white24)),
            ),
            Text('${clock(v.position)} / ${clock(v.duration)}', style: const TextStyle(color: Colors.white, fontSize: 12.5)),
          ]),
        ),
      ),
    ]);
  }
}
