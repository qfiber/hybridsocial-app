import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/image_cache.dart';
import '../core/branding.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'media_viewer.dart';
import 'post_screen.dart';
import 'profile_screen.dart';
import 'timeline.dart';
import 'widgets.dart';

/// The platform's seven reactions (backend Reaction @valid_types).
const reactions = {
  'like': '👍',
  'love': '❤️',
  'care': '🤗',
  'lol': '😂',
  'wow': '😮',
  'sad': '😢',
  'angry': '😠',
};

/// Opens hashtags, mentions and posts of this server inside the app;
/// everything else in the browser.
void openLink(BuildContext context, Uri u) {
  final app = context.read<AppState>();
  final domain = app.active?.domain;
  final seg = u.pathSegments;
  if (u.host == domain && seg.length >= 2 && (seg[0] == 'tags' || seg[0] == 'tag')) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: seg[1])));
    return;
  }
  if (u.host == domain && seg.length == 2 && (seg[0] == 'post' || seg[0] == 'posts')) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => PostScreen(postId: seg[1])));
    return;
  }
  launchUrl(u, mode: LaunchMode.externalApplication);
}

class PostCard extends StatefulWidget {
  final Post post;
  final bool expanded; // the focused post on its own page
  final VoidCallback? onDeleted;
  const PostCard({super.key, required this.post, this.expanded = false, this.onDeleted});

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool _showCw = false;
  bool _busy = false;

  Post get p => widget.post;

  Future<void> _act(Future<Post?> Function() call, void Function() optimistic, void Function() undo) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      optimistic();
    });
    try {
      await call();
    } catch (e) {
      if (mounted) {
        setState(undo);
        toast(context, '$e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _boost() {
    final api = context.read<AppState>().api;
    final on = !p.isBoosted;
    _act(() => api.boost(p.id, on), () {
      p.isBoosted = on;
      p.boostCount += on ? 1 : -1;
    }, () {
      p.isBoosted = !on;
      p.boostCount -= on ? 1 : -1;
    });
  }

  void _bookmark() {
    final api = context.read<AppState>().api;
    final on = !p.isBookmarked;
    _act(() => api.bookmark(p.id, on), () => p.isBookmarked = on, () => p.isBookmarked = !on);
  }

  void _react(String? type) {
    final api = context.read<AppState>().api;
    final before = p.myReaction;
    final next = (type == null || type == before) ? null : type;
    _act(() => next == null ? api.unreact(p.id) : api.react(p.id, next), () {
      if (before == null && next != null) p.reactionCount++;
      if (before != null && next == null) p.reactionCount--;
      p.myReaction = next;
    }, () {
      if (before == null && next != null) p.reactionCount--;
      if (before != null && next == null) p.reactionCount++;
      p.myReaction = before;
    });
  }

  Future<void> _pickReaction() async {
    final type = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              for (final e in reactions.entries)
                IconButton.filledTonal(
                  isSelected: p.myReaction == e.key,
                  onPressed: () => Navigator.pop(c, e.key),
                  icon: Text(e.value, style: const TextStyle(fontSize: 28)),
                  tooltip: e.key,
                ),
            ],
          ),
        ),
      ),
    );
    if (type != null) _react(type);
  }

  Future<void> _more() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final mine = p.account.id == app.active?.accountId;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (p.url != null) ListTile(leading: const Icon(Icons.open_in_browser), title: Text(s('openInBrowser')), onTap: () => Navigator.pop(c, 'open')),
          if (p.url != null) ListTile(leading: const Icon(Icons.link), title: Text(s('copyLink')), onTap: () => Navigator.pop(c, 'copy')),
          if (mine) ListTile(leading: const Icon(Icons.delete_outline), title: Text(s('delete')), onTap: () => Navigator.pop(c, 'delete')),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'open':
        launchUrl(Uri.parse(p.url!), mode: LaunchMode.externalApplication);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: p.url!));
        if (mounted) toast(context, s('copied'));
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            content: Text(s('deleteConfirm')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(s('cancel'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(s('delete'))),
            ],
          ),
        );
        if (ok == true) {
          try {
            await app.api.deletePost(p.id);
            widget.onDeleted?.call();
          } catch (e) {
            if (mounted) toast(context, '$e');
          }
        }
    }
  }

  void _openProfile(Account a) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: a.id, initial: a)));

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final hasCw = p.spoilerText != null;
    final hideBody = hasCw && !_showCw;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: widget.expanded ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => PostScreen(postId: p.id, initial: p))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (p.boostedBy != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Icon(Icons.repeat, size: 16, color: cs.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(child: Text(s.f('boostedBy', {'name': p.boostedBy!.name}), style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant))),
                ]),
              ),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              GestureDetector(onTap: () => _openProfile(p.account), child: Avatar(p.account.avatarUrl, fallback: p.account.name)),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  onTap: () => _openProfile(p.account),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(child: Text(p.account.name, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                      if (p.account.isVerified) Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: Icon(Icons.verified, size: 16, color: cs.primary)),
                    ]),
                    Text(p.account.acct, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr),
                  ]),
                ),
              ),
              Tooltip(
                message: p.createdAt.toString().substring(0, 16),
                child: Row(children: [
                  if (p.visibility != 'public')
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 4),
                      child: Icon(p.visibility == 'direct' ? Icons.mail_outline : Icons.lock_outline, size: 14, color: cs.onSurfaceVariant),
                    ),
                  Text(ago(s, p.createdAt), style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
            ]),
            const SizedBox(height: 8),
            if (hasCw)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
                child: Row(children: [
                  Icon(Icons.warning_amber, size: 18, color: cs.onTertiaryContainer),
                  const SizedBox(width: 6),
                  Expanded(child: Text(p.spoilerText!, style: TextStyle(color: cs.onTertiaryContainer))),
                  TextButton(onPressed: () => setState(() => _showCw = !_showCw), child: Text(_showCw ? s('showLess') : s('showMore'))),
                ]),
              ),
            if (!hideBody) ...[
              if (p.contentHtml.isNotEmpty)
                widget.expanded
                    ? HtmlBody(p.contentHtml, onLink: (u) => openLink(context, u))
                    : Collapsible(child: HtmlBody(p.contentHtml, onLink: (u) => openLink(context, u))),
              if (p.media.isNotEmpty) _MediaGrid(media: p.media, sensitive: p.sensitive && !hasCw),
              if (p.quote != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: DecoratedBox(
                    decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(12)),
                    child: PostCard(post: p.quote!),
                  ),
                ),
            ],
            _actions(s, cs),
          ]),
        ),
      ),
    );
  }

  Widget _actions(S s, ColorScheme cs) {
    Widget count(int n) => n > 0 ? Text('$n') : const SizedBox.shrink();
    final r = p.myReaction;
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      TextButton.icon(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ComposeScreen(replyTo: p), fullscreenDialog: true)),
        icon: const Icon(Icons.chat_bubble_outline, size: 20),
        label: count(p.replyCount),
        style: TextButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
      ),
      Tooltip(
        message: p.isBoosted ? s('unboost') : s('boost'),
        child: TextButton.icon(
          onPressed: p.visibility == 'public' || p.visibility == 'unlisted' ? _boost : null,
          icon: Icon(Icons.repeat, size: 20, color: p.isBoosted ? BrandExtras.of(context).success : null),
          label: count(p.boostCount),
          style: TextButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
        ),
      ),
      Tooltip(
        message: s('like'),
        child: GestureDetector(
          onLongPress: _pickReaction,
          child: TextButton.icon(
            onPressed: () => r == null ? _react('like') : _react(null),
            icon: r == null
                ? const Icon(Icons.thumb_up_alt_outlined, size: 20)
                : Text(reactions[r] ?? r, style: const TextStyle(fontSize: 18)),
            label: count(p.reactionCount),
            style: TextButton.styleFrom(foregroundColor: r == null ? cs.onSurfaceVariant : cs.primary),
          ),
        ),
      ),
      IconButton(
        tooltip: s('like'),
        onPressed: _pickReaction,
        icon: const Icon(Icons.add_reaction_outlined, size: 20),
        color: cs.onSurfaceVariant,
      ),
      IconButton(
        tooltip: p.isBookmarked ? s('unbookmark') : s('bookmark'),
        onPressed: _bookmark,
        icon: Icon(p.isBookmarked ? Icons.bookmark : Icons.bookmark_border, size: 20),
        color: p.isBookmarked ? cs.primary : cs.onSurfaceVariant,
      ),
      IconButton(onPressed: _more, icon: const Icon(Icons.more_horiz, size: 20), color: cs.onSurfaceVariant),
    ]);
  }
}

class _MediaGrid extends StatefulWidget {
  final List<Media> media;
  final bool sensitive;
  const _MediaGrid({required this.media, required this.sensitive});
  @override
  State<_MediaGrid> createState() => _MediaGridState();
}

class _MediaGridState extends State<_MediaGrid> {
  late bool _hidden = widget.sensitive;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final m = widget.media;
    final one = m.length == 1;
    Widget tile(int i) {
      final it = m[i];
      final img = it.previewUrl ?? it.url;
      return GestureDetector(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MediaViewer(media: m, index: i))),
        child: Stack(fit: StackFit.expand, children: [
          if (it.isImage || it.type == 'video')
            CachedNetworkImage(cacheManager: AppImageCache.instance, imageUrl: img, fit: BoxFit.cover, errorWidget: (_, _, _) => const Icon(Icons.broken_image_outlined))
          else
            const ColoredBox(color: Colors.black12, child: Icon(Icons.audiotrack)),
          if (it.type == 'video' || it.type == 'gifv')
            const Center(child: Icon(Icons.play_circle_fill, size: 48, color: Colors.white70)),
        ]),
      );
    }

    Widget grid = one
        ? AspectRatio(aspectRatio: (m.first.aspect ?? 16 / 9).clamp(.6, 2.2), child: tile(0))
        : GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            children: [for (var i = 0; i < m.length && i < 4; i++) tile(i)],
          );

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(children: [
          grid,
          if (_hidden)
            Positioned.fill(
              child: GestureDetector(
                onTap: () => setState(() => _hidden = false),
                child: Container(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.visibility_off),
                    Text(s('sensitive')),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
