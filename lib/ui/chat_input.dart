import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';

import '../core/models.dart';
import '../core/outbox.dart';
import '../core/private_dir.dart';
import '../core/social.dart';
import '../core/upload.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'file_drop.dart';
import 'file_preview.dart';
import 'forms.dart';
import 'voice.dart';
import 'widgets.dart';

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

  /// The attached file on this device, to look at before it is sent.
  String _path = '';
  bool _uploading = false;
  UploadStep? _step;
  Completer<void>? _cancel;

  /// The file whose upload failed, kept to try again: a voice message can't be
  /// picked a second time.
  String? _failed;
  bool _offline = false;

  /// The last recording, deleted once it is uploaded or thrown away.
  String? _voice;

  AudioRecorder? _recorder;
  DateTime? _recordingSince;
  Timer? _tick;

  /// How loud it was, ten times a second, up to now.
  final _heard = ValueNotifier<List<double>>(const []);
  StreamSubscription<Amplitude>? _hearing;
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
    _hearing?.cancel();
    _heard.dispose();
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
      _step = null;
      _failed = null;
      _fileName = name;
      _path = path;
    });
    Media? m;
    var cancelled = false;
    final cancel = _cancel = Completer<void>();
    try {
      m = await api.uploadMedia(path, cancel: cancel.future, onProgress: (p) {
        if (mounted) setState(() => _step = p);
      });
    } on http.RequestAbortedException {
      cancelled = true;
    } catch (e) {
      _offline = noAnswer(e);
      if (mounted) toast(context, _offline ? s('outboxFile') : '${s('dm.upload_failed')}: ${errorText(s, e)}');
    }
    if (m != null || cancelled || !mounted) _dropVoice();
    if (!mounted) return;
    setState(() {
      _uploading = false;
      _media = m;
      if (cancelled) {
        _fileName = null;
      } else if (m == null) {
        _failed = path;
      }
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

  Future<void> _voiceOptions() => showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        builder: (_) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [if (CleanVoiceSwitch.offered) const CleanVoiceSwitch(), const SendVoiceSwitch()]),
          ),
        ),
      );

  Future<void> _startRecording() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final max = app.caps.voiceMax;
    final r = _recorder ??= AudioRecorder();
    try {
      if (!await r.hasPermission()) {
        if (mounted) toast(context, s('micDenied'));
        return;
      }
      final dir = await privateTempDir();
      await r.start(CleanVoiceSwitch.config(CleanVoiceSwitch.offered && app.cleanVoice), path: '${dir.path}/voice-${DateTime.now().millisecondsSinceEpoch}.m4a');
    } catch (_) {
      if (mounted) toast(context, s('dm.no_microphone'));
      return;
    }
    if (!mounted) return;
    setState(() => _recordingSince = DateTime.now());
    _heard.value = const [];
    _hearing = r.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) {
      // In decibels below the loudest; exactly 0 where it can't be told.
      final level = a.current == 0 ? 0.0 : ((a.current + 50) / 50).clamp(0.0, 1.0);
      final before = _heard.value;
      _heard.value = [...before.length < 300 ? before : before.sublist(1), level];
    }, onError: (_) {});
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
    _hearing?.cancel();
    final s = S.of(context);
    final since = _recordingSince;
    if (since == null) return;
    setState(() => _recordingSince = null);
    if (!keep) return _recorder?.cancel();
    final path = await _recorder?.stop();
    _voice = path;
    if (!mounted) return _dropVoice();
    if (path == null) return;
    await _upload(path, s('dm.preview_voice'));
    // Sent at once if the user chose so, and the upload went through (or
    // waits in the outbox while offline).
    if (mounted && context.read<AppState>().sendVoiceAtOnce && !_uploading && (_media != null || (_failed != null && _offline))) await _send();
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
    // On a computer, a file can be dropped here or pasted with Ctrl+V.
    return FileDrop(
      enabled: !_uploading && _fileName == null && since == null,
      onFiles: (paths) => _upload(paths.first, paths.first.split(RegExp(r'[/\\]')).last),
      child: Material(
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
              leading: _uploading ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, value: _step == null || _step!.done >= _step!.total ? null : _step!.percent / 100)) : _failed != null
                      ? Icon(Symbols.error, color: cs.error)
                      : _media != null && _media!.type != 'audio'
                          ? ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: 40, height: 40, child: FileThumb(LocalMedia(_path, kind: LocalMedia.kindOf(_path)))))
                          : const Icon(Symbols.attach_file),
              // A recording has its own player once uploaded, and its file is gone.
              onTap: _voice != null || _media?.type == 'audio' || _path.isEmpty ? null : () => showFilePreview(context, LocalMedia(_path, kind: LocalMedia.kindOf(_path))),
              // A recording can be heard before it is sent.
              title: _media?.type == 'audio'
                  ? VoicePlayer(url: _media!.url, color: cs.primary, width: null)
                  : Text(_fileName!, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: _uploading ? Text(uploadText(s, _step)) : null,
              trailing: _uploading
                  ? IconButton(
                      tooltip: s('cancel'),
                      icon: const Icon(Symbols.close),
                      onPressed: () {
                        if (!_cancel!.isCompleted) _cancel!.complete();
                      })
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
                    Text(clock(DateTime.now().difference(since)), semanticsLabel: '${s('dm.recording')} ${clock(DateTime.now().difference(since))}'),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ExcludeSemantics(
                        child: ValueListenableBuilder(valueListenable: _heard, builder: (_, heard, _) => Waveform(levels: heard, color: cs.error, live: true)),
                      ),
                    ),
                    const SizedBox(width: 12),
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
                      // A long press offers the voice options, so it can't also show the name.
                      Tooltip(
                        message: s('dm.record_voice'),
                        triggerMode: TooltipTriggerMode.manual,
                        child: IconButton(icon: Icon(Symbols.mic, semanticLabel: s('dm.record_voice')), onPressed: _record, onLongPress: _voiceOptions),
                      ),
                  ]),
          ),
        ]),
      ),
      ),
    );
  }
}
