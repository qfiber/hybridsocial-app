import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../core/social.dart';
import 'forms.dart';
import 'widgets.dart';

typedef _Gone = ({String id, String name, String? picture, String? handle});

/// Deleted groups, or [pages], and bringing one back. The server allows this to
/// its staff only: an owner whose group was removed appeals instead.
class DeletedScreen extends StatelessWidget {
  final bool pages;
  const DeletedScreen({super.key, required this.pages});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: Text(s(pages ? 'deletedPages' : 'deletedGroups'))),
      body: ContentWidth(
        child: Loaded<List<_Gone>>(
          load: () async => pages
              ? [for (final p in await api.deletedPages()) (id: p.id, name: p.name, picture: p.avatarUrl, handle: p.handle)]
              : [for (final g in await api.deletedGroups()) (id: g.id, name: g.name, picture: g.avatarUrl, handle: null)],
          builder: (c, list, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(s('deletedHint'), style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant, height: 1.5)),
              ),
              if (list.isEmpty) Notice(icon: Symbols.restore_from_trash, text: s('deletedNone')),
              for (final x in list)
                ListTile(
                  key: ValueKey(x.id),
                  leading: Avatar(x.picture, size: 40, fallback: x.name),
                  title: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: x.handle == null ? null : Text('@${x.handle}', textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: TextButton(
                    onPressed: () async {
                      if (!await confirm(c, s.f('restoreConfirm', {'name': isolated(x.name)}), s('restore'), danger: false) || !c.mounted) return;
                      await attempt(c, () => pages ? api.restorePage(x.id) : api.restoreGroup(x.id), done: s('restored'));
                      reload();
                    },
                    child: Text(s('restore')),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
