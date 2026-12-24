import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/branding.dart';
import '../core/device_notes.dart';
import '../core/filters.dart';
import '../core/hashtags.dart';
import '../core/image_cache.dart';
import '../core/models.dart';
import '../core/outbox.dart';
import '../core/social.dart';
import '../core/open_external.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'badges.dart';
import 'compose_screen.dart';
import 'forms.dart';
import 'groups_screen.dart';
import 'guest.dart';
import 'media_viewer.dart';
import 'messages_screen.dart';
import 'mute.dart';
import 'pages_screen.dart';
import 'post_actions.dart';
import 'post_screen.dart';
import 'profile_screen.dart';
import 'timeline.dart';
import 'voice.dart';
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

final _tag = RegExp(r'^[\p{L}\p{M}\p{N}_·-]+$', unicode: true);
final _postId = RegExp(r'^[A-Za-z0-9-]+$');

final _acct = RegExp(r'^[A-Za-z0-9_.-]+(@[A-Za-z0-9.-]+\.[A-Za-z]{2,})?$');
final _remoteProfile = RegExp(r'^/(?:@|users/|u/|profile/)([A-Za-z0-9_.-]+)/?$');

/// The account a link is about: "@name" and "@name@server" paths on this
/// server, as mentions are written, and the profile pages of other servers.
String? acctOfLink(Uri u, String? domain) {
  final seg = u.pathSegments;
  if (u.host.isEmpty || u.host == domain) {
    if (seg.length != 1 || !seg[0].startsWith('@')) return null;
    final acct = seg[0].substring(1);
    return _acct.hasMatch(acct) ? acct : null;
  }
  if (!u.isScheme('https') && !u.isScheme('http')) return null;
  final m = _remoteProfile.firstMatch(u.path);
  return m == null ? null : '${m[1]}@${u.host}';
}

/// Opens hashtags, mentions and profiles, posts, groups and pages of this
/// server inside the app; everything else in the browser.
///
/// What goes into an API path is checked first: an encoded `../` in a link
/// would otherwise reach another endpoint with the account's token.
void openLink(BuildContext context, Uri u) {
  final app = context.read<AppState>();
  final domain = app.active?.domain;
  final seg = u.pathSegments;
  if (seg.length >= 2 && (seg[0] == 'tags' || seg[0] == 'tag') && (u.host == domain || u.host.isEmpty) && _tag.hasMatch(seg[1])) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: seg[1])));
    return;
  }
  final here = u.host == domain || u.host.isEmpty;
  if (here && seg.length == 2 && (seg[0] == 'post' || seg[0] == 'posts') && _postId.hasMatch(seg[1])) {
    Navigator.push(context, PostScreen.route(seg[1]));
    return;
  }
  if (here && seg.length == 2 && seg[0] == 'groups' && _postId.hasMatch(seg[1])) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => GroupScreen(id: seg[1])));
    return;
  }
  if (here && seg.length == 2 && seg[0] == 'pages' && _acct.hasMatch(seg[1])) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => SocialPageScreen(id: seg[1])));
    return;
  }
  final acct = acctOfLink(u, domain);
  if (acct != null && app.active != null) {
    _openAccount(context, acct, u);
    return;
  }
  // A path without a server, as mentions are written, is on this one.
  openExternal(here && u.host.isEmpty && domain != null ? u.replace(scheme: 'https', host: domain) : u);
}

/// A profile from a link, or the link in the browser when no account answers.
Future<void> _openAccount(BuildContext context, String acct, Uri u) async {
  final app = context.read<AppState>();
  final nav = Navigator.of(context);
  Account? a;
  try {
    a = await app.api.accountByAcct(acct);
  } catch (_) {}
  if (a == null) {
    openExternal(u.host.isEmpty && app.active != null ? u.replace(scheme: 'https', host: app.active!.domain) : u);
    return;
  }
  final found = a;
  nav.push(MaterialPageRoute(builder: (_) => ProfileScreen(accountId: found.id, initial: found)));
}

/// A post, laid out like the web's PostCard on a phone
/// (frontend/src/lib/components/post/PostCard.svelte, PostActions.svelte):
/// a 44px round avatar at the start corner beside the header rows, the body
/// at full width, hashtags as chips, then the actions under a hairline.
class PostCard extends StatefulWidget {
  final Post post;
  final bool expanded; // the focused post on its own page
  final VoidCallback? onDeleted;

  /// After the author edited it: the post as the server now has it.
  final ValueChanged<Post>? onEdited;

  /// After a reply was sent from this card's composer.
  final VoidCallback? onReplied;

  /// A reply inside a thread: smaller avatar, text and margins.
  final bool compact;

  /// Set on a clip in Streams: the card is only its action bar, ending with
  /// this widget.
  final Widget? barEnd;

  /// Who this answers, in place of what the post says; '' shows nothing.
  final String? replyToAcct;

  /// Say which image of the post this answers, when it is about one.
  final bool showImage;
  const PostCard({
    super.key,
    required this.post,
    this.expanded = false,
    this.onDeleted,
    this.onEdited,
    this.onReplied,
    this.compact = false,
    this.replyToAcct,
    this.showImage = true,
    this.barEnd,
  });

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool _revealed = false;
  bool _hidden = false; // "not interested": only here, as on the web
  bool _filterPassed = false; // "show anyway" on a filtered post
  bool _mediaWanted = false; // a tap on media kept back to save data
  bool _busy = false;
  bool _opening = false; // the image this reply is about
  bool? _followed; // the Follow chip, after a tap
  late String _body = _bodyFor(widget.post);
  String? _translated;
  bool _translating = false;
  final _dial = ReactionDial();
  final _tray = ReactionTray();

  Post? _fresh; // the post after the author edited it here
  Post get p => _fresh ?? widget.post;

  @override
  void dispose() {
    _dial.close();
    _tray.close();
    super.dispose();
  }

  @override
  void didUpdateWidget(PostCard old) {
    super.didUpdateWidget(old);
    if (old.post != widget.post) _fresh = null;
    if (old.post.id != widget.post.id) _hidden = _filterPassed = _mediaWanted = false;
    if (old.post.contentHtml != p.contentHtml || old.post.meta.tags.length != p.meta.tags.length) _body = _bodyFor(p);
  }

  /// With tags, the trailing hashtags leave the text: they become chips.
  /// Kept per post, so a card scrolled back into view doesn't parse again.
  static final _bodies = Expando<String>();
  static String _bodyFor(Post p) {
    if (p.meta.tags.isEmpty || p.contentHtml.isEmpty) return p.contentHtml;
    return _bodies[p] ??= () {
      try {
        return stripTrailingHashtags(p.contentHtml);
      } catch (_) {
        return p.contentHtml;
      }
    }();
  }

  Future<void> _act(String action, {required Object? value, required Object? was, required Future<Post?> Function(Api api) call, required void Function() optimistic, required void Function() undo}) async {
    if (_busy) return;
    final app = context.read<AppState>();
    setState(() {
      _busy = true;
      optimistic();
    });
    try {
      await Outbox.toggle(app.active!, action, p.id, value: value, was: was, call: () => call(app.api));
    } catch (e) {
      if (mounted) {
        setState(undo);
        toast(context, errorText(S.of(context), e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _boost() {
    if (needsAccount(context)) return;
    final on = !p.isBoosted;
    _act('boost', value: on, was: !on, call: (api) => api.boost(p.id, on), optimistic: () {
      p.isBoosted = on;
      p.boostCount += on ? 1 : -1;
    }, undo: () {
      p.isBoosted = !on;
      p.boostCount -= on ? 1 : -1;
    });
  }

  void _bookmark() {
    if (needsAccount(context)) return;
    final on = !p.isBookmarked;
    _act('bookmark', value: on, was: !on, call: (api) => api.bookmark(p.id, on), optimistic: () => p.isBookmarked = on, undo: () => p.isBookmarked = !on);
  }

  void _react(String? type) {
    if (needsAccount(context)) return;
    final before = p.myReaction;
    final next = (type == null || type == before) ? null : type;
    if (next != null) SeenPosts.mark(context.read<AppState>().active, p.id);
    _act('react', value: next, was: before, call: (api) => next == null ? api.unreact(p.id) : api.react(p.id, next), optimistic: () {
      if (before == null && next != null) p.reactionCount++;
      if (before != null && next == null) p.reactionCount--;
      p.myReaction = next;
    }, undo: () {
      if (before == null && next != null) p.reactionCount--;
      if (before != null && next == null) p.reactionCount++;
      p.myReaction = before;
    });
  }

  /// The image this reply is about, in the viewer. A post that hides its
  /// media, or lost the image, opens as a page instead.
  Future<void> _openAnswered() async {
    if (_opening) return;
    _opening = true;
    try {
      final parent = await context.read<AppState>().api.getPost(p.parentId!);
      if (!mounted) return;
      final media = [for (final m in parent.media) if (m.type != 'audio') m];
      final i = media.indexWhere((m) => m.id == p.meta.imageId);
      if (i < 0 || parent.sensitive || parent.spoilerText != null) {
        Navigator.push(context, PostScreen.route(parent.id, initial: parent));
      } else {
        Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => MediaViewer(media: media, index: i, post: parent)));
      }
    } catch (e) {
      if (mounted) toast(context, errorText(S.of(context), e));
    } finally {
      _opening = false;
    }
  }

  Future<void> _follow() async {
    if (needsAccount(context)) return;
    final app = context.read<AppState>();
    setState(() => _followed = true);
    try {
      await Outbox.toggle(app.active!, 'follow', p.account.id, value: true, was: false, call: () => app.api.follow(p.account.id, true));
    } catch (e) {
      if (mounted) {
        setState(() => _followed = null);
        toast(context, errorText(S.of(context), e));
      }
    }
  }

  Future<void> _translate() async {
    if (_translated != null) return setState(() => _translated = null);
    final s = S.of(context);
    final api = context.read<AppState>().api;
    setState(() => _translating = true);
    try {
      final t = await api.translate(p.id, Localizations.localeOf(context).languageCode);
      if (mounted) setState(() => _translated = t);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.status == 503 ? s('translationOff') : errorText(s, e));
    } catch (e) {
      if (mounted) toast(context, errorText(S.of(context), e));
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Future<bool> _confirm(String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(S.of(c)('cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error, foregroundColor: Theme.of(c).colorScheme.onError),
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  /// Runs a server call from the menu, then says "done" or shows the error.
  Future<void> _run(Future<void> Function() call, {VoidCallback? after}) async {
    final s = S.of(context);
    try {
      await call();
      if (!mounted) return;
      setState(() => after?.call());
      toast(context, s('done'));
    } catch (e) {
      if (mounted) toast(context, errorText(S.of(context), e));
    }
  }

  /// Asks where to save the video, then writes it there as it downloads.
  Future<void> _download(Media m) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    void say(String t) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t)));
    final url = Uri.parse(m.url);
    final client = http.Client();
    try {
      final r = await client.send(http.Request('GET', url)).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}', url);
      final ext = RegExp(r'\.(mp4|webm|mov|m4v|ogv)$', caseSensitive: false).firstMatch(url.path)?.group(1)?.toLowerCase() ?? 'mp4';
      final name = 'video-${p.id}.$ext';
      say(s('downloading'));
      final saved = FilePicker.supportsSaveFileFromStream
          ? await FilePicker.saveFileFromStream(fileName: name, mimeType: 'video/$ext', data: r.stream.map(Uint8List.fromList))
          : await FilePicker.saveFile(fileName: name, mimeType: 'video/$ext', bytes: await r.stream.toBytes());
      saved == null ? messenger.hideCurrentSnackBar() : say(s('downloaded'));
    } catch (_) {
      say(s('downloadFallback'));
      openExternal(url);
    } finally {
      client.close();
    }
  }

  /// What the menu does without an account.
  static const _forAnyone = {'origin', 'share', 'copy', 'download', 'history', 'hide'};

  /// "Pin to profile", "Pin on Kadaya", "Unpin from a group" … as on the web.
  String _pinLabel(S s) {
    final name = switch (p.meta.pinScope) { 'group' => p.meta.groupName, 'page' => p.meta.pageName, _ => null };
    if (p.meta.pinScope == 'profile') return s(p.isPinned ? 'unpinPost' : 'pinPost');
    if (name != null && name.isNotEmpty) return s.f(p.isPinned ? 'unpinFromNamed' : (p.meta.pinScope == 'group' ? 'pinInNamed' : 'pinOnNamed'), {'name': name});
    return s(p.isPinned ? 'unpinFrom_${p.meta.pinScope}' : 'pinOn_${p.meta.pinScope}');
  }

  /// The ⋯ menu, with the web's rows in its order (PostActions.svelte).
  Future<void> _more() async {
    final s = S.of(context);
    final app = context.read<AppState>();
    final api = app.api;
    final cs = Theme.of(context).colorScheme;
    // A page's post has the page as its author: its managers may run it too.
    final mine = p.account.id == app.active?.accountId || p.meta.pageCanEdit;
    final domain = p.account.domain;
    final remote = domain != null && domain != app.active?.domain;
    final acct = p.account.acct;
    final public = p.visibility == 'public' || p.visibility == 'unlisted';
    final video = p.media.where((m) => m.type == 'video').firstOrNull;
    final rows = <(IconData, String, String, bool)>[
      if (remote && p.url != null) (Symbols.open_in_new, s('displayOnOrigin'), 'origin', false),
      if (public) (Symbols.format_quote, s('quotePost'), 'quote', false),
      if (public) (Symbols.group_add, s('shareToGroup'), 'group', false),
      if (p.url != null) (Symbols.share, s('share'), 'share', false),
      if (p.url != null) (Symbols.link, s('copyLink'), 'copy', false),
      if (video != null) (Symbols.download, s('downloadVideo'), 'download', false),
      (p.isBookmarked ? Symbols.bookmark_remove : Symbols.bookmark, p.isBookmarked ? s('unbookmark') : s('bookmark'), 'bookmark', false),
      (p.isMuted ? Symbols.notifications_active : Symbols.notifications_off, p.isMuted ? s('unmuteThread') : s('muteThread'), 'muteThread', false),
      if (app.caps.translation && p.contentHtml.trim().isNotEmpty) (Symbols.translate, _translated != null ? s('showOriginal') : s('translate'), 'translate', false),
      if (mine) (p.isPinned ? Symbols.keep_off : Symbols.push_pin, _pinLabel(s), 'pin', false),
      if (mine && p.canEdit) (Symbols.edit, s('editPost'), 'edit', false),
      if (p.editedAt != null) (Symbols.history, s('editHistory'), 'history', false),
      if (mine) (Symbols.delete, s('delete'), 'delete', true),
      if (!mine) ...[
        (Symbols.alternate_email, s.f('mentionUser', {'acct': acct}), 'mention', false),
        (Symbols.chat, s.f('chatWith', {'acct': acct}), 'chat', false),
        (Symbols.volume_off, s.f('muteUser', {'acct': acct}), 'muteUser', true),
        (Symbols.block, s.f('blockUser', {'acct': acct}), 'blockUser', true),
        if (remote) (Symbols.public_off, s.f('blockDomain', {'domain': domain}), 'blockDomain', true),
        (Symbols.visibility_off, s('notInterested'), 'hide', false),
        (Symbols.flag, s('report'), 'report', true),
      ],
    ];
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
          for (final r in rows) ...[
            // Dividers around "mention", as on the web: then the danger rows.
            if (r.$3 == 'mention' || r.$3 == 'muteUser') Divider(height: 9, color: cs.outlineVariant),
            ListTile(
              dense: true,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              leading: Icon(r.$1, color: r.$4 ? cs.error : cs.onSurfaceVariant),
              title: Text(r.$2, style: TextStyle(fontSize: 14, color: r.$4 ? cs.error : null)),
              onTap: () => Navigator.pop(c, r.$3),
            ),
          ],
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    if (!_forAnyone.contains(choice) && needsAccount(context)) return;
    switch (choice) {
      case 'origin':
        openExternal(Uri.tryParse(p.url!));
      case 'quote':
        Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => ComposeScreen(quote: p), fullscreenDialog: true));
      case 'group':
        showShareToGroupSheet(context, p);
      case 'download':
        _download(video!);
      case 'chat':
        openChatWith(context, p.account);
      case 'hide':
        toast(context, s('postHidden'));
        setState(() => _hidden = true);
        widget.onDeleted?.call();
      case 'share':
        SharePlus.instance.share(ShareParams(text: p.url!));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: p.url!));
        if (mounted) toast(context, s('copied'));
      case 'bookmark':
        _bookmark();
      case 'muteThread':
        final on = !p.isMuted;
        _run(() => api.mutePost(p.id, on), after: () => p.isMuted = on);
      case 'translate':
        _translate();
      case 'pin':
        final on = !p.isPinned;
        _run(() => api.pinPost(p.id, on), after: () => p.isPinned = on);
      case 'edit':
        final ok = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(builder: (_) => ComposeScreen(editing: p), fullscreenDialog: true));
        if (ok == true && mounted) {
          try {
            final fresh = await api.getPost(p.id);
            if (!mounted) return;
            setState(() {
              _fresh = fresh;
              _body = _bodyFor(fresh);
              _translated = null;
            });
            widget.onEdited?.call(fresh);
          } catch (_) {}
        }
      case 'history':
        showHistorySheet(context, p);
      case 'mention':
        Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => ComposeScreen(initialText: '$acct '), fullscreenDialog: true));
      case 'muteUser':
        final how = await askMute(context, acct);
        if (how != null) _run(() => api.muteAccount(p.account.id, true, lasting: how.$1));
      case 'blockUser':
        if (await _confirm(s.f('blockConfirm', {'acct': acct}), s('blockUser').split(' ').first)) _run(() => api.blockAccount(p.account.id, true));
      case 'blockDomain':
        if (await _confirm(s.f('blockDomainConfirm', {'domain': domain!}), s('blockDomain').split(' ').first)) _run(() => api.blockDomain(domain));
      case 'report':
        showReportSheet(context, p.account, post: p);
      case 'delete':
        if (await _confirm(s('deleteConfirm'), s('delete'))) {
          try {
            await api.deletePost(p.id);
            widget.onDeleted?.call();
          } catch (e) {
            if (mounted) toast(context, errorText(S.of(context), e));
          }
        }
    }
  }

  void _openProfile(Account a) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: a.id, initial: a)));

  void _openPost() => Navigator.push(context, PostScreen.route(p.id, initial: p));

  Future<void> _reply() async {
    if (needsAccount(context)) return;
    final sent = await Navigator.of(context, rootNavigator: true)
        .push<bool>(MaterialPageRoute(builder: (_) => ComposeScreen(replyTo: p), fullscreenDialog: true));
    if (sent == true) widget.onReplied?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    final place = FilterScope.of(context);
    final app = context.read<AppState>();
    if (place != null && !widget.expanded && !_filterPassed && p.account.id != app.active?.accountId) {
      final f = filterFor(p, context.select((AppState a) => a.filters), place);
      if (f != null) return f.hide ? const SizedBox.shrink() : _filtered(f.phrase);
    }
    final remoteMedia = context.select((AppState a) => a.remoteMedia);
    final compact = widget.compact || (place != null && place != 'thread' && !widget.expanded && context.select((AppState a) => a.caps.compact));
    final avatar = compact ? 28.0 : 44.0;
    // Room around the picture so a finger has 48 points to press.
    final hit = (48 - avatar) / 2;
    final replyTo = widget.replyToAcct ?? (p.meta.replyToAcct == null ? '' : '@${p.meta.replyToAcct}');
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    if (widget.barEnd != null) {
      // The web scrolls the row inside its pill when the clip is too narrow.
      return LayoutBuilder(
        builder: (_, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(constraints: BoxConstraints(minWidth: box.maxWidth), child: IntrinsicWidth(child: _actions(s, cs))),
        ),
      );
    }
    final ex = BrandExtras.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final meta = p.meta;
    final hidden = (p.sensitive || p.spoilerText != null) && !_revealed;
    final tertiary = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ex.textTertiary);
    final secondary = TextStyle(fontSize: compact ? 12 : 13, color: cs.onSurfaceVariant);

    // Header rows, beside the avatar.
    final header = <Widget>[
      if (p.isPinned) _IconLine(icon: Symbols.push_pin, text: s('pinned'), style: tertiary),
      if (meta.trendingTag != null)
        GestureDetector(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(tag: meta.trendingTag!))),
          child: _IconLine(icon: Symbols.trending_up, text: s.f('reasonTag', {'tag': meta.trendingTag!}), style: tertiary),
        )
      else if (meta.trendingAccount)
        _IconLine(icon: Symbols.trending_up, text: s('reasonAccount'), style: tertiary),
      Row(children: [
        Flexible(
          // The picture beside it says the same to a screen reader, in a
          // finger-sized target.
          child: GestureDetector(
            excludeFromSemantics: true,
            onTap: () => _openProfile(p.account),
            child: Text(p.account.name,
                style: TextStyle(fontSize: compact ? 14 : 16, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis, maxLines: 1),
          ),
        ),
        AccountBadges(p.account),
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
      if (widget.showImage && p.parentId != null && meta.imageId != null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            onPressed: _openAnswered,
            icon: const Icon(Symbols.image, size: 16),
            label: Text(meta.imageNumber == null ? s('onAnImage') : s.f('onImage', {'n': meta.imageNumber!})),
          ),
        )
      else if (replyTo.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Icon(Symbols.reply, size: 14, color: cs.onSurfaceVariant),
            const SizedBox(width: 4),
            Flexible(
              child: Text('${s('replyingTo')} $replyTo',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      if (hidden)
        _NsfwCover(text: p.spoilerText ?? s('nsfwWarning'), onShow: () => setState(() => _revealed = true))
      else ...[
        if (_body.trim().isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: compact ? 6 : 12),
            child: _withCollapse(HtmlBody(
              _translated ?? _body,
              onLink: (u) => openLink(context, u),
              style: TextStyle(fontSize: compact ? 14 : 15, height: 1.6, color: cs.onSurface),
            )),
          ),
        if (_translated != null || _translating)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _translating ? null : _translate,
              icon: _translating
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Symbols.translate, size: 16),
              label: Text(_translating ? s('translate') : s('showOriginal')),
            ),
          ),
        if (p.poll != null) PollView(post: p),
        if (meta.tags.isNotEmpty) _TagChips(tags: meta.tags),
        if (p.media.isNotEmpty)
          if (remoteMedia || _mediaWanted || p.account.domain == null || p.account.domain == app.active?.domain)
            _MediaGrid(
              post: p,
              onChanged: () {
                if (!mounted) return;
                setState(() {});
                widget.onReplied?.call();
              },
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton.icon(
                onPressed: () => setState(() => _mediaWanted = true),
                icon: const Icon(Symbols.download, size: 18),
                label: Text('${s('loadMedia')} (${p.media.length})'),
              ),
            ),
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
      margin: widget.compact ? const EdgeInsets.symmetric(vertical: 4) : EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 4 : 8),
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
            padding: compact ? const EdgeInsets.fromLTRB(12, 10, 12, 0) : const EdgeInsets.fromLTRB(12, 18, 12, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Stack(clipBehavior: Clip.none, children: [
                Padding(
                  padding: EdgeInsetsDirectional.only(start: avatar + 8),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: avatar),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: header),
                  ),
                ),
                PositionedDirectional(
                  start: -hit,
                  top: -hit,
                  child: Semantics(
                    button: true,
                    label: p.account.name,
                    excludeSemantics: true,
                    onTap: () => _openProfile(p.account),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: () => _openProfile(p.account),
                      child: Padding(padding: EdgeInsets.all(hit), child: Avatar(p.account.avatarUrl, size: avatar, fallback: p.account.name)),
                    ),
                  ),
                ),
              ]),
              ...body,
              Padding(
                padding: compact ? const EdgeInsets.only(top: 8) : const EdgeInsets.only(top: 16, bottom: 4),
                child: Divider(height: 1, color: cs.outlineVariant),
              ),
              _actions(s, cs),
            ]),
          ),
        ),
      ),
    );
  }

  /// In place of a post one of the account's filters warns about.
  Widget _filtered(String phrase) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: widget.compact ? const EdgeInsets.symmetric(vertical: 4) : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
      decoration: BoxDecoration(color: cs.surfaceContainerLowest, borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outlineVariant)),
      child: Row(children: [
        Icon(Symbols.filter_alt, size: 18, color: cs.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(s.f('filteredBy', {'phrase': phrase}), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant))),
        TextButton(onPressed: () => setState(() => _filterPassed = true), child: Text(s('showAnyway'))),
      ]),
    );
  }

  Widget _withCollapse(Widget child) => widget.expanded ? child : Collapsible(child: child);

  Widget _actions(S s, ColorScheme cs) {
    final r = p.myReaction;
    final top = p.meta.reactions.take(3).toList();
    final bar = widget.barEnd != null;
    Widget count(int n) => n > 0 ? Text('$n', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)) : const SizedBox.shrink();
    Widget pill({required Widget icon, required int n, VoidCallback? onTap, Color? color, String? tip}) {
      final w = InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: bar ? const BoxConstraints(minHeight: 34, minWidth: 36) : const BoxConstraints(minHeight: 48, minWidth: 48),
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
      // Long-press opens the reaction dial; slide to an emoji and lift.
      // With a mouse, resting on it opens a row of reactions, as on the web.
      Builder(
        builder: (button) => MouseRegion(
        onEnter: (e) => _tray.hoverIn(button, e, r, _react),
        onExit: (_) => _tray.hoverOut(),
        child: GestureDetector(
        onLongPressStart: (d) {
          _tray.close();
          _dial.open(context, d.globalPosition, r, _react);
        },
        onLongPressMoveUpdate: (d) => _dial.move(d.globalPosition),
        onLongPressEnd: (_) => _dial.release(),
        // No tooltip here: its own long-press would win over the dial's.
        child: Semantics(
          label: s('like'),
          child: pill(
            icon: r == null ? const Icon(Symbols.thumb_up) : ReactionGlyph(r, size: 18),
            n: p.reactionCount,
            color: r == null ? null : cs.error,
            onTap: () {
              _tray.close();
              r == null ? _react('like') : _react(null);
            },
          ),
        ),
      ),
        ),
      ),
      if (p.meta.repliesLocked)
        pill(icon: const Icon(Symbols.speaker_notes_off), n: p.replyCount, tip: s('repliesLocked'))
      else
        pill(
          icon: Icon(Symbols.chat_bubble, fill: p.replyCount > 0 ? 1 : 0, color: p.replyCount > 0 ? cs.primary : null),
          n: p.replyCount,
          onTap: widget.expanded ? _reply : () => showCommentsSheet(context, p, onChanged: () => setState(() {})),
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
          onTap: () => showReactionsSheet(context, p),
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
                    child: ReactionGlyph(top[i].$1, size: 11),
                  ),
                ),
            ]),
          ),
        ),
      IconButton(
        onPressed: _more,
        icon: const Icon(Symbols.more_horiz, size: 20),
        color: cs.onSurfaceVariant,
        tooltip: s('more'),
        style: bar ? IconButton.styleFrom(minimumSize: const Size(34, 34), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap) : null,
      ),
      ?widget.barEnd,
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
      onTap: () => Navigator.push(context, PostScreen.route(post.id, initial: post)),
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
    void open() => openExternal(Uri.tryParse(card.url));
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
                  memCacheWidth: 1080,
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
              // A fixed height: the image arriving later must not resize the card.
              SizedBox(
                height: 180,
                child: CachedNetworkImage(
                  cacheManager: AppImageCache.instance,
                  imageUrl: card.image!,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  memCacheWidth: 1080,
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
  final Post post;

  /// Someone commented on an image in the viewer.
  final VoidCallback onChanged;
  const _MediaGrid({required this.post, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final media = post.media;
    // Sounds are played where they are; the rest opens over the page.
    final m = [for (final x in media) if (x.type != 'audio') x];
    final sounds = [
      for (final x in media)
        if (x.type == 'audio')
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
            decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
            child: Semantics(label: x.description, child: VoicePlayer(url: x.url, color: cs.primary, width: null)),
          ),
    ];
    if (m.isEmpty) return Column(children: sounds);
    Widget tile(int i) {
      final it = m[i];
      final img = it.previewUrl ?? it.url;
      return GestureDetector(
        onTap: () async {
          final before = post.replyCount;
          await Navigator.of(context, rootNavigator: true).push<void>(MaterialPageRoute(builder: (_) => MediaViewer(media: m, index: i, post: post)));
          if (post.replyCount != before) onChanged();
        },
        child: Stack(fit: StackFit.expand, children: [
          if (it.isImage || it.type == 'video' || it.type == 'gifv')
            CachedNetworkImage(
              cacheManager: AppImageCache.instance,
              imageUrl: img,
              // The width of the cell on a sharp phone; square cells cut more off wide pictures.
              memCacheWidth: switch (m.length) { 1 => 1080, 2 => 810, _ => 600 },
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
    return Column(children: [
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: ClipRRect(borderRadius: BorderRadius.circular(12), child: grid),
      ),
      ...sounds,
    ]);
  }
}
