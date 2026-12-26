import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'forms.dart';
import 'widgets.dart';

// The web's Drafts and Scheduled pages (frontend/src/routes/(app)/drafts and
// scheduled): cards with what will be posted, and what can be done with it.

Future<bool> _confirm(BuildContext context, String text) async {
  final s = S.of(context);
  final cs = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(s('keepIt'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
              onPressed: () => Navigator.pop(c, true),
              child: Text(s('delete')),
            ),
          ],
        ),
      ) ==
      true;
}

/// Loads a whole list, then shows a card per item.
class _CardList<T> extends StatefulWidget {
  final String title, empty;
  final IconData emptyIcon;
  final Future<List<T>> Function() load;
  final Widget Function(BuildContext context, T item, _CardListState<T> list) card;
  const _CardList({super.key, required this.title, required this.empty, required this.emptyIcon, required this.load, required this.card});
  @override
  State<_CardList<T>> createState() => _CardListState<T>();
}

class _CardListState<T> extends State<_CardList<T>> {
  List<T>? _items;
  Object? _error;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final l = await widget.load();
      if (mounted) {
        setState(() {
          _items = l;
          _error = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      // A failed refresh keeps the list that is already there.
      _items == null ? setState(() => _error = e) : toast(context, errorText(S.of(context), e));
    }
  }

  /// Deletes after asking; the card goes only once the server agreed.
  Future<void> delete(T item, String question, Future<void> Function() call) async {
    if (!await _confirm(context, question)) return;
    try {
      await call();
      if (!mounted) return;
      setState(() => _items?.remove(item));
      toast(context, S.of(context)('done'));
    } catch (e) {
      if (mounted) toast(context, errorText(S.of(context), e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final items = _items;
    final Widget body;
    if (items == null) {
      body = _error == null
          ? const Center(child: CircularProgressIndicator())
          : Notice(
              icon: Symbols.cloud_off,
              text: '${s('error')}\n${errorText(s, _error!)}',
              onRetry: () {
                setState(() => _error = null);
                reload();
              });
    } else {
      body = RefreshIndicator(
        onRefresh: reload,
        child: ContentWidth(
          child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(12, 8, 12, 80), children: [
            if (items.isEmpty) Notice(icon: widget.emptyIcon, text: widget.empty),
            for (final it in items)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLowest,
                  border: Border.all(color: cs.outlineVariant),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: widget.card(context, it, this),
              ),
          ]),
        ),
      );
    }
    return Scaffold(appBar: AppBar(title: Text(widget.title)), body: body);
  }
}

String _visLabel(S s, String v) => switch (v) {
      'private' => s('vis_followers'),
      'public' || 'followers' || 'direct' => s('vis_$v'),
      _ => v,
    };

class DraftsScreen extends StatelessWidget {
  const DraftsScreen({super.key});

  /// Opens the draft in the composer, with the post it answers or quotes
  /// and its media. What was deleted since is left out, and said.
  Future<void> _resume(BuildContext context, Draft d, _CardListState<Draft> list) async {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    final root = Navigator.of(context, rootNavigator: true);
    var gone = false;
    Future<T?> part<T>(String? id, Future<T> Function(String) get) async {
      if (id == null) return null;
      try {
        return await get(id);
      } on ApiException catch (e) {
        if (e.status != 404) rethrow;
        gone = true;
        return null;
      }
    }

    try {
      final (parent, quote, media) = await (
        part(d.parentId, api.getPost),
        part(d.quoteId, api.getPost),
        Future.wait([for (final id in d.mediaIds) part(id, api.media)]),
      ).wait;
      if (!context.mounted) return;
      if (gone) toast(context, s('draftPartsGone'));
      await root.push<bool>(MaterialPageRoute(
        builder: (_) => ComposeScreen(draft: d, replyTo: parent, quote: quote, target: d.target, draftMedia: [...media.nonNulls]),
        fullscreenDialog: true,
      ));
      if (list.mounted) list.reload();
    } catch (e) {
      if (context.mounted) toast(context, '${s('error')}\n${errorText(s, e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return _CardList<Draft>(
      title: s('drafts'),
      empty: s('noDrafts'),
      emptyIcon: Symbols.edit_note,
      load: api.drafts,
      card: (context, d, list) {
        final cs = Theme.of(context).colorScheme;
        final small = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
        final text = d.content.trim();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (d.target != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Icon(d.target!.groupId != null ? Symbols.groups : Symbols.description, size: 16, color: cs.primary),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(s.f('postingTo', {'name': d.target!.name}),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.primary), overflow: TextOverflow.ellipsis),
                ),
              ]),
            ),
          if (d.spoilerText != null) Text('CW: ${d.spoilerText}', style: small.copyWith(fontWeight: FontWeight.w600)),
          Text(text.isEmpty ? s('draftEmpty') : text, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 1.5)),
          const SizedBox(height: 6),
          Text(
            [
              _visLabel(s, d.visibility),
              ago(s, d.updatedAt),
              if (d.mediaIds.isNotEmpty) s.f('draftMedia', {'n': d.mediaIds.length}),
              if (d.pollOptions.isNotEmpty) s('poll'),
              if (d.scheduledAt != null) s.f('willPublish', {'date': formatWhen(context, d.scheduledAt!)}),
            ].join(' · '),
            style: small,
          ),
          Row(children: [
            FilledButton(onPressed: () => _resume(context, d, list), child: Text(s('resume'))),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => list.delete(d, s('deleteDraftConfirm'), () => api.deleteDraft(d.id)),
              child: Text(s('delete'), style: TextStyle(color: cs.error)),
            ),
          ]),
        ]);
      },
    );
  }
}

class ScheduledScreen extends StatelessWidget {
  const ScheduledScreen({super.key});

  Future<void> _edit(BuildContext context, ScheduledPost p, _CardListState<ScheduledPost> list) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _EditScheduled(post: p),
    );
    if (ok == true && list.mounted) list.reload();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return _CardList<ScheduledPost>(
      title: s('scheduled'),
      empty: s('noScheduled'),
      emptyIcon: Symbols.schedule,
      load: api.scheduledPosts,
      card: (context, p, list) {
        final cs = Theme.of(context).colorScheme;
        final small = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (p.spoilerText != null) Text('CW: ${p.spoilerText}', style: small.copyWith(fontWeight: FontWeight.w600)),
          Text(p.content.isEmpty ? s('draftEmpty') : p.content, maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 1.5)),
          const SizedBox(height: 8),
          Row(children: [
            Icon(Symbols.schedule, size: 16, color: cs.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text('${p.scheduledAt == null ? '—' : formatWhen(context, p.scheduledAt!)} · ${_visLabel(s, p.visibility)}', style: small),
            ),
          ]),
          Row(children: [
            TextButton.icon(onPressed: () => _edit(context, p, list), icon: const Icon(Symbols.edit, size: 18), label: Text(s('edit'))),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () => list.delete(p, s('deleteScheduledConfirm'), () => api.deleteScheduled(p.id)),
              icon: Icon(Symbols.delete, size: 18, color: cs.error),
              label: Text(s('delete'), style: TextStyle(color: cs.error)),
            ),
          ]),
        ]);
      },
    );
  }
}

/// Text and time of a scheduled post: all the server lets change.
class _EditScheduled extends StatefulWidget {
  final ScheduledPost post;
  const _EditScheduled({required this.post});
  @override
  State<_EditScheduled> createState() => _EditScheduledState();
}

class _EditScheduledState extends State<_EditScheduled> {
  late final _text = TextEditingController(text: widget.post.content);
  late DateTime? _at = widget.post.scheduledAt;
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final api = context.read<AppState>().api;
    setState(() => _saving = true);
    try {
      await api.updateScheduled(widget.post.id, content: _text.text.trim(), at: _at == widget.post.scheduledAt ? null : _at);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      // A snack bar would be under this sheet.
      showDialog<void>(context: context, builder: (c) => AlertDialog(content: Text(errorText(S.of(c), e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(s('editScheduled'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(controller: _text, textDirection: textDirectionOf(_text.text), minLines: 3, maxLines: 8, onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final at = await pickScheduleTime(context, _at);
                if (at != null && mounted) setState(() => _at = at);
              },
              icon: const Icon(Symbols.edit_calendar, size: 18),
              label: Text(_at == null ? s('schedulePost') : formatWhen(context, _at!)),
            ),
            const SizedBox(height: 8),
            FilledButton(onPressed: _saving || _text.text.trim().isEmpty ? null : _save, child: Text(s('save'))),
          ]),
        ),
      ),
    );
  }
}
