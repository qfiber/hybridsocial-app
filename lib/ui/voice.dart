import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../core/open_external.dart';
import '../core/sound.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'media_viewer.dart' show Player;
import 'widgets.dart' show toast;

String clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// The waveform of [url], for a widget that shows it: kept for the account.
Future<Sound?> soundOf(BuildContext context, String url, {int limit = Sound.unasked}) {
  final app = context.read<AppState>();
  return Sound.of(url, account: app.signedIn ? app.active!.key : null, limit: limit);
}

/// Rounded bars around a middle line, filled up to [progress]. A tap or a drag
/// asks for that part of the sound. Runs left to right in every language, as
/// time does in the app's other players.
class Waveform extends StatefulWidget {
  final List<double> levels;
  final double progress;
  final Color color;
  final double height;
  final ValueChanged<double>? onSeek;

  /// A recording under way: each level is a bar, the newest at the end.
  final bool live;
  const Waveform({super.key, required this.levels, this.progress = 0, required this.color, this.height = 36, this.onSeek, this.live = false});
  @override
  State<Waveform> createState() => _WaveformState();
}

class _WaveformState extends State<Waveform> {
  double? _held;

  void _hold(double x) => setState(() => _held = (x / context.size!.width).clamp(0, 1));

  void _release() {
    final at = _held;
    if (at == null) return;
    setState(() => _held = null);
    widget.onSeek!(at);
  }

  @override
  Widget build(BuildContext context) {
    final bars = CustomPaint(
      size: Size(double.infinity, widget.height),
      painter: _Bars(widget.levels, _held ?? widget.progress, widget.color, widget.live),
    );
    if (widget.onSeek == null) return bars;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) {
        _hold(d.localPosition.dx);
        _release();
      },
      onHorizontalDragStart: (d) => _hold(d.localPosition.dx),
      onHorizontalDragUpdate: (d) => _hold(d.localPosition.dx),
      onHorizontalDragEnd: (_) => _release(),
      onHorizontalDragCancel: () => setState(() => _held = null),
      child: bars,
    );
  }
}

class _Bars extends CustomPainter {
  final List<double> levels;
  final double progress;
  final Color color;
  final bool live;
  _Bars(this.levels, this.progress, this.color, this.live);

  static const _bar = 2.5, _slot = 4.5;

  @override
  void paint(Canvas canvas, Size size) {
    final n = math.max(1, (size.width + _slot - _bar) ~/ _slot);
    final List<double> show;
    if (live) {
      final last = levels.length > n ? levels.sublist(levels.length - n) : levels;
      show = [...List.filled(n - last.length, 0.0), ...last];
    } else {
      show = Sound.resample(levels, n);
    }
    final bars = Path();
    for (final (i, level) in show.indexed) {
      // Quiet speech stays visible next to loud, as on the website.
      final h = math.max(_bar, math.pow(level, .72) * size.height);
      bars.addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i * _slot, (size.height - h) / 2, _bar, h), const Radius.circular(_bar)));
    }
    canvas.drawPath(bars, Paint()..color = live ? color : color.withValues(alpha: color.a * .35));
    if (live || progress <= 0) return;
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    canvas.drawPath(bars, Paint()..color = color);
  }

  // A live list grows in place, so its painter is always a new look.
  @override
  bool shouldRepaint(_Bars old) => live || old.progress != progress || old.levels != levels || old.color != color;
}

/// Noise reduction for voice messages. It is the phone's own, and some have none.
class CleanVoiceSwitch extends StatelessWidget {
  const CleanVoiceSwitch({super.key});

  static bool get offered => defaultTargetPlatform == TargetPlatform.android;

  /// How a voice message is recorded. Clean, it goes through the phone's
  /// processing for calls (the voice-communication source), which takes out
  /// steady noise, echo and wind far better than the noise effect alone on the
  /// plain microphone, and keeps the voice at an even level.
  static RecordConfig config(bool clean) => RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 64000,
        sampleRate: clean ? 48000 : 44100,
        numChannels: 1,
        noiseSuppress: clean,
        echoCancel: clean,
        autoGain: clean,
        androidConfig: AndroidRecordConfig(audioSource: clean ? AndroidAudioSource.voiceCommunication : AndroidAudioSource.defaultSource),
      );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    return FutureBuilder(
      future: Sound.canReduceNoise,
      builder: (_, can) => SwitchListTile(
        title: Text(s('cleanVoice')),
        subtitle: Text(s(can.data == false ? 'cleanVoiceNone' : 'cleanVoiceHint')),
        value: app.cleanVoice && can.data != false,
        onChanged: can.data == false ? null : app.setCleanVoice,
      ),
    );
  }
}

/// Send a voice message as soon as its recording stops, with no listening
/// first. Off by default.
class SendVoiceSwitch extends StatelessWidget {
  const SendVoiceSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.watch<AppState>();
    return SwitchListTile(
      title: Text(s('voiceSendAtOnce')),
      subtitle: Text(s('voiceSendAtOnceHint')),
      value: app.sendVoiceAtOnce,
      onChanged: app.setSendVoiceAtOnce,
    );
  }
}

/// A voice message or other sound. Its waveform shows at once; the sound loads
/// when first played.
class VoicePlayer extends StatefulWidget {
  final String url;
  final Color color;

  /// The waveform's width; null takes what there is.
  final double? width;
  const VoicePlayer({super.key, required this.url, required this.color, this.width = 150});
  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  VideoPlayerController? _c;
  Sound? _sound;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _measure(Sound.unasked);
  }

  @override
  void didUpdateWidget(VoicePlayer old) {
    super.didUpdateWidget(old);
    if (old.url == widget.url) return;
    _c?.dispose();
    _c = null;
    _sound = null;
    _measure(Sound.unasked);
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  Future<void> _measure(int limit) async {
    final url = widget.url;
    final s = await soundOf(context, url, limit: limit);
    if (mounted && s != null && url == widget.url) setState(() => _sound = s);
  }

  /// The player, ready; null when it can't play here.
  Future<VideoPlayerController?> _ready() async {
    if (_c != null || _loading) return _c;
    final uri = Uri.parse(widget.url);
    if (!Player.supported) {
      openExternal(uri);
      return null;
    }
    setState(() => _loading = true);
    if (_sound == null) _measure(Sound.asked);
    final c = VideoPlayerController.networkUrl(uri);
    try {
      await c.initialize();
    } catch (_) {
      await c.dispose();
      if (!mounted) return null;
      final there = await Player.reachable(widget.url);
      if (!mounted) return null;
      setState(() => _loading = false);
      there ? openExternal(uri) : toast(context, S.of(context)('mediaOffline'));
      return null;
    }
    if (!mounted || uri.toString() != Uri.parse(widget.url).toString()) {
      await c.dispose();
      if (mounted) setState(() => _loading = false);
      return null;
    }
    setState(() {
      _c = c;
      _loading = false;
    });
    return c;
  }

  Future<void> _toggle() async {
    final c = await _ready();
    if (c == null) return;
    if (c.value.isPlaying) return c.pause();
    if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
    await c.play();
  }

  Future<void> _seek(double to) async {
    final fresh = _c == null;
    final c = await _ready();
    if (c == null) return;
    await c.seekTo(_total(c.value) * to);
    if (fresh) await c.play();
  }

  /// Some recordings don't say how long they are.
  Duration _total(VideoPlayerValue? v) => v != null && v.duration > Duration.zero ? v.duration : _sound?.length ?? Duration.zero;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    Widget row(VideoPlayerValue? v) {
      final total = _total(v), at = v?.position ?? Duration.zero;
      final playing = v?.isPlaying ?? false;
      final progress = total == Duration.zero ? 0.0 : (at.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
      void step(double by) => _seek((progress + by).clamp(0, 1));
      final wave = Semantics(
        slider: true,
        value: '${clock(at)} / ${clock(total)}',
        increasedValue: clock(total * math.min(1, progress + .1)),
        decreasedValue: clock(total * math.max(0, progress - .1)),
        onIncrease: () => step(.1),
        onDecrease: () => step(-.1),
        child: Waveform(levels: _sound?.levels ?? const [], progress: progress, color: widget.color, onSeek: _seek),
      );
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Row(mainAxisSize: widget.width == null ? MainAxisSize.max : MainAxisSize.min, children: [
          IconButton(
            tooltip: s(playing ? 'dm.voice_pause' : 'dm.voice_play'),
            color: widget.color,
            onPressed: _toggle,
            icon: _loading
                ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: widget.color))
                : Icon(playing ? Symbols.pause : Symbols.play_arrow, fill: 1),
          ),
          widget.width == null ? Expanded(child: wave) : Flexible(child: SizedBox(width: widget.width, child: wave)),
          const SizedBox(width: 10),
          SizedBox(
            width: 34,
            child: Text(
              total == Duration.zero ? '' : clock(playing || at > Duration.zero ? at : total),
              style: TextStyle(fontSize: 12, color: widget.color, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ]),
      );
    }

    final c = _c;
    return c == null ? row(null) : ValueListenableBuilder(valueListenable: c, builder: (_, v, _) => row(v));
  }
}
