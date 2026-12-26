import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:html/parser.dart' as html;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/branding.dart';
import '../core/device_notes.dart';
import '../core/models.dart';
import '../core/outbox.dart';
import '../core/upload.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'file_drop.dart';
import 'file_preview.dart';
import 'forms.dart';
import 'suggest.dart';
import 'widgets.dart';

class _Attachment {
  final String path;
  Media? uploaded;
  String alt;
  Object? error;
  bool uploading = false;
  UploadStep? step;
  Completer<void>? _cancel;

  void stop() {
    if (_cancel?.isCompleted == false) _cancel!.complete();
  }

  /// The copy that is kept with the unfinished post.
  String? copy;

  Widget image({double? height}) {
    Widget none(_, _, _) => const ColoredBox(color: Colors.black26);
    final m = uploaded;
    return path.isEmpty && m != null && m.url.isNotEmpty
        ? NetImage(m.previewUrl ?? m.url, height: height, fit: BoxFit.cover, fallback: none(null, null, null))
        : Image.file(File(path), height: height, cacheWidth: 800, fit: BoxFit.cover, errorBuilder: none);
  }

  _Attachment(this.path) : alt = '';

  /// Media already on the server, from a draft: there is no local file.
  _Attachment.remote(Media this.uploaded)
      : path = '',
        alt = uploaded.description ?? '';

  _Attachment.waiting(OutboxFile f)
      : path = f.path ?? '',
        copy = f.path,
        alt = f.alt {
    if (f.mediaId != null) uploaded = Media(id: f.mediaId!, type: f.type ?? 'unknown', url: '');
  }

  String get kind => switch (uploaded?.type) {
        null || 'unknown' => LocalMedia.kindOf(path),
        'gifv' => 'image',
        final type => type,
      };

  LocalMedia get media => LocalMedia(path, url: uploaded?.url ?? '', kind: kind);
}

/// The account tier's limits, fetched once per account.
final _limitsCache = <String, ComposeLimits>{};

/// The composer, laid out like the web's PostComposer.svelte: context rows,
/// your avatar beside the text, media with alt text, poll, schedule and
/// self-delete; the toolbar media · poll · schedule · self-delete · emoji ·
/// MD · visibility · NSFW; then the count, "save draft" and Post.
class ComposeScreen extends StatefulWidget {
  final Post? replyTo;

  /// The id of the image of [replyTo] this answers; null for the whole post.
  final String? image;

  /// Quote this post (sent as `quote_id`).
  final Post? quote;

  /// Edit this post of yours (PUT /statuses/:id) instead of writing a new one.
  final Post? editing;

  /// Text to start with, such as "@someone ".
  final String? initialText;

  /// public, followers or direct; the account's default when null.
  final String? initialVisibility;

  /// A server draft to go on with; what it answers, quotes and attaches comes
  /// loaded in [replyTo], [quote] and [draftMedia].
  final Draft? draft;
  final List<Media> draftMedia;

  /// The group or page to post in, instead of the profile.
  final PostTarget? target;

  /// A post that waits to be sent, to change first. It is replaced when this
  /// one is sent or kept; see [ComposeScreen.forWaiting].
  final OutboxItem? waiting;

  /// Photos and videos to attach, such as those shared from another app.
  final List<String> initialFiles;
  const ComposeScreen({super.key, this.replyTo, this.image, this.quote, this.editing, this.initialText, this.initialVisibility, this.draft, this.draftMedia = const [], this.target, this.waiting, this.initialFiles = const []});

  factory ComposeScreen.forWaiting(OutboxItem item) {
    final d = item.data;
    Post? post(String k) => d[k] is Map ? Post.fromJson((d[k] as Map).cast()) : null;
    final name = '${d['_target'] ?? ''}';
    return ComposeScreen(
      waiting: item,
      replyTo: post('_reply'),
      image: d['target_media_id'],
      quote: post('_quote'),
      target: d['group_id'] != null
          ? PostTarget.group(d['group_id'], name)
          : d['page_id'] != null
              ? PostTarget.page(d['page_id'], name)
              : null,
    );
  }

  /// The text of a post's HTML, with paragraphs and line breaks kept.
  static String plainText(String h) {
    final doc = html.parseFragment(h.replaceAll(RegExp(r'<br\s*/?>'), '\n').replaceAll('</p>', '</p>\n\n'));
    return doc.text?.trim() ?? '';
  }

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final _text = TextEditingController();
  final _cw = TextEditingController();
  final _focus = FocusNode();
  bool _nsfw = false;
  bool _sending = false;
  late String _vis;
  final _files = <_Attachment>[];
  ComposeLimits _limits = const ComposeLimits();

  // Poll: null while there is none.
  List<TextEditingController>? _poll;
  bool _pollMultiple = false;
  Duration _pollDuration = const Duration(days: 1);

  DateTime? _scheduledAt;
  Duration? _expiresIn;
  bool _markdown = true;
  String? _draftId;

  /// The unfinished post as kept on the device, and what it held.
  late int? _savedId = widget.waiting?.id;
  late final String _account;
  String _last = '';
  Timer? _saveTimer;
  bool _saving = false;
  int _forgotten = 0;

  /// Lets the server notice a post it already has.
  final _key = Outbox.newKey();

  // @ and # suggestions.

  static const _pollDurations = [Duration(hours: 1), Duration(hours: 6), Duration(days: 1), Duration(days: 3), Duration(days: 7)];
  static const _expiryChoices = [Duration(hours: 1), Duration(hours: 6), Duration(days: 1), Duration(days: 3), Duration(days: 7), Duration(days: 30)];

  bool get _editing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final r = widget.replyTo;
    _vis = r == null ? (widget.target != null || widget.quote != null ? 'public' : context.read<AppState>().caps.visibility) : (r.visibility == 'public' || r.visibility == 'unlisted' ? 'public' : r.visibility);
    if (r != null) {
      final me = context.read<AppState>().active?.accountId;
      if (r.account.id != me) _text.text = '${r.account.acct} ';
      if (r.spoilerText != null) {
        _nsfw = true;
        _cw.text = r.spoilerText!;
      }
    }
    if (widget.initialText != null) _text.text = widget.initialText!;
    if (widget.initialFiles.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _attach(widget.initialFiles));
    if (widget.initialVisibility != null) _vis = widget.initialVisibility!;
    final e = widget.editing;
    if (e != null) {
      _vis = e.visibility;
      _text.text = ComposeScreen.plainText(e.contentHtml);
      if (e.sensitive || e.spoilerText != null) {
        _nsfw = true;
        _cw.text = e.spoilerText ?? '';
      }
    }
    final d = widget.draft;
    if (d != null) {
      _draftId = d.id;
      _text.text = d.content;
      _vis = d.visibility;
      _nsfw = d.sensitive || d.spoilerText != null;
      _cw.text = d.spoilerText ?? '';
      _files.addAll(widget.draftMedia.map(_Attachment.remote));
      if (d.pollOptions.isNotEmpty) {
        _poll = [for (final o in d.pollOptions) TextEditingController(text: o)];
        while (_poll!.length < 2) {
          _poll!.add(TextEditingController());
        }
        _pollMultiple = d.pollMultiple;
        final left = d.pollExpiresAt?.difference(d.updatedAt);
        if (left != null) {
          _pollDuration = _pollDurations.reduce((a, b) => (a - left).abs() <= (b - left).abs() ? a : b);
        }
      }
      // A time that has passed would publish at once: choose a new one.
      if (d.scheduledAt?.isAfter(DateTime.now()) ?? false) _scheduledAt = d.scheduledAt;
    }
    final w = widget.waiting;
    if (w != null) {
      final d = w.data;
      _draftId = d['_draft'];
      _text.text = w.text;
      _vis = d['visibility'];
      _nsfw = d['sensitive'] == true;
      _cw.text = d['spoiler_text'] ?? '';
      _markdown = d['markdown'] != false;
      _files.addAll(w.files.map(_Attachment.waiting));
      if (d['options'] is List) {
        _poll = [for (final o in d['options'] as List) TextEditingController(text: '$o')];
        _pollMultiple = d['multiple_choice'] == true;
        _pollDuration = Duration(seconds: d['poll_seconds']);
      }
      final at = DateTime.tryParse('${d['scheduled_at']}')?.toLocal();
      if (at?.isAfter(DateTime.now()) ?? false) _scheduledAt = at;
      if (d['expires_in'] is int) _expiresIn = Duration(seconds: d['expires_in']);
    }
    _text.addListener(() => setState(() {}));
    _loadLimits();
    _account = context.read<AppState>().active!.key;
    _last = _snapshot();
  }

  /// Every change goes through here, so none is missed.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (_editing || _sending) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), _saveHere);
  }

  // ---- Kept on the device while writing ---------------------------------------

  Map<String, dynamic> get _body => Api.postBody(
        content: _text.text.trim(),
        visibility: _vis,
        sensitive: _nsfw,
        spoiler: _nsfw ? _cw.text.trim() : null,
        parentId: widget.replyTo?.id,
        quoteId: widget.quote?.id,
        target: widget.target,
        pollOptions: _poll == null ? null : _pollOptions,
        pollMultiple: _pollMultiple,
        pollDuration: _pollDuration,
        scheduledAt: _scheduledAt,
        expiresIn: _expiresIn,
        markdown: _limits.markdown == 'none' ? null : _markdown,
        image: widget.image,
        language: context.read<AppState>().caps.language,
      );

  String get _thread {
    final r = widget.replyTo;
    return r == null ? 'posts' : 'post:${r.rootId ?? r.id}';
  }

  Map<String, dynamic> _keptData(Map<String, dynamic> body) =>
      {...body, '_reply': ?widget.replyTo?.raw, '_quote': ?widget.quote?.raw, '_target': ?widget.target?.name, '_draft': ?_draftId};

  List<OutboxFile> get _keptFiles =>
      [for (final a in _files) OutboxFile(path: a.copy ?? (a.path.isEmpty ? null : a.path), alt: a.alt, mediaId: a.uploaded?.id, type: a.uploaded?.type)];

  String _snapshot() => jsonEncode([_body, for (final a in _files) [a.path, a.alt, a.uploaded?.id]]);

  /// True when what is written is on the device.
  Future<bool> _saveHere() async {
    if (_saving) {
      _saveTimer = Timer(const Duration(seconds: 1), _saveHere);
      return false;
    }
    final now = _snapshot();
    if (!_hasContent) {
      _forget();
      return false;
    }
    if (now == _last) return _savedId != null;
    _saving = true;
    final run = _forgotten;
    final files = [..._files];
    try {
      final item = await Outbox.keepUnfinished(id: _savedId, account: _account, thread: _thread, data: _keptData(_body), files: _keptFiles, key: _key);
      if (run != _forgotten) {
        Outbox.remove(item.id); // sent or discarded meanwhile
        return false;
      }
      _savedId = item.id;
      _last = now;
      for (final (i, a) in files.indexed) {
        a.copy = item.files[i].path;
      }
      return true;
    } catch (e) {
      debugPrint('keep unfinished: $e');
      return false;
    } finally {
      _saving = false;
    }
  }

  /// Sent, saved elsewhere or discarded: nothing to continue.
  void _forget() {
    _saveTimer?.cancel();
    _forgotten++;
    _last = _snapshot();
    final id = _savedId;
    _savedId = null;
    for (final a in _files) {
      if (a.copy != a.path) a.copy = null;
    }
    if (id != null) Outbox.remove(id);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _text.dispose();
    _cw.dispose();
    _focus.dispose();
    for (final a in _files) {
      a.stop();
    }
    for (final c in _poll ?? const <TextEditingController>[]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadLimits() async {
    final app = context.read<AppState>();
    final key = app.active!.key;
    final cached = _limitsCache[key];
    if (cached != null) {
      _limits = cached;
      return;
    }
    try {
      final l = await app.api.composeLimits();
      _limitsCache[key] = l;
      if (!mounted) return;
      final same = _snapshot() == _last;
      setState(() => _limits = l);
      if (same) _last = _snapshot(); // the limits are no change to the post
    } catch (_) {
      // Keep the defaults: the server still enforces its own limits.
    }
  }

  void _insert(String s) {
    final sel = _text.selection;
    final at = sel.isValid ? sel.baseOffset : _text.text.length;
    final end = sel.isValid ? sel.extentOffset : _text.text.length;
    final text = _text.text.replaceRange(at, end, s);
    _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at + s.length));
  }

  // ---- Media ------------------------------------------------------------------

  Future<void> _pick() async {
    final s = S.of(context);
    if (_poll != null) return toast(context, s('pollsMediaExclusive'));
    final res = await FilePicker.pickFiles(type: FileType.media);
    await _attach([for (final f in res) ?f.path]);
  }

  Future<void> _pickAudio() async {
    final s = S.of(context);
    if (_poll != null) return toast(context, s('pollsMediaExclusive'));
    final res = await FilePicker.pickFiles(type: FileType.audio);
    await _attach([for (final f in res) ?f.path]);
  }

  /// Adds files up to the server's limit, and starts uploading them.
  Future<void> _attach(List<String> paths) async {
    if (!mounted) return;
    final s = S.of(context);
    final room = _limits.media - _files.length;
    final picked = [for (final p in paths) _Attachment(p)];
    if (picked.length > room && mounted) toast(context, s.f('maxMedia', {'max': _limits.media}));
    final add = picked.take(room.clamp(0, picked.length)).toList();
    setState(() => _files.addAll(add));
    for (final a in add) {
      _upload(a);
    }
  }

  Future<void> _upload(_Attachment a) async {
    final api = context.read<AppState>().api;
    setState(() {
      a.uploading = true;
      a.step = null;
      a.error = null;
    });
    final cancel = a._cancel = Completer<void>();
    try {
      final m = await api.uploadMedia(a.path, description: a.alt, cancel: cancel.future, onProgress: (p) {
        if (mounted) setState(() => a.step = p);
      });
      if (mounted) setState(() => a.uploaded = m);
    } catch (e) {
      if (mounted) setState(() => a.error = e);
    } finally {
      if (mounted) setState(() => a.uploading = false);
    }
  }

  Future<void> _editAlt(_Attachment a) async {
    final s = S.of(context);
    final c = TextEditingController(text: a.alt);
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(s('describeImage')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: a.image(height: 140)),
          const SizedBox(height: 12),
          AutoDirection(
            controller: c,
            builder: (dir) => TextField(controller: c, textDirection: dir, autofocus: true, maxLines: 4, minLines: 2, maxLength: 1500),
          ),
          Text(s('altHint'), style: Theme.of(d).textTheme.bodySmall),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(s('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: Text(s('done'))),
        ],
      ),
    );
    if (v == null || !mounted) return;
    setState(() => a.alt = v);
    final id = a.uploaded?.id;
    if (id != null) context.read<AppState>().api.setMediaDescription(id, v).catchError((_) {});
  }

  // ---- Poll, schedule, expiry ---------------------------------------------

  void _togglePoll() {
    final s = S.of(context);
    if (_poll != null) {
      for (final c in _poll!) {
        c.dispose();
      }
      return setState(() => _poll = null);
    }
    if (_files.isNotEmpty) return toast(context, s('pollsMediaExclusive'));
    setState(() => _poll = [TextEditingController(), TextEditingController()]);
  }

  Future<void> _pickSchedule() async {
    final s = S.of(context);
    if (_scheduledAt != null) {
      final keep = await showModalBottomSheet<bool>(
        context: context,
        useRootNavigator: true,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Symbols.edit_calendar), title: Text(s('schedulePost')), onTap: () => Navigator.pop(c, true)),
            ListTile(leading: const Icon(Symbols.send), title: Text(s('cancelSchedule')), onTap: () => Navigator.pop(c, false)),
          ]),
        ),
      );
      if (keep == false) return setState(() => _scheduledAt = null);
      if (keep == null) return;
    }
    if (!mounted) return;
    final at = await pickScheduleTime(context, _scheduledAt);
    if (at != null && mounted) setState(() => _scheduledAt = at);
  }

  Future<void> _pickExpiry() async {
    final s = S.of(context);
    final allowed = _expiryChoices.where((d) => d >= _limits.expiryMin && d <= _limits.expiryMax).toList();
    final v = await showModalBottomSheet<Duration?>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(s('selfDelete'), style: Theme.of(c).textTheme.titleMedium),
          ListTile(
            leading: Icon(_expiresIn == null ? Symbols.radio_button_checked : Symbols.radio_button_unchecked),
            title: Text(s('noSelfDelete')),
            onTap: () => Navigator.pop(c, Duration.zero),
          ),
          for (final d in allowed)
            ListTile(
              leading: Icon(_expiresIn == d ? Symbols.radio_button_checked : Symbols.radio_button_unchecked),
              title: Text(_durLabel(s, d)),
              onTap: () => Navigator.pop(c, d),
            ),
        ]),
      ),
    );
    if (v == null) return;
    setState(() => _expiresIn = v == Duration.zero ? null : v);
  }

  static String _durLabel(S s, Duration d) => switch (d.inHours) {
        1 => s('dur_1h'),
        6 => s('dur_6h'),
        24 => s('dur_1d'),
        72 => s('dur_3d'),
        168 => s('dur_7d'),
        720 => s('dur_30d'),
        _ => '${d.inHours}${s('hour')}',
      };

  Future<void> _emoji() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .6),
      builder: (c) => const _EmojiPicker(),
    );
    if (picked != null) _insert(picked);
    _focus.requestFocus();
  }

  // ---- Sending ----------------------------------------------------------------

  bool get _hasContent => _text.text.trim().isNotEmpty || _files.isNotEmpty;

  List<String> get _pollOptions => [for (final c in _poll ?? const <TextEditingController>[]) if (c.text.trim().isNotEmpty) c.text.trim()];

  Future<List<String>> _mediaIds() async {
    final ids = <String>[];
    for (final a in _files) {
      if (a.uploaded == null) await _upload(a);
      if (a.uploaded == null) throw a.error ?? Exception('upload');
      ids.add(a.uploaded!.id);
    }
    return ids;
  }

  Future<void> _send() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final text = _text.text.trim();
    if (!_hasContent) return;
    if (_vis == 'direct' && !text.contains('@')) return toast(context, s('directNeedsMention'));
    if (_poll != null && _pollOptions.length < 2) return;
    setState(() => _sending = true);
    _saveTimer?.cancel();
    final body = _body;
    var tried = false;
    try {
      final ids = await _mediaIds();
      final e = widget.editing;
      if (e != null) {
        await app.api.editPost(e.id, content: text, spoiler: _nsfw ? _cw.text.trim() : null, mediaIds: [...e.media.map((m) => m.id), ...ids]);
        if (mounted) Navigator.pop(context, true);
        return;
      }
      tried = true;
      if (_savedId != null) Outbox.markTried(_savedId!);
      await app.api.sendPost(body, mediaIds: ids, mediaTypes: [for (final a in _files) a.uploaded!.type], key: _key);
      _forget();
      if (widget.replyTo != null) SeenPosts.mark(app.active, widget.replyTo!.id);
      // Published: the draft it came from is done. Failing to delete it must
      // not look like a failed post.
      if (_draftId != null) app.api.deleteDraft(_draftId!).catchError((_) {});
      if (!mounted) return;
      toast(context, _scheduledAt != null ? s('postScheduled') : s('postPublished'));
      Navigator.pop(context, true);
    } catch (e) {
      if (!_editing && noAnswer(e) && await _keep(app.active!.key, body, tried: tried && !Outbox.neverLeft(e))) {
        if (!mounted) return;
        toast(context, s('outboxKept'));
        Navigator.pop(context);
      } else if (mounted) {
        toast(context, '${s('publishFailed')}\n${errorText(s, e)}');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Without a connection the post waits on the device.
  Future<bool> _keep(String account, Map<String, dynamic> body, {required bool tried}) async {
    try {
      await Outbox.add(account: account, kind: 'post', thread: _thread, data: _keptData(body), files: _keptFiles, key: _key, tried: tried);
      _forget();
      return true;
    } catch (e) {
      debugPrint('outbox add: $e');
      return false;
    }
  }

  Future<bool> _saveDraft() async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    if (!_hasContent) {
      toast(context, s('draftNeedsContent'));
      return false;
    }
    try {
      final ids = <String>[for (final a in _files) if (a.uploaded != null) a.uploaded!.id];
      _draftId = await api.saveDraft({
        'content': _text.text.trim(),
        'spoiler_text': _nsfw ? _cw.text.trim() : null,
        'sensitive': _nsfw,
        'visibility': _vis,
        'media_ids': ids,
        'parent_id': widget.replyTo?.id,
        'quote_id': widget.quote?.id,
        'scheduled_at': _scheduledAt?.toUtc().toIso8601String(),
        // Without these, a draft for a group would come back as a profile post.
        'group_id': widget.target?.groupId,
        'page_id': widget.target?.pageId,
        // Sent even when there is no poll: an update keeps what isn't named.
        'poll_options': _poll == null ? null : _pollOptions,
        'poll_multiple': _poll != null && _pollMultiple,
        'poll_expires_at': _poll == null ? null : DateTime.now().add(_pollDuration).toUtc().toIso8601String(),
      }, id: _draftId);
      if (!mounted) return true;
      _forget();
      toast(context, s('draftSaved'));
      return true;
    } catch (e) {
      if (mounted && noAnswer(e) && await _saveHere()) {
        if (mounted) toast(context, s('draftOnDevice'));
        return true;
      }
      if (mounted) toast(context, errorText(S.of(context), e));
      return false;
    }
  }

  /// Closing with unsaved text asks first: keep writing, save, or discard.
  Future<bool> _confirmClose() async {
    if (_editing) return true;
    if (!_hasContent) {
      _forget();
      return true;
    }
    final s = S.of(context);
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(s('discardTitle')),
        content: Text(s('discardBody')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 'keep'), child: Text(s('keepWriting'))),
          TextButton(onPressed: () => Navigator.pop(c, 'draft'), child: Text(s('saveDraft'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error, foregroundColor: Theme.of(c).colorScheme.onError),
            onPressed: () => Navigator.pop(c, 'discard'),
            child: Text(s('discardClose')),
          ),
        ],
      ),
    );
    if (v == 'draft') return _saveDraft();
    if (v == 'discard') _forget();
    return v == 'discard';
  }

  // ---- Build ------------------------------------------------------------------

  IconData _visIcon(String v) => switch (v) {
        'followers' || 'private' => Symbols.lock,
        'direct' => Symbols.mail,
        _ => Symbols.public,
      };

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final ex = BrandExtras.of(context);
    final app = context.read<AppState>();
    final me = app.active!;
    final r = widget.replyTo;
    final used = _text.text.characters.length + (_nsfw ? _cw.text.characters.length : 0);
    final left = _limits.chars - used;
    final canSend = !_sending && left >= 0 && _hasContent && !_files.any((a) => a.uploading) && (_poll == null || _pollOptions.length >= 2);
    final hint = _editing
        ? s('whatsNew')
        : widget.quote != null
            ? s('quotePlaceholder')
            : widget.image != null
                ? s('commentOnImage')
            : r != null
                ? s.f('replyPlaceholder', {'handle': r.account.acct})
                : s('whatsNew');

    Widget tool(IconData icon, String tip, VoidCallback? onTap, {bool on = false}) => IconButton(
          tooltip: tip,
          onPressed: onTap,
          isSelected: on,
          icon: Icon(icon, size: 22),
          selectedIcon: Icon(icon, size: 22, fill: 1),
          color: on ? cs.primary : cs.onSurfaceVariant,
          visualDensity: VisualDensity.compact,
        );
    Widget textTool(String label, String tip, VoidCallback onTap, {required bool on}) => Tooltip(
          message: tip,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: on ? cs.primary.withValues(alpha: .14) : null,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: on ? cs.primary : cs.outlineVariant),
              ),
              child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: on ? cs.primary : cs.onSurfaceVariant)),
            ),
          ),
        );

    final target = widget.target;
    final body = ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
      if (target != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            Icon(target.groupId != null ? Symbols.groups : Symbols.description, size: 18, color: cs.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(s.f('postingTo', {'name': target.name}),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.primary), overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      if (r != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            Icon(Symbols.reply, size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Flexible(child: Text('${s('replyingTo')} ${r.account.acct}', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis)),
          ]),
        ),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Avatar(me.avatarUrl, size: 40, fallback: me.displayName ?? me.handle),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_nsfw)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(
                  controller: _cw,
                  textDirection: textDirectionOf(_cw.text),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(hintText: s('cwPlaceholder'), prefixIcon: Icon(Symbols.warning, color: ex.warning), isDense: true),
                ),
              ),
            TextField(
              controller: _text,
              textDirection: textDirectionOf(_text.text),
              focusNode: _focus,
              autofocus: true,
              maxLines: null,
              minLines: 5,
              keyboardType: TextInputType.multiline,
              style: const TextStyle(fontSize: 17, height: 1.5),
              decoration: InputDecoration(
                hintText: hint,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: const EdgeInsets.only(top: 8),
              ),
            ),
          ]),
        ),
      ]),
      if (widget.quote != null)
        Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Symbols.format_quote, size: 18, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.quote!.account.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(ComposeScreen.plainText(widget.quote!.contentHtml), maxLines: 4, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
      if (_files.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [for (final a in _files) _mediaTile(a, cs, s)]),
            for (final a in _files)
              if (a.uploading)
                Text(uploadText(s, a.step), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))
              else if (a.error != null)
                Text(errorText(s, a.error!), style: TextStyle(fontSize: 12.5, color: cs.error)),
            if (_limits.imageMb != null && _limits.videoMb != null)
              Text(s.f('uploadLimits', {'image': _limits.imageMb!, 'video': _limits.videoMb!}), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ]),
        ),
      if (_poll != null) _pollEditor(cs, s),
      if (_scheduledAt != null)
        _infoRow(Symbols.schedule, s.f('willPublish', {'date': formatWhen(context, _scheduledAt!)}), () => setState(() => _scheduledAt = null), cs),
      if (_expiresIn != null)
        _infoRow(Symbols.auto_delete, s.f('selfDeleteAfter', {'d': _durLabel(s, _expiresIn!)}), () => setState(() => _expiresIn = null), cs),
    ]);

    final toolbar = Container(
      decoration: BoxDecoration(color: cs.surfaceContainerLowest, border: Border(top: BorderSide(color: cs.outlineVariant))),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SuggestBar(_text),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              tool(Symbols.image, s('addMedia'), _files.length >= _limits.media || _editing ? null : _pick),
              if (!_editing && context.select((AppState a) => a.caps.voice)) tool(Symbols.audio_file, s('addAudio'), _files.length >= _limits.media ? null : _pickAudio),
              if (!_editing) tool(Symbols.bar_chart, _poll == null ? s('addPoll') : s('removePoll'), _togglePoll, on: _poll != null),
              if (!_editing && _limits.schedule) tool(Symbols.schedule, s('schedulePost'), _pickSchedule, on: _scheduledAt != null),
              if (!_editing && _limits.expiry) tool(Symbols.auto_delete, s('selfDelete'), _pickExpiry, on: _expiresIn != null),
              tool(Symbols.mood, s('insertEmoji'), _emoji),
              if (_limits.markdown != 'none') textTool('MD', _markdown ? s('markdownOn') : s('markdownOff'), () => setState(() => _markdown = !_markdown), on: _markdown),
              if (!_editing)
                PopupMenuButton<String>(
                  tooltip: s('visibility'),
                  initialValue: _vis,
                  onSelected: (v) => setState(() => _vis = v),
                  itemBuilder: (_) => [
                    for (final v in const ['public', 'followers', 'direct'])
                      PopupMenuItem(value: v, child: Row(children: [Icon(_visIcon(v), size: 20), const SizedBox(width: 10), Text(s('vis_$v'))])),
                  ],
                  child: Padding(padding: const EdgeInsets.all(8), child: Icon(_visIcon(_vis), size: 22, color: cs.onSurfaceVariant)),
                ),
              textTool('NSFW', _nsfw ? s('removeNsfw') : s('addNsfw'), () => setState(() => _nsfw = !_nsfw), on: _nsfw),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(children: [
              Text('$left', style: TextStyle(fontWeight: FontWeight.w600, color: left < 0 ? cs.error : cs.onSurfaceVariant)),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: _editing ? null : TextButton(onPressed: _sending ? null : _saveDraft, child: Text(_draftId == null ? s('saveDraft') : s('updateDraft'))),
                ),
              ),
              const SizedBox(width: 6),
              Opacity(
                opacity: canSend ? 1 : .5,
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: ex.gradient, borderRadius: BorderRadius.circular(99)),
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      disabledBackgroundColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white,
                      shadowColor: Colors.transparent,
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                    ),
                    onPressed: canSend ? _send : null,
                    child: _sending
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(_editing ? s('editPost') : (r == null ? s('post') : s('reply'))),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmClose() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        appBar: AppBar(
          backgroundColor: cs.surfaceContainerLowest,
          leading: IconButton(
            tooltip: s('closeComposer'),
            icon: const Icon(Symbols.close),
            onPressed: () async {
              if (await _confirmClose() && context.mounted) Navigator.pop(context);
            },
          ),
          title: Text(_editing
              ? s('editPost')
              : widget.quote != null
                  ? s('quotePost')
                  : r == null
                      ? s('compose')
                      : s.f('replyTo', {'name': r.account.name})),
        ),
        // On a computer, files can be dropped here or pasted with Ctrl+V.
        body: FileDrop(
          enabled: !_editing && _poll == null && _files.length < _limits.media,
          onFiles: _attach,
          child: Column(children: [Expanded(child: ContentWidth(child: body)), toolbar]),
        ),
      ),
    );
  }

  Widget _mediaTile(_Attachment a, ColorScheme cs, S s) => SizedBox(
        width: 104,
        height: 104,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(fit: StackFit.expand, children: [
            Semantics(
              button: true,
              label: s('previewFile'),
              child: GestureDetector(onTap: () => showFilePreview(context, a.media), child: FileThumb(a.media)),
            ),
            if (a.uploading)
              IgnorePointer(
                  child: ColoredBox(
                color: const Color(0x66000000),
                child: Center(
                  child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white, backgroundColor: Colors.white24, value: a.step == null || a.step!.done >= a.step!.total ? null : a.step!.percent / 100),
                ),
              )),
            if (a.error != null)
              ColoredBox(
                color: const Color(0x99000000),
                child: IconButton(onPressed: () => _upload(a), icon: const Icon(Symbols.refresh, color: Colors.white), tooltip: s('retry')),
              ),
            PositionedDirectional(
              top: 4,
              end: 4,
              child: _round(Symbols.close, () {
                a.stop();
                setState(() => _files.remove(a));
              }, s('delete')),
            ),
            if (a.kind == 'image')
              PositionedDirectional(
                bottom: 4,
                start: 4,
                child: GestureDetector(
                  onTap: () => _editAlt(a),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: a.alt.isEmpty ? const Color(0xAA000000) : cs.primary, borderRadius: BorderRadius.circular(6)),
                    child: const Text('ALT', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
          ]),
        ),
      );

  Widget _round(IconData icon, VoidCallback onTap, String tip) => Tooltip(
        message: tip,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(color: Color(0xAA000000), shape: BoxShape.circle),
            child: Icon(icon, size: 16, color: Colors.white),
          ),
        ),
      );

  Widget _pollEditor(ColorScheme cs, S s) {
    final opts = _poll!;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < opts.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: opts[i],
                  textDirection: textDirectionOf(opts[i].text),
                  maxLength: 100,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(hintText: s.f('pollOption', {'n': i + 1}), counterText: '', isDense: true),
                ),
              ),
              if (opts.length > 2)
                IconButton(
                  onPressed: () => setState(() => opts.removeAt(i).dispose()),
                  icon: const Icon(Symbols.close, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
            ]),
          ),
        if (opts.length < _limits.pollOptions)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => opts.add(TextEditingController())),
              icon: const Icon(Symbols.add, size: 18),
              label: Text(s('addOption')),
            ),
          ),
        Row(children: [
          Text('${s('duration')}: ', style: TextStyle(color: cs.onSurfaceVariant)),
          DropdownButton<Duration>(
            value: _pollDuration,
            underline: const SizedBox(),
            onChanged: (v) => setState(() => _pollDuration = v ?? _pollDuration),
            items: [for (final d in _pollDurations) DropdownMenuItem(value: d, child: Text(_durLabel(s, d)))],
          ),
          const Spacer(),
          Text(s('multipleChoice')),
          Checkbox(value: _pollMultiple, onChanged: (v) => setState(() => _pollMultiple = v ?? false)),
        ]),
      ]),
    );
  }

  Widget _infoRow(IconData icon, String text, VoidCallback onClear, ColorScheme cs) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          Icon(icon, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600))),
          IconButton(onPressed: onClear, icon: const Icon(Symbols.close, size: 18), visualDensity: VisualDensity.compact),
        ]),
      );
}

/// A date and time, in the reader's own format.
String formatWhen(BuildContext context, DateTime t) {
  final l = MaterialLocalizations.of(context);
  return '${l.formatMediumDate(t)} ${l.formatTimeOfDay(TimeOfDay.fromDateTime(t))}';
}

/// Asks for the day and time a post goes out; null when cancelled.
Future<DateTime?> pickScheduleTime(BuildContext context, DateTime? current) async {
  final now = DateTime.now();
  final initial = current != null && current.isAfter(now) ? current : now.add(const Duration(hours: 1));
  final day = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 365)), initialDate: initial);
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
  if (time == null) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  // The server wants it at least a few minutes ahead.
  return at.isBefore(now.add(const Duration(minutes: 5))) ? now.add(const Duration(minutes: 6)) : at;
}

/// Common emojis, then the server's own (inserted as :shortcode:).
class _EmojiPicker extends StatefulWidget {
  const _EmojiPicker();
  @override
  State<_EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<_EmojiPicker> {
  static const _common = [
    '😀', '😃', '😄', '😁', '😆', '😅', '😂', '🤣', '😊', '😇', '🙂', '😉', '😍', '🥰', '😘', '😋', '😜', '🤪', '🤗', '🤔', //
    '🤭', '🤫', '😐', '😏', '😒', '🙄', '😬', '😌', '😔', '😴', '😷', '🤒', '🥵', '🥶', '😎', '🤓', '🧐', '😕', '😟', '😮', //
    '😲', '😳', '🥺', '😢', '😭', '😱', '😖', '😣', '😞', '😩', '😫', '😤', '😡', '🤬', '💀', '🤡', '👻', '👽', '🤖', '💩', //
    '👍', '👎', '👏', '🙌', '👐', '🤝', '🙏', '✌️', '🤞', '👌', '🤌', '👋', '💪', '👀', '🫶', '❤️', '🧡', '💛', '💚', '💙', //
    '💜', '🖤', '🤍', '💔', '❣️', '💯', '✨', '🔥', '⭐', '🌟', '🎉', '🎊', '🎁', '🌹', '🌸', '🌙', '☀️', '🌍', '☕', '🍵', //
    '📌', '📷', '🎵', '📚', '💡', '✅', '❌', '⚠️', '❓', '❗', //
  ];

  Future<List<(String, String)>>? _custom;

  @override
  void initState() {
    super.initState();
    _custom = context.read<AppState>().api.customEmojis().catchError((_) => <(String, String)>[]);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return FutureBuilder<List<(String, String)>>(
      future: _custom,
      builder: (c, snap) {
        final custom = snap.data ?? const [];
        Widget grid(List<Widget> items) => GridView.extent(
              maxCrossAxisExtent: 48,
              padding: const EdgeInsets.all(8),
              children: items,
            );
        final common = grid([
          for (final e in _common)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => Navigator.pop(context, e),
              child: Center(child: Text(e, style: const TextStyle(fontSize: 26))),
            ),
        ]);
        if (custom.isEmpty) return Column(children: [Text(s('insertEmoji'), style: Theme.of(context).textTheme.titleMedium), Expanded(child: common)]);
        return DefaultTabController(
          length: 2,
          child: Column(children: [
            TabBar(tabs: [Tab(text: s('emojiCommon')), Tab(text: s('emojiCustom'))]),
            Expanded(
              child: TabBarView(children: [
                common,
                grid([
                  for (final (code, url) in custom)
                    Tooltip(
                      message: ':$code:',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => Navigator.pop(context, ':$code: '),
                        child: Padding(padding: const EdgeInsets.all(6), child: NetImage(url, fit: BoxFit.contain)),
                      ),
                    ),
                ]),
              ]),
            ),
          ]),
        );
      },
    );
  }
}
