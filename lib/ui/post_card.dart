import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/branding.dart';
import '../core/hashtags.dart';
import '../core/image_cache.dart';
import '../core/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'media_viewer.dart';
import 'post_screen.dart';
import 'profile_screen.dart';
import 'timeline.dart';
import 'widgets.dart';

/// The platform's seven reactions, in the web's order and with its glyphs
/// (frontend/src/lib/components/post/PostActions.svelte reactionEmojis).
const reactions = {
  'like': '👍',
  'love': '❤️',
  'wow': '🤯',
  'care': '🥰',
  'angry': '😡',
  'sad': '😢',
  'lol': '😂',
};

/// Opens hashtags, mentions and posts of this server inside the app;
/// everything else in the browser.
void openLink(BuildContext context, Uri u) {
  final app = context.read<AppState>();
  final domain = app.active?.domain;
  final seg = u.pathSegments;
  if (seg.length >= 2 && (seg[0] == 'tags' || seg[0] == 'tag') && (u.host == domain || u.host.isEmpty)) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: seg[1])));
    return;
  }
  if (u.host == domain && seg.length == 2 && (seg[0] == 'post' || seg[0] == 'posts')) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => PostScreen(postId: seg[1])));
    return;
  }
  launchUrl(u, mode: LaunchMode.externalApplication);
}

/// A post, laid out like the web's PostCard on a phone
/// (frontend/src/lib/components/post/PostCard.svelte, PostActions.svelte):
/// a 44px round avatar at the start corner beside the header rows, the body
/// at full width, hashtags as chips, then the actions under a hairline.
class PostCard extends StatefulWidget {
  final Post post;
  final bool expanded; // the focused post on its own page
  final VoidCallback? onDeleted;
  const PostCard({super.key, required this.post, this.expanded = false, this.onDeleted});

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool _revealed = false;
  bool _busy = false;
  bool? _followed; // the Follow chip, after a tap
  late String _body = _bodyFor(widget.post);

  Post get p => widget.post;

  @override
  void didUpdateWidget(PostCard old) {
    super.didUpdateWidget(old);
    if (old.post.contentHtml != p.contentHtml || old.post.meta.tags.length != p.meta.tags.length) _body = _bodyFor(p);
  }

  /// With tags, the trailing hashtags leave the text: they become chips.
  static String _bodyFor(Post p) {
    if (p.meta.tags.isEmpty || p.contentHtml.isEmpty) return p.contentHtml;
    try {
      return stripTrailingHashtags(p.contentHtml);
    } catch (_) {
      return p.contentHtml;
    }
  }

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
    HapticFeedback.selectionClick();
    final type = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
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

  Future<void> _follow() async {
    final api = context.read<AppState>().api;
    setState(() => _followed = true);
    try {
      await api.follow(p.account.id, true);
    } catch (e) {
      if (mounted) {
        setState(() => _followed = null);
        toast(context, '$e');
      }
    }
  }

  Future<void> _more() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final mine = p.account.id == app.active?.accountId;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(p.isBookmarked ? Symbols.bookmark_remove : Symbols.bookmark),
            title: Text(p.isBookmarked ? s('unbookmark') : s('bookmark')),
            onTap: () => Navigator.pop(c, 'bookmark'),
          ),
          if (p.url != null) ListTile(leading: const Icon(Symbols.open_in_new), title: Text(s('openInBrowser')), onTap: () => Navigator.pop(c, 'open')),
          if (p.url != null) ListTile(leading: const Icon(Symbols.link), title: Text(s('copyLink')), onTap: () => Navigator.pop(c, 'copy')),
          if (mine)
            ListTile(
              leading: Icon(Symbols.delete, color: Theme.of(c).colorScheme.error),
              title: Text(s('delete'), style: TextStyle(color: Theme.of(c).colorScheme.error)),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'bookmark':
        _bookmark();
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

  void _openPost() => Navigator.push(context, MaterialPageRoute(builder: (_) => PostScreen(postId: p.id, initial: p)));

  void _reply() =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => ComposeScreen(replyTo: p), fullscreenDialog: true));

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final ex = BrandExtras.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final meta = p.meta;
    final hidden = (p.sensitive || p.spoilerText != null) && !_revealed;
    final tertiary = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ex.textTertiary);
    final secondary = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);

    // Header rows, beside the avatar.
    final header = <Widget>[
      if (meta.isPinned) _IconLine(icon: Symbols.push_pin, text: s('pinned'), style: tertiary),
      if (meta.trendingTag != null)
        GestureDetector(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: meta.trendingTag!))),
          child: _IconLine(icon: Symbols.trending_up, text: s.f('reasonTag', {'tag': meta.trendingTag!}), style: tertiary),
        )
      else if (meta.trendingAccount)
        _IconLine(icon: Symbols.trending_up, text: s('reasonAccount'), style: tertiary),
      Row(children: [
        Flexible(
          child: GestureDetector(
            onTap: () => _openProfile(p.account),
            child: Text(p.account.name,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis, maxLines: 1),
          ),
        ),
        if (p.account.isVerified)
          Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: Icon(Symbols.verified, size: 16, fill: 1, color: cs.primary)),
        if (meta.viewerFollowsAuthor == false) ...[
          const SizedBox(width: 8),
          _FollowChip(done: _followed == true, onTap: _followed == true ? null : _follow),
        ],
      ]),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(p.account.acct, style: secondary, textDirection: TextDirection.ltr),
        Text(' · ', style: secondary),
        Text(ago(s, p.createdAt), style: secondary),
        if (p.editedAt != null) Text(' ${s('editedMarker')}', style: TextStyle(fontSize: 12, color: ex.textTertiary)),
        if (p.visibility == 'private' || p.visibility == 'direct')
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: Icon(p.visibility == 'direct' ? Symbols.mail : Symbols.lock, size: 14, color: cs.onSurfaceVariant),
          ),
        if (meta.expiresAt != null)
          Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: Icon(Symbols.timer, size: 14, color: ex.textTertiary)),
      ]),
      if (meta.lastActivityAt != null && meta.lastActivityAt!.difference(p.createdAt).inMinutes >= 1)
        Text(s.f('lastReply', {'time': ago(s, meta.lastActivityAt!)}), style: TextStyle(fontSize: 12, color: ex.textTertiary)),
    ];

    final scope = meta.groupName ?? meta.pageName;
    final body = <Widget>[
      if (scope != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(99)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(meta.groupName != null ? Symbols.groups : Symbols.description, size: 14, color: cs.primary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${meta.groupName != null ? s('postedIn') : s('postedOn')} '),
                      TextSpan(text: scope, style: const TextStyle(fontWeight: FontWeight.w700)),
                    ]),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.primary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ]),
            ),
          ),
        ),
      if (meta.replyToAcct != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Icon(Symbols.reply, size: 14, color: cs.onSurfaceVariant),
            const SizedBox(width: 4),
            Flexible(
              child: Text('${s('replyingTo')} @${meta.replyToAcct}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      if (hidden)
        _NsfwCover(text: p.spoilerText ?? s('nsfwWarning'), onShow: () => setState(() => _revealed = true))
      else ...[
        if (_body.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _withCollapse(HtmlBody(
              _body,
              onLink: (u) => openLink(context, u),
              style: TextStyle(fontSize: 15, height: 1.6, color: cs.onSurface),
            )),
          ),
        if (meta.tags.isNotEmpty) _TagChips(tags: meta.tags),
        if (p.media.isNotEmpty) _MediaGrid(media: p.media),
        if (p.quote != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _QuoteCard(post: p.quote!),
          ),
        if (p.media.isEmpty && meta.card != null) _LinkPreview(card: meta.card!),
        if (p.sensitive || p.spoilerText != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => _revealed = false),
              icon: const Icon(Symbols.visibility_off, size: 16),
              label: Text(s('hideContent')),
            ),
          ),
      ],
    ];

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: dark
            ? null
            : const [
                BoxShadow(color: Color(0x0A191C1D), blurRadius: 2, offset: Offset(0, 1)),
                BoxShadow(color: Color(0x0D191C1D), blurRadius: 20, offset: Offset(0, 6)),
              ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.expanded ? null : _openPost,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 12, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Stack(children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 52),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: header),
                  ),
                ),
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  child: GestureDetector(
                    onTap: () => _openProfile(p.account),
                    child: Avatar(p.account.avatarUrl, size: 44, fallback: p.account.name),
                  ),
                ),
              ]),
              ...body,
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 4),
                child: Divider(height: 1, color: cs.outlineVariant),
              ),
              _actions(s, cs),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _withCollapse(Widget child) => widget.expanded ? child : Collapsible(child: child);

  Widget _actions(S s, ColorScheme cs) {
    final r = p.myReaction;
    final top = p.meta.reactions.take(3).toList();
    Widget count(int n) => n > 0 ? Text('$n', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)) : const SizedBox.shrink();
    Widget pill({required Widget icon, required int n, VoidCallback? onTap, VoidCallback? onLong, Color? color, String? tip}) {
      final w = InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        onLongPress: onLong,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: IconTheme.merge(
              data: IconThemeData(size: 20, color: color ?? cs.onSurfaceVariant),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: color ?? cs.onSurfaceVariant),
                child: Row(mainAxisSize: MainAxisSize.min, children: [icon, if (n > 0) const SizedBox(width: 6), count(n)]),
              ),
            ),
          ),
        ),
      );
      return tip == null ? w : Tooltip(message: tip, child: w);
    }

    final canBoost = p.visibility == 'public' || p.visibility == 'unlisted';
    return Row(children: [
      // Start group: like/react, comment, boost.
      pill(
        icon: r == null ? const Icon(Symbols.thumb_up) : Text(reactions[r] ?? '👍', style: const TextStyle(fontSize: 18)),
        n: p.reactionCount,
        color: r == null ? null : cs.error,
        onTap: () => r == null ? _react('like') : _react(null),
        onLong: _pickReaction,
        tip: s('like'),
      ),
      pill(
        icon: Icon(Symbols.chat_bubble, fill: p.replyCount > 0 ? 1 : 0, color: p.replyCount > 0 ? cs.primary : null),
        n: p.replyCount,
        onTap: widget.expanded ? _reply : _openPost,
        tip: s('reply'),
      ),
      pill(
        icon: const Icon(Symbols.cached),
        n: p.boostCount,
        color: p.isBoosted ? BrandExtras.of(context).success : null,
        onTap: canBoost ? _boost : null,
        tip: p.isBoosted ? s('unboost') : s('boost'),
      ),
      const Spacer(),
      // End group: top reactions, then the menu.
      if (top.isNotEmpty)
        GestureDetector(
          onTap: _pickReaction,
          child: SizedBox(
            height: 22,
            width: 18.0 + (top.length - 1) * 13,
            child: Stack(children: [
              for (var i = 0; i < top.length; i++)
                PositionedDirectional(
                  start: i * 13.0,
                  child: Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: cs.surfaceContainerHigh,
                      border: Border.all(color: cs.surfaceContainerLowest, width: 1.5),
                    ),
                    child: Text(reactions[top[i].$1] ?? '👍', style: const TextStyle(fontSize: 11)),
                  ),
                ),
            ]),
          ),
        ),
      IconButton(onPressed: _more, icon: const Icon(Symbols.more_horiz, size: 20), color: cs.onSurfaceVariant, tooltip: s('more')),
    ]);
  }
}

class _IconLine extends StatelessWidget {
  final IconData icon;
  final String text;
  final TextStyle style;
  const _IconLine({required this.icon, required this.text, required this.style});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(children: [
          Icon(icon, size: 14, color: style.color),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: style, overflow: TextOverflow.ellipsis)),
        ]),
      );
}

/// Outlined pill shown in Trending for authors the viewer doesn't follow.
class _FollowChip extends StatelessWidget {
  final bool done;
  final VoidCallback? onTap;
  const _FollowChip({required this.done, this.onTap});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final c = done ? BrandExtras.of(context).textTertiary : cs.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(99),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        decoration: BoxDecoration(border: Border.all(color: done ? cs.outline : cs.primary), borderRadius: BorderRadius.circular(99)),
        child: Text(done ? s('followingChip') : s('follow'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c)),
      ),
    );
  }
}

/// Every tag as a chip (13/600, primary on --color-secondary-container).
class _TagChips extends StatelessWidget {
  final List<String> tags;
  const _TagChips({required this.tags});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = BrandExtras.of(context).chip;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(spacing: 6, runSpacing: 6, children: [
        for (final t in tags)
          InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: t))),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
              child: Text('#$t', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.primary)),
            ),
          ),
      ]),
    );
  }
}

/// The NSFW / content-warning cover: badge, warning text, "show content".
class _NsfwCover extends StatelessWidget {
  final String text;
  final VoidCallback onShow;
  const _NsfwCover({required this.text, required this.onShow});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [cs.primary.withValues(alpha: .18), cs.primary.withValues(alpha: .06)]),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(99)),
          child: Text('NSFW', style: TextStyle(color: cs.onPrimary, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 8),
        Text(text, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurface)),
        const SizedBox(height: 10),
        FilledButton(onPressed: onShow, child: Text(s('showContent'))),
      ]),
    );
  }
}

/// A quoted post: a mini card inside the body.
class _QuoteCard extends StatelessWidget {
  final Post post;
  const _QuoteCard({required this.post});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PostScreen(postId: post.id, initial: post))),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Avatar(post.account.avatarUrl, size: 24, fallback: post.account.name),
            const SizedBox(width: 8),
            Flexible(child: Text(post.account.name, style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 6),
            Text(ago(s, post.createdAt), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ]),
          const SizedBox(height: 6),
          HtmlBody(post.contentHtml, onLink: (u) => openLink(context, u), style: TextStyle(fontSize: 14, height: 1.5, color: cs.onSurface)),
        ]),
      ),
    );
  }
}

/// Link preview, or a YouTube poster with a play button (web §3.8).
class _LinkPreview extends StatelessWidget {
  final LinkCard card;
  const _LinkPreview({required this.card});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tertiary = BrandExtras.of(context).textTertiary;
    final yt = card.youtubeId;
    void open() => launchUrl(Uri.parse(card.url), mode: LaunchMode.externalApplication);
    if (yt != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: GestureDetector(
            onTap: open,
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(fit: StackFit.expand, children: [
                CachedNetworkImage(
                  cacheManager: AppImageCache.instance,
                  imageUrl: card.image ?? 'https://img.youtube.com/vi/$yt/hqdefault.jpg',
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => const ColoredBox(color: Colors.black),
                ),
                const Center(child: Icon(Symbols.play_circle, fill: 1, size: 64, color: Colors.white)),
              ]),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: open,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (card.image != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: CachedNetworkImage(
                  cacheManager: AppImageCache.instance,
                  imageUrl: card.image!,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  errorWidget: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((card.provider ?? Uri.tryParse(card.url)?.host ?? '').toUpperCase(),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tertiary), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (card.title != null)
                  Text(card.title!, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                if (card.description != null)
                  Text(card.description!, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Media as on the web: one item in a 4:3 cell, two side by side, three
/// or more in a two-column 16:9 grid; radius 12, 4px gaps.
class _MediaGrid extends StatelessWidget {
  final List<Media> media;
  const _MediaGrid({required this.media});

  @override
  Widget build(BuildContext context) {
    final m = media;
    Widget tile(int i) {
      final it = m[i];
      final img = it.previewUrl ?? it.url;
      return GestureDetector(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MediaViewer(media: m, index: i))),
        child: Stack(fit: StackFit.expand, children: [
          if (it.isImage || it.type == 'video' || it.type == 'gifv')
            CachedNetworkImage(
              cacheManager: AppImageCache.instance,
              imageUrl: img,
              fit: BoxFit.cover,
              errorWidget: (_, _, _) => const ColoredBox(color: Colors.black, child: Icon(Symbols.movie, color: Colors.white54)),
            )
          else
            ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHigh, child: const Icon(Symbols.graphic_eq)),
          if (it.type == 'video' || it.type == 'gifv')
            const Center(child: Icon(Symbols.play_circle, fill: 1, size: 56, color: Colors.white)),
        ]),
      );
    }

    final Widget grid;
    if (m.length == 1) {
      grid = ConstrainedBox(constraints: const BoxConstraints(maxHeight: 560), child: AspectRatio(aspectRatio: 4 / 3, child: tile(0)));
    } else {
      grid = GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: m.length == 2 ? 1 : 16 / 9,
        children: [for (var i = 0; i < m.length; i++) tile(i)],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ClipRRect(borderRadius: BorderRadius.circular(12), child: grid),
    );
  }
}
