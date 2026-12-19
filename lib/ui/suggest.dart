import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/social.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'widgets.dart';

/// Completes the @name or #tag being typed in [controller]: a row to tap over
/// the keyboard, gone when there is nothing to offer. "@" alone offers the
/// people the account follows; those come first for a name too.
class SuggestBar extends StatefulWidget {
  final TextEditingController controller;
  const SuggestBar(this.controller, {super.key});

  static final _token = RegExp(r'(?:^|\s)(@[\p{L}\p{N}_.@-]*|#[\p{L}\p{N}_.@-]+)$', unicode: true);

  /// What is being typed before the cursor, with its @ or #.
  static String? tokenIn(TextEditingValue v) {
    final sel = v.selection;
    if (!sel.isValid || !sel.isCollapsed) return null;
    return _token.firstMatch(v.text.substring(0, sel.baseOffset))?.group(1);
  }

  /// [v] with the token replaced by [value] and a space after it.
  static TextEditingValue complete(TextEditingValue v, String value) {
    final t = tokenIn(v);
    if (t == null) return v;
    final end = v.selection.baseOffset, start = end - t.length;
    return TextEditingValue(
      text: '${v.text.substring(0, start)}$value ${v.text.substring(end)}',
      selection: TextSelection.collapsed(offset: start + value.length + 1),
    );
  }

  @override
  State<SuggestBar> createState() => _SuggestBarState();
}

class _SuggestBarState extends State<SuggestBar> {
  String? _token;
  List<Account> _people = const [];
  List<String> _tags = const [];
  Timer? _timer;
  Future<List<Account>>? _near;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _timer?.cancel();
    super.dispose();
  }

  void _changed() {
    final t = SuggestBar.tokenIn(widget.controller.value);
    if (t == _token) return;
    _token = t;
    _timer?.cancel();
    if (t == null || (t.startsWith('@') ? _tags : _people).isNotEmpty) _show(t);
    if (t == null) return;
    if (t.startsWith('@')) _offer(t, const []);
    if (t.length > 1) _timer = Timer(const Duration(milliseconds: 250), () => _find(t));
  }

  void _show(String? t, {List<Account> people = const [], List<String> tags = const []}) {
    if (!mounted || t != _token || (people.isEmpty && tags.isEmpty && _people.isEmpty && _tags.isEmpty)) return;
    setState(() {
      _people = people;
      _tags = tags;
    });
  }

  /// The people already around who match, then those the server [found].
  Future<void> _offer(String t, List<Account> found) async {
    final app = context.read<AppState>();
    final me = app.active!.accountId;
    final near = await (_near ??= peopleNear(app.api, me).catchError((_) => const <Account>[]));
    final q = t.substring(1).toLowerCase(), seen = {me};
    _show(t, people: [
      for (final a in [...near.where((a) => _starts(a, q)), ...found])
        if (seen.add(a.id)) a,
    ].take(10).toList());
  }

  /// The handle, or a word of the name, starts with [q].
  static bool _starts(Account a, String q) =>
      a.acct.toLowerCase().startsWith('@$q') || a.name.toLowerCase().startsWith(q) || a.name.toLowerCase().split(RegExp(r'\s+')).any((w) => w.startsWith(q));

  Future<void> _find(String t) async {
    final Api api = context.read<AppState>().api;
    try {
      if (t.startsWith('@')) {
        final found = await api.findAccounts(t.substring(1));
        if (mounted) await _offer(t, found);
      } else {
        _show(t, tags: await api.suggestTags(t.substring(1)));
      }
    } catch (_) {
      // Only a help: without it the name is typed in full.
    }
  }

  void _pick(String value) => widget.controller.value = SuggestBar.complete(widget.controller.value, value);

  @override
  Widget build(BuildContext context) {
    if (_people.isEmpty && _tags.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(spacing: 6, children: [
        for (final a in _people)
          ActionChip(
            key: ValueKey(a.id),
            avatar: Avatar(a.avatarUrl, size: 24, fallback: a.name),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                Flexible(child: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Flexible(child: Text(a.acct, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
              ]),
            ),
            onPressed: () => _pick(a.acct),
          ),
        for (final t in _tags) ActionChip(label: Text(t, textDirection: TextDirection.ltr), onPressed: () => _pick(t)),
      ]),
    );
  }
}
