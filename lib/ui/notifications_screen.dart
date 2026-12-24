import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/branding.dart';
import '../core/filters.dart';
import '../core/live.dart';
import '../core/models.dart';
import '../core/notify.dart';
import '../core/outbox.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'account_settings.dart';
import 'forms.dart';
import 'groups_screen.dart';
import 'messages_screen.dart';
import 'pages_screen.dart';
import 'post_actions.dart';
import 'post_screen.dart';
import 'profile_screen.dart';
import 'takedowns_screen.dart';
import 'timeline.dart';
import 'verification_screen.dart';
import 'widgets.dart';

/// The web's notification tabs and the types each one asks for
/// (frontend/src/routes/(app)/notifications/+page.svelte).
const _tabs = <(String, List<String>?)>[
  ('all', null),
  ('tabMentions', ['mention', 'mention_everyone']),
  ('tabReplies', ['reply', 'quote']),
  ('tabFollows', ['follow', 'follow_request']),
  ('tabReactions', ['favourite', 'reaction', 'boost']),
];

/// One list of notifications, optionally of some [types] only.
class NotificationsView extends StatelessWidget {
  final GlobalKey<PagedListState<AppNotification>>? listKey;
  final List<String>? types;
  const NotificationsView({super.key, this.listKey, this.types});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final account = app.active?.key, name = ['notifications', ...?types].join(' ');
    return PagedList<AppNotification>(
      key: listKey,
      idOf: (n) => n.id,
      initial: [
        if (account != null)
          for (final j in (Outbox.kept(account, name) as List?) ?? const []) AppNotification.fromJson((j as Map).cast()),
      ],
      load: (m) async {
        final page = await app.api.notifications(maxId: m, types: types);
        if (m == null && account != null) Outbox.keep(account, name, [for (final n in page.items) ?n.raw]);
        return page;
      },
      onLoaded: (items) {
        // Opening the list counts as seen: the background check won't repeat them.
        if (types == null && items.isNotEmpty && app.active != null) Notify.markSeen(app.active!, items.first.id);
      },
      empty: Padding(
        padding: const EdgeInsets.all(48),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Symbols.notifications_none, size: 48, color: cs.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(s('caughtUp'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(s('caughtUpHint'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
      ),
      itemBuilder: (c, n, _) => NotificationRow(key: ValueKey('n${n.id}'), n: n),
    );
  }
}

/// A row as on the web (NotificationItem.svelte): the actor's avatar with a
/// coloured type badge (or the reaction's emoji), "name action", a snippet
/// or thumbnail of the post, the time, and a dot while unread.
class NotificationRow extends StatefulWidget {
  final AppNotification n;
  const NotificationRow({super.key, required this.n});
  @override
  State<NotificationRow> createState() => _NotificationRowState();
}

class _NotificationRowState extends State<NotificationRow> {
  AppNotification get n => widget.n;

  (IconData, Color) _badge(ColorScheme cs, BrandExtras ex) => switch (n.type) {
        'follow' || 'follow_request' => (Symbols.person_add, ex.info),
        'favourite' => (Symbols.favorite, cs.error),
        'reaction' => (Symbols.thumb_up, ex.warning),
        'boost' || 'reblog' => (Symbols.cached, ex.success),
        'mention' => (Symbols.alternate_email, cs.primary),
        'mention_everyone' => (Symbols.campaign, cs.primary),
        'reply' => (Symbols.chat_bubble, cs.primary),
        'quote' => (Symbols.format_quote, cs.primary),
        'poll' || 'poll_ended' => (Symbols.bar_chart, cs.onSurfaceVariant),
        'update' => (Symbols.edit, cs.onSurfaceVariant),
        'group_invite' || 'group_application' => (Symbols.groups, cs.onSurfaceVariant),
        'page_invite' => (Symbols.flag, cs.onSurfaceVariant),
        'moderation_takedown' => (Symbols.gavel, cs.error),
        'verification_approved' => (Symbols.verified, ex.success),
        'verification_rejected' => (Symbols.cancel, cs.error),
        _ => (Symbols.notifications, cs.onSurfaceVariant),
      };

  void _open() {
    if (!n.read) {
      setState(() => n.read = true);
      context.read<AppState>().api.markRead(n.id).then((_) => NotificationsScreen.read.value++, onError: (_) {});
    }
    openNotification(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final ex = BrandExtras.of(context);
    final (icon, color) = _badge(cs, ex);
    final glyph = n.type == 'reaction' ? n.reaction : null;

    // "{name} reacted to your post", with the name in bold.
    final key = 'n_${n.type}';
    final template = s.t(key) == key ? s.t('n_other') : s.t(key);
    final name = n.account?.name ?? '';
    final parts = template.split('{name}');
    final line = Text.rich(
      TextSpan(children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i > 0) TextSpan(text: name, style: const TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: parts[i]),
        ],
      ]),
      style: const TextStyle(fontSize: 14, height: 1.4),
    );

    final post = n.post;
    final filter = post == null ? null : filterFor(post, context.select((AppState a) => a.filters), 'notifications');
    if (filter?.hide ?? false) return const SizedBox.shrink();
    final text = filter != null
        ? s.f('filteredBy', {'phrase': filter.phrase})
        : post == null ? '' : Notify.bodyFor(n).replaceAll(RegExp(r'\s+'), ' ').trim();
    final media = filter != null ? null : post?.media.firstOrNull;
    Widget? preview;
    if (text.isNotEmpty) {
      preview = Text(text.length > 60 ? '${text.substring(0, 60).trimRight()}…' : text,
          maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant));
    } else if (media != null) {
      final thumb = media.previewUrl ?? media.url;
      preview = ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 56,
          height: 56,
          child: media.type == 'audio'
              ? ColoredBox(color: cs.surfaceContainerHigh, child: Icon(Symbols.graphic_eq, color: cs.onSurfaceVariant))
              : Stack(fit: StackFit.expand, children: [
                  NetImage(thumb, width: 56, height: 56, fit: BoxFit.cover),
                  if (media.type == 'video') const Center(child: Icon(Symbols.play_arrow, fill: 1, color: Colors.white)),
                ]),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: n.read ? Colors.transparent : cs.primary.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Stack(clipBehavior: Clip.none, children: [
                  // The row opens the notification, and the account from there:
                  // a screen reader gets one target, not a second small one.
                  GestureDetector(
                    excludeFromSemantics: true,
                    onTap: n.account == null
                        ? null
                        : () => Navigator.push(
                            context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: n.account!.id, initial: n.account))),
                    child: Avatar(n.account?.avatarUrl, size: 40, fallback: name.isEmpty ? '?' : name),
                  ),
                  PositionedDirectional(
                    end: 0,
                    bottom: 0,
                    child: Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: glyph != null ? cs.surfaceContainerLowest : color,
                        border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                      ),
                      child: glyph != null
                          ? ReactionGlyph(glyph, size: 11)
                          : Icon(icon, size: 11, fill: 1, color: Colors.white),
                    ),
                  ),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  line,
                  if (preview != null) Padding(padding: const EdgeInsets.only(top: 4), child: preview),
                  const SizedBox(height: 4),
                  Text(ago(s, n.createdAt), style: TextStyle(fontSize: 12, color: ex.textTertiary)),
                ]),
              ),
              if (!n.read)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 8, top: 6),
                  child: Container(width: 8, height: 8, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Opens what [n] is about: the post, conversation, group or profile. From the
/// list and from a system notification alike.
void openNotification(BuildContext context, AppNotification n) => openNotificationTarget(context,
    type: n.type, targetType: n.targetType, targetId: n.targetId, postId: n.post?.id, account: n.account);

/// The same from what a push said, when the notification itself can't be had.
void openNotificationTarget(BuildContext context, {String? type, String? targetType, String? targetId, String? postId, Account? account}) {
  final target = targetId;
  final Widget? page = switch (type) {
    'follow_request' => const FollowRequestsPage(),
    'page_invite' => const PagesScreen(),
    'moderation_takedown' => const TakedownsPage(),
    'verification_approved' || 'verification_rejected' => const VerificationPage(),
    _ when target != null && targetType == 'group' => GroupScreen(id: target),
    _ when target != null && targetType == 'conversation' => ChatScreen(id: target),
    _ when target != null && targetType == 'page' => SocialPageScreen(id: target),
    _ => null,
  };
  final post = postId ?? (target != null && (targetType == 'post' || targetType == 'status') ? target : null);
  if (page != null) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  } else if (post != null) {
    Navigator.push(context, PostScreen.route(post));
  } else if (account != null) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: account.id, initial: account)));
  } else if (target != null && (targetType == 'identity' || targetType == 'account')) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: target)));
  } else {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen()));
  }
}

/// Notifications as their own page (opened from the bell or the More sheet,
/// as on the web): "mark all read" and the filter tabs.
class NotificationsScreen extends StatefulWidget {
  /// Told each time they are marked as read here, so the counts can follow.
  final VoidCallback? onSeen;

  /// Grows when one notification is marked as read, wherever it was opened.
  static final read = ValueNotifier<int>(0);
  const NotificationsScreen({super.key, this.onSeen});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _lists = [for (final _ in _tabs) GlobalKey<PagedListState<AppNotification>>()];
  StreamSubscription<LiveEvent>? _live;

  late final AppState _app = context.read<AppState>();

  /// Opening the page is "I saw them", as on the website: the counts go to
  /// zero, while the rows keep their dot until opened. [quiet] leaves out the
  /// message when the server can't be told.
  Future<void> _markAllNow() async {
    await _markAll(quiet: false);
    for (final k in _lists) {
      k.currentState?.refresh();
    }
  }

  Future<void> _markAll({bool quiet = true}) async {
    try {
      await _app.api.markAllRead();
    } catch (e) {
      if (!quiet && mounted) toast(context, errorText(S.of(context), e));
      return;
    }
    widget.onSeen?.call();
  }

  @override
  void initState() {
    super.initState();
    _markAll();
    _live = _app.live.events.where((e) => e.name == 'notification' && e.map.isNotEmpty).listen((e) {
      for (var i = 0; i < _tabs.length; i++) {
        final types = _tabs[i].$2;
        if (types != null && !types.contains(e.map['type'])) continue;
        // A fresh object for each tab: opening a row marks it as read.
        _lists[i].currentState?.addLive(AppNotification.fromJson(e.map));
      }
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    // What came in while the page was open was seen too.
    _markAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return DefaultTabController(
      length: _tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s('notifications')),
          actions: [
            // With large text the words leave the title no room: the icon
            // stays, and says them to a long press or a screen reader.
            if (MediaQuery.textScalerOf(context).scale(14) > 18)
              IconButton(tooltip: s('markAllRead'), icon: const Icon(Symbols.done_all), onPressed: _markAllNow)
            else
              TextButton.icon(icon: const Icon(Symbols.done_all, size: 18), label: Text(s('markAllRead')), onPressed: _markAllNow),
            const SizedBox(width: 4),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final t in _tabs) Tab(text: s(t.$1))],
          ),
        ),
        body: TabBarView(children: [
          for (var i = 0; i < _tabs.length; i++) NotificationsView(listKey: _lists[i], types: _tabs[i].$2),
        ]),
      ),
    );
  }
}
