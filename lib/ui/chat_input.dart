import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../core/models.dart';
import '../core/open_external.dart';
import '../core/outbox.dart';
import '../core/private_dir.dart';
import '../core/social.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'media_viewer.dart' show Player;
import 'widgets.dart';

String clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// The bar under a conversation: attach, text, then send, or record a voice
/// message while there is nothing to send. A message carries one file.
class ChatInput extends StatefulWidget {
  final ChatMessage? replyTo;
  final VoidCallback onCancelReply, onTyping;

  /// [file] is an attachment that couldn't be uploaded for lack of a connection.
  final Future<bool> Function(String text, Media? media, String? file) onSend;

  /// What was typed before and not sent; [onDraft] keeps it.
  final String draft;
  final ValueChanged<String> onDraft;
  const ChatInput({super.key, this.draft = '', required this.onDraft, this.replyTo, required this.onCancelReply, required this.onTyping, required this.onSend});
  @override
  State<ChatInput> createState() => _ChatInputState();
}

class _ChatInputState extends State<ChatInput> {
  late final _text = TextEditingController(text: widget.draft);
  late String _kept = widget.draft;
  Timer? _keep;
  final _focus = FocusNode();
  Media? _media;
  String? _fileName;
  bool _uploading = false;

  /// The file whose upload failed, kept to try again: a voice message can't be
  /// picked a second time.
  String? _failed;
  bool _offline = false;

  /// The last recording, deleted once it is uploaded or thrown away.
  String? _voice;

  AudioRecorder? _recorder;
  DateTime? _recordingSince;
  Timer? _tick;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      if (_text.text == _kept) return;
      _keep?.cancel();
      _keep = Timer(const Duration(milliseconds: 400), _keepNow);
    });
  }

  void _keepNow() {
    _keep?.cancel();
    if (_text.text != _kept) widget.onDraft(_kept = _text.text);
  }

  @override
  void didUpdateWidget(ChatInput old) {
    super.didUpdateWidget(old);
    if (widget.replyTo != null && widget.replyTo != old.replyTo) _focus.requestFocus();
  }

  @override
  void dispose() {
    _tick?.cancel();
    // Leaving mid-recording throws it away and lets go of the microphone.
    final r = _recorder;
    if (r != null) r.cancel().catchError((_) {}).whenComplete(r.dispose);
    if (!_uploading) _dropVoice();
    if (_keep?.isActive ?? false) _keepNow();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _dropVoice() {
    final v = _voice;
    _voice = null;
    if (v != null) File(v).delete().ignore();
  }

  Future<void> _upload(String path, String name) async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    setState(() {
      _uploading = true;
      _failed = null;
      _fileName = name;
    });
    Media? m;
    try {
      m = await api.uploadMedia(path);
    } catch (e) {
      _offline = noAnswer(e);
      if (mounted) toast(context, _offline ? s('outboxFile') : '${s('dm.upload_failed')}: ${errorText(s, e)}');
    }
    if (m != null || !mounted) _dropVoice();
    if (!mounted) return;
    setState(() {
      _uploading = false;
      _media = m;
      if (m == null) _failed = path;
    });
  }

  Future<void> _attach() async {
    final f = (await FilePicker.pickFiles(type: FileType.media)).firstOrNull;
    if (f?.path != null && mounted) _upload(f!.path!, f.name);
  }

  Future<void> _record() async {
    if (_starting) return;
    _starting = true;
    try {
      await _startRecording();
    } finally {
      _starting = false;
    }
  }

  Future<void> _startRecording() async {
    final s = S.of(context);
    final max = context.read<AppState>().caps.voiceMax;
    final r = _recorder ??= AudioRecorder();
    try {
      if (!await r.hasPermission()) {
        if (mounted) toast(context, s('micDenied'));
        return;
      }
      final dir = await privateTempDir();
      await r.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, numChannels: 1), path: '${dir.path}/voice-${DateTime.now().millisecondsSinceEpoch}.m4a');
    } catch (_) {
      if (mounted) toast(context, s('dm.no_microphone'));
      return;
    }
    if (!mounted) return;
    setState(() => _recordingSince = DateTime.now());
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (DateTime.now().difference(_recordingSince!) >= max) {
        _finish(true);
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _finish(bool keep) async {
    _tick?.cancel();
    final s = S.of(context);
    final since = _recordingSince;
    if (since == null) return;
    setState(() => _recordingSince = null);
    if (!keep) return _recorder?.cancel();
    final path = await _recorder?.stop();
    _voice = path;
    if (!mounted) return _dropVoice();
    if (path != null) await _upload(path, s('dm.preview_voice'));
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    final media = _media, name = _fileName, file = _failed;
    if ((text.isEmpty && media == null && file == null) || _uploading || (file != null && !_offline)) return;
    setState(() {
      _text.clear();
      _media = null;
      _failed = null;
      _fileName = null;
    });
    _keepNow();
    if (await widget.onSend(text, media, file)) {
      if (file != null && file == _voice) _dropVoice();
    } else if (mounted) {
      // Not lost: back in the box, unless something new is there already.
      setState(() {
        if (_text.text.isEmpty) _text.text = text;
        if (_fileName == null) {
          _media = media;
          _failed = file;
          _fileName = name;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final reply = widget.replyTo;
    final since = _recordingSince;
    final canSend = (_text.text.trim().isNotEmpty || _media != null || _failed != null) && !_uploading && (_failed == null || _offline);
    return Material(
      color: cs.surfaceContainerLowest,
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Divider(height: 1, color: cs.outlineVariant),
          if (reply != null)
            ListTile(
              dense: true,
              leading: const Icon(Symbols.reply),
              title: Text(s.f('dm.replying_to', {'name': reply.sender?.name ?? s('dm.unknown_sender')})),
              subtitle: Text(reply.text.isEmpty ? s('dm.attachment') : reply.text, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(tooltip: s('dm.cancel_reply'), icon: const Icon(Symbols.close), onPressed: widget.onCancelReply),
            ),
          if (_fileName != null)
            ListTile(
              dense: true,
              leading: _uploading ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(_failed == null ? Symbols.attach_file : Symbols.error, color: _failed == null ? null : cs.error),
              title: Text(_fileName!, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: _uploading ? Text(s('dm.uploading')) : null,
              trailing: _uploading
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      if (_failed != null) IconButton(tooltip: s('retry'), icon: const Icon(Symbols.refresh), onPressed: () => _upload(_failed!, _fileName!)),
                      IconButton(
                        tooltip: s('dm.remove_attachment'),
                        icon: const Icon(Symbols.close),
                        onPressed: () => setState(() {
                          _dropVoice();
                          _media = null;
                          _failed = null;
                          _fileName = null;
                        }),
                      ),
                    ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
            child: since != null
                ? Row(children: [
                    IconButton(tooltip: s('dm.cancel_recording'), icon: Icon(Symbols.delete, color: cs.error), onPressed: () => _finish(false)),
                    Icon(Symbols.fiber_manual_record, fill: 1, size: 16, color: cs.error),
                    const SizedBox(width: 8),
                    Expanded(child: Text('${s('dm.recording')} ${clock(DateTime.now().difference(since))}')),
                    IconButton.filled(tooltip: s('dm.stop_recording'), icon: const Icon(Symbols.check), onPressed: () => _finish(true)),
                  ])
                : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    IconButton(tooltip: s('dm.attach'), icon: const Icon(Symbols.add_photo_alternate), onPressed: _uploading || _fileName != null ? null : _attach),
                    Expanded(
                      child: TextField(
                        controller: _text,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        textDirection: textDirectionOf(_text.text),
                        decoration: InputDecoration(
                          hintText: s('dm.placeholder'),
                          isDense: true,
                          filled: true,
                          fillColor: cs.surfaceContainer,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                        ),
                        onChanged: (v) {
                          setState(() {});
                          if (v.trim().isNotEmpty) widget.onTyping();
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (canSend || _uploading || _failed != null || !context.select((AppState a) => a.caps.voice))
                      IconButton.filled(tooltip: s('dm.send'), icon: const Icon(Symbols.send), onPressed: canSend ? _send : null)
                    else
                      IconButton(tooltip: s('dm.record_voice'), icon: const Icon(Symbols.mic), onPressed: _record),
                  ]),
          ),
        ]),
      ),
    );
  }
}

/// A voice message: loads when first played.
class VoicePlayer extends StatefulWidget {
  final String url;
  final Color color;
  const VoicePlayer({super.key, required this.url, required this.color});
  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  VideoPlayerController? _c;
  bool _loading = false;

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_loading) return;
    final uri = Uri.parse(widget.url);
    if (!Player.supported) {
      openExternal(uri);
      return;
    }
    var c = _c;
    if (c == null) {
      setState(() => _loading = true);
      c = VideoPlayerController.networkUrl(uri);
      try {
        await c.initialize();
      } catch (_) {
        await c.dispose();
        if (!mounted) return;
        setState(() => _loading = false);
        openExternal(uri);
        return;
      }
      if (!mounted) return c.dispose();
      setState(() {
        _c = c;
        _loading = false;
      });
    }
    if (c.value.isPlaying) return c.pause();
    if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
    await c.play();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = _c;
    Widget row(VideoPlayerValue? v) {
      final total = v?.duration ?? Duration.zero, at = v?.position ?? Duration.zero;
      return Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          tooltip: s(v?.isPlaying ?? false ? 'dm.voice_pause' : 'dm.voice_play'),
          color: widget.color,
          onPressed: _toggle,
          icon: _loading
              ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: widget.color))
              : Icon(v?.isPlaying ?? false ? Symbols.pause : Symbols.play_arrow, fill: 1),
        ),
        SizedBox(
          width: 120,
          child: LinearProgressIndicator(
            value: total.inMilliseconds == 0 ? 0 : (at.inMilliseconds / total.inMilliseconds).clamp(0, 1),
            color: widget.color,
            backgroundColor: widget.color.withValues(alpha: .25),
          ),
        ),
        const SizedBox(width: 10),
        Text(v == null ? '🎤' : clock(v.isPlaying || at > Duration.zero ? at : total), style: TextStyle(fontSize: 12, color: widget.color)),
      ]);
    }

    return c == null ? row(null) : ValueListenableBuilder(valueListenable: c, builder: (_, v, _) => row(v));
  }
}
