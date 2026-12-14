import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/notify.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'post_card.dart';
import 'post_screen.dart';
import 'profile_screen.dart';
import 'timeline.dart';
import 'widgets.dart';

class NotificationsView extends StatelessWidget {
  final GlobalKey<PagedListState<AppNotification>>? listKey;
  const NotificationsView({super.key, this.listKey});

  IconData _icon(String type) => switch (type) {
        'mention' || 'reply' => Icons.alternate_email,
        'boost' || 'reblog' => Icons.repeat,
        'favourite' || 'reaction' => Icons.favorite,
        'follow' || 'follow_request' => Icons.person_add,
        'poll' || 'poll_ended' => Icons.poll,
        'quote' => Icons.format_quote,
        'update' => Icons.edit,
        'group_invite' => Icons.groups,
        'page_invite' => Icons.flag,
        _ => Icons.notifications,
      };

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return PagedList<AppNotification>(
      key: listKey,
      load: (m) => app.api.notifications(maxId: m),
      onLoaded: (items) {
        // Opening the list counts as seen: the background check won't repeat them.
        if (items.isNotEmpty && app.active != null) Notify.markSeen(app.active!, items.first.id);
      },
      itemBuilder: (c, n, _) {
        final title = Notify.titleFor(s, n);
        final body = Notify.bodyFor(n);
        void open() {
          if (n.post != null) {
            Navigator.push(c, MaterialPageRoute(builder: (_) => PostScreen(postId: n.post!.id, initial: n.post)));
          } else if (n.account != null) {
            Navigator.push(c, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: n.account!.id, initial: n.account)));
          }
        }

        // Mentions and replies show the full post, like other clients.
        if ((n.type == 'mention' || n.type == 'reply') && n.post != null) {
          return PostCard(key: ValueKey('n${n.id}'), post: n.post!);
        }
        return Card(
          color: n.read ? null : cs.primaryContainer.withValues(alpha: .35),
          child: ListTile(
            onTap: open,
            leading: Stack(clipBehavior: Clip.none, children: [
              Avatar(n.account?.avatarUrl, fallback: n.account?.name ?? '?'),
              PositionedDirectional(
                end: -4,
                bottom: -4,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: cs.primary,
                  child: n.reaction != null && reactions.containsKey(n.reaction)
                      ? Text(reactions[n.reaction]!, style: const TextStyle(fontSize: 11))
                      : Icon(_icon(n.type), size: 13, color: cs.onPrimary),
                ),
              ),
            ]),
            title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: body.isEmpty ? null : Text(body, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Text(ago(s, n.createdAt), style: Theme.of(c).textTheme.bodySmall),
          ),
        );
      },
    );
  }
}

/// Notifications as their own page (opened from the bell or the More sheet,
/// as on the web), with "mark all read".
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _list = GlobalKey<PagedListState<AppNotification>>();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.read<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: Text(s('notifications')),
        actions: [
          IconButton(
            tooltip: s('markAllRead'),
            icon: const Icon(Icons.done_all),
            onPressed: () async {
              await app.api.markAllRead().catchError((_) {});
              _list.currentState?.refresh();
            },
          ),
        ],
      ),
      body: NotificationsView(listKey: _list),
    );
  }
}
