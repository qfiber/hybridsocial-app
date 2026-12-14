import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'widgets.dart';

class _Attachment {
  final String path;
  Media? uploaded;
  String alt = '';
  Object? error;
  _Attachment(this.path);
}

class ComposeScreen extends StatefulWidget {
  final Post? replyTo;

  /// Quote this post (sent as `quote_id`).
  final Post? quote;

  /// Edit this post of yours (PUT /statuses/:id) instead of writing a new one.
  final Post? editing;

  /// Text to start with, such as "@someone ".
  final String? initialText;
  const ComposeScreen({super.key, this.replyTo, this.quote, this.editing, this.initialText});
  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final _text = TextEditingController();
  final _cw = TextEditingController();
  bool _useCw = false;
  bool _sending = false;
  late String _vis;
  final _files = <_Attachment>[];

  @override
  void initState() {
    super.initState();
    final r = widget.replyTo;
    _vis = r == null ? 'public' : (r.visibility == 'public' ? 'public' : r.visibility);
    if (r != null) {
      final me = context.read<AppState>().active?.accountId;
      if (r.account.id != me) _text.text = '${r.account.acct} ';
      if (r.spoilerText != null) {
        _useCw = true;
        _cw.text = r.spoilerText!;
      }
    }
    if (widget.initialText != null) _text.text = widget.initialText!;
    final e = widget.editing;
    if (e != null) {
      _vis = e.visibility;
      _text.text = plainText(e.contentHtml);
      if (e.spoilerText != null) {
        _useCw = true;
        _cw.text = e.spoilerText!;
      }
    }
    _text.addListener(() => setState(() {}));
  }

  /// The text of a post's HTML, with paragraphs and line breaks kept.
  static String plainText(String h) {
    final doc = html.parseFragment(h.replaceAll(RegExp(r'<br\s*/?>'), '\n').replaceAll('</p>', '</p>\n\n'));
    return (doc.text ?? '').trim();
  }

  int get _limit => context.read<AppState>().server?.maxPostLength ?? 500;

  Future<void> _pick() async {
    final res = await FilePicker.pickFiles(type: FileType.media);
    setState(() {
      for (final f in res) {
        if (f.path != null && _files.length < 4) _files.add(_Attachment(f.path!));
      }
    });
  }

  Future<void> _send() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final text = _text.text.trim();
    if (text.isEmpty && _files.isEmpty) return;
    setState(() => _sending = true);
    try {
      final ids = <String>[];
      for (final a in _files) {
        a.uploaded ??= await app.api.uploadMedia(a.path, description: a.alt);
        ids.add(a.uploaded!.id);
      }
      final e = widget.editing;
      if (e != null) {
        await app.api.editPost(e.id, content: text, spoiler: _useCw ? _cw.text.trim() : null,
            mediaIds: [...e.media.map((m) => m.id), ...ids]);
        if (mounted) Navigator.pop(context, true);
        return;
      }
      await app.api.createPost(
        quoteId: widget.quote?.id,
        content: text,
        visibility: _vis,
        spoiler: _useCw ? _cw.text.trim() : null,
        parentId: widget.replyTo?.id,
        mediaIds: ids,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) toast(context, '${s('error')}: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final left = _limit - _text.text.characters.length - (_useCw ? _cw.text.characters.length : 0);
    final r = widget.replyTo;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.editing != null
            ? s('editPost')
            : widget.quote != null
                ? s('quotePost')
                : r == null
                    ? s('compose')
                    : s.f('replyTo', {'name': r.account.name})),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FilledButton(
              onPressed: _sending || left < 0 || (_text.text.trim().isEmpty && _files.isEmpty) ? null : _send,
              child: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(r == null ? s('post') : s('reply')),
            ),
          ),
        ],
      ),
      body: ContentWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_useCw)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(controller: _cw, decoration: InputDecoration(labelText: s('cw'), hintText: s('cwHint')), onChanged: (_) => setState(() {})),
            ),
          TextField(
            controller: _text,
            autofocus: true,
            maxLines: null,
            minLines: 6,
            keyboardType: TextInputType.multiline,
            decoration: InputDecoration(hintText: s('whatsNew')),
          ),
          if (widget.quote != null)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: cs.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.quote!.account.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(plainText(widget.quote!.contentHtml), maxLines: 4, overflow: TextOverflow.ellipsis),
              ]),
            ),
          if (_files.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final a in _files)
              Card(
                child: ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(File(a.path), width: 56, height: 56, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.movie_outlined)),
                  ),
                  title: TextField(
                    decoration: InputDecoration(hintText: s('altText'), isDense: true),
                    onChanged: (v) => a.alt = v,
                  ),
                  trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _files.remove(a))),
                ),
              ),
          ],
          const SizedBox(height: 8),
          Row(children: [
            IconButton(tooltip: s('addMedia'), onPressed: _files.length >= 4 ? null : _pick, icon: const Icon(Icons.add_photo_alternate_outlined)),
            IconButton(
              tooltip: s('cw'),
              isSelected: _useCw,
              onPressed: () => setState(() => _useCw = !_useCw),
              icon: const Icon(Icons.warning_amber_outlined),
            ),
            PopupMenuButton<String>(
              tooltip: s('visibility'),
              initialValue: _vis,
              onSelected: (v) => setState(() => _vis = v),
              itemBuilder: (_) => [
                for (final v in const ['public', 'followers', 'direct'])
                  PopupMenuItem(value: v, child: ListTile(leading: Icon(_visIcon(v)), title: Text(s('vis_$v')))),
              ],
              child: Padding(padding: const EdgeInsets.all(8), child: Icon(_visIcon(_vis))),
            ),
            const Spacer(),
            Text(left < 0 ? s.f('tooLong', {'n': _limit}) : '$left', style: TextStyle(color: left < 0 ? cs.error : cs.onSurfaceVariant)),
          ]),
        ]),
      ),
    );
  }

  IconData _visIcon(String v) => switch (v) {
        'followers' => Icons.lock_outline,
        'direct' => Icons.mail_outline,
        _ => Icons.public,
      };
}
