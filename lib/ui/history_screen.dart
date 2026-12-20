import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/device_notes.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'forms.dart';
import 'post_card.dart';
import 'widgets.dart';

typedef _Seen = ({List<(Post, DateTime)> posts, int missing});

/// The posts of the last day that were opened, reacted to or answered here.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final _list = GlobalKey<LoadedState<_Seen>>();

  Future<_Seen> _load() async {
    final app = context.read<AppState>();
    final seen = await SeenPosts.read(app.active!);
    if (seen.isEmpty) return (posts: const <(Post, DateTime)>[], missing: 0);
    final byId = {for (final p in await app.api.postsByIds([for (final (id, _) in seen) id])) p.id: p};
    final posts = [for (final (id, at) in seen) if (byId[id] case final p?) (p, at)];
    return (posts: posts, missing: seen.length - posts.length);
  }

  Future<void> _clear() async {
    final s = S.of(context);
    final session = context.read<AppState>().active!;
    if (!await confirm(context, s('seenClearConfirm'), s('seenClear'))) return;
    await SeenPosts.clear(session);
    await _list.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    Widget note(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(text, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        );
    return Scaffold(
      appBar: AppBar(title: Text(s('seenHistory')), actions: [
        IconButton(tooltip: s('seenClear'), icon: const Icon(Symbols.delete_sweep), onPressed: _clear),
      ]),
      body: ContentWidth(
        child: Loaded<_Seen>(
          key: _list,
          load: _load,
          builder: (c, v, _) => ListView(children: [
            note(s('seenNote')),
            if (v.missing > 0) note(s.f('seenMissing', {'n': v.missing})),
            if (v.posts.isEmpty && v.missing == 0) Notice(icon: Symbols.history, text: s('seenEmpty')),
            for (final (p, at) in v.posts) ...[
              note(ago(s, at)),
              PostCard(key: ValueKey(p.id), post: p, onDeleted: () => _list.currentState?.reload()),
            ],
            const SizedBox(height: 24),
          ]),
        ),
      ),
    );
  }
}
