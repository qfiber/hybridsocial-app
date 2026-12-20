import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/api.dart';
import '../core/image_cache.dart';
import '../core/models.dart';
import '../core/social.dart';
import '../core/open_external.dart';
import '../core/upload.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'desktop.dart';
import 'feed_tabs.dart';
import 'forms.dart';
import 'media_viewer.dart';
import 'streams_screen.dart' show directionOf;
import 'widgets.dart';

/// The stories Home shows, one list for its three tabs.
class StoriesStore extends ChangeNotifier {
  final Api api;
  StoriesStore(this.api);

  List<StoryGroup> groups = const [];

  /// False on a server that has no stories: the strip goes away.
  bool supported = true;
  int _request = 0;
  bool _gone = false;

  Future<void> load() async {
    final request = ++_request;
    try {
      final g = await api.stories();
      if (_gone || request != _request) return;
      groups = g;
      supported = true;
    } catch (e) {
      if (_gone || request != _request) return;
      // Anything else (offline, say) keeps the stories already there.
      if (e is! ApiException || e.status != 404) return;
      groups = const [];
      supported = false;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

/// Home: the stories strip over the feed. It sits under the tab pills, not
/// above them as on the web, so that it scrolls away and the pills stay.
/// The server team's announcements above Home, as on the website. One that is
/// dismissed stays away on this device, for this account.
class Announcements extends StatefulWidget {
  const Announcements({super.key});
  @override
  State<Announcements> createState() => _AnnouncementsState();
}

class _AnnouncementsState extends State<Announcements> {
  List<({String id, String text})> _all = const [];
  Set<String> _gone = const {};
  late final String _key = 'dismissed_announcements:${context.read<AppState>().active?.key ?? ''}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().api;
    final prefs = await SharedPreferences.getInstance();
    final gone = (prefs.getStringList(_key) ?? const []).toSet();
    try {
      final all = await api.announcements();
      if (!mounted) return;
      setState(() {
        _all = all;
        _gone = gone;
      });
      // Forget the ones the server no longer shows.
      final now = {for (final a in all) a.id};
      if (gone.any((id) => !now.contains(id))) prefs.setStringList(_key, [...gone.where(now.contains)]);
    } catch (_) {
      // An old server has none, and without a connection they wait.
    }
  }

  Future<void> _dismiss(String id) async {
    setState(() => _gone = {..._gone, id});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [..._gone]);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final shown = [for (final a in _all) if (!_gone.contains(a.id)) a];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
        for (final a in shown)
          Semantics(
            container: true,
            label: s('announcement'),
            child: Container(
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: .5),
                border: Border.all(color: cs.primary),
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 4, 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 8), child: Icon(Symbols.campaign, size: 20, color: cs.primary)),
                const SizedBox(width: 10),
                Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: SelectableText(a.text, style: const TextStyle(height: 1.45)))),
                IconButton(tooltip: s('dismissAnnouncement'), icon: const Icon(Symbols.close, size: 20), onPressed: () => _dismiss(a.id)),
              ]),
            ),
          ),
      ]),
    );
  }
}

class HomeFeed extends StatefulWidget {
  final GlobalKey<TabbedFeedState> feed;
  final List<FeedTab> tabs;
  const HomeFeed({super.key, required this.feed, required this.tabs});
  @override
  State<HomeFeed> createState() => _HomeFeedState();
}

class _HomeFeedState extends State<HomeFeed> {
  late final _stories = StoriesStore(context.read<AppState>().api);

  @override
  void dispose() {
    _stories.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TabbedFeed(
        key: widget.feed,
        tabs: widget.tabs,
        // The tab the account chose to open Home on.
        initial: context.read<AppState>().caps.homeTab.clamp(0, widget.tabs.length - 1),
        header: Column(mainAxisSize: MainAxisSize.min, children: [const Announcements(), StoriesStrip(store: _stories)]),
        onReload: _stories.load,
      );
}

/// The row of story tiles (StoriesCarousel.svelte): first the account's own,
/// with "+", then those it follows, unseen ones first as the server sorts them.
class StoriesStrip extends StatelessWidget {
  final StoriesStore store;
  const StoriesStrip({super.key, required this.store});

  static const _width = 96.0, _height = _width * 16 / 9;

  Future<void> _open(BuildContext context, StoryGroup g) async {
    final groups = [for (final x in store.groups) if (x.stories.isNotEmpty) x];
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => StoryViewer(api: store.api, groups: groups, start: groups.indexOf(g)),
    ));
    store.load();
  }

  Future<void> _create(BuildContext context) async {
    final posted = await Navigator.of(context, rootNavigator: true)
        .push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => StoryComposer(api: store.api)));
    if (posted != true) return;
    if (context.mounted) toast(context, S.of(context)('storyPosted'));
    store.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          if (!store.supported) return const SizedBox.shrink();
          final own = store.groups.where((g) => g.isSelf && g.stories.isNotEmpty).firstOrNull;
          final others = [for (final g in store.groups) if (!g.isSelf && g.stories.isNotEmpty) g];
          return Semantics(
            container: true,
            label: S.of(context)('storiesLabel'),
            child: SizedBox(
              height: _height + 16,
              child: ListView.separated(
                key: const PageStorageKey('stories'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                itemCount: others.length + 1,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => SizedBox(width: _width, child: i == 0 ? _own(context, own) : _other(context, others[i - 1])),
              ),
            ),
          );
        },
      );

  static Widget _tile(BuildContext context, {required Widget child}) => Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        elevation: .5,
        child: child,
      );

  /// A story's picture. A video has no picture on the server, and starting a
  /// player for each tile would weigh on scrolling: its author's stands in.
  static Widget _cover(BuildContext context, Story? story, String? avatar, String name) {
    final cs = Theme.of(context).colorScheme;
    final letter = DecoratedBox(
      decoration: BoxDecoration(color: cs.primary),
      child: Center(
        child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: TextStyle(color: cs.onPrimary, fontSize: 32, fontWeight: FontWeight.w700)),
      ),
    );
    final url = story != null && !story.isVideo ? story.mediaUrl : avatar;
    return Stack(fit: StackFit.expand, children: [
      if (url == null || url.isEmpty)
        letter
      else
        CachedNetworkImage(
          cacheManager: AppImageCache.instance,
          imageUrl: url,
          memCacheWidth: (_width * MediaQuery.devicePixelRatioOf(context)).round(),
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => letter,
        ),
      if (story?.isVideo ?? false) const Center(child: Icon(Symbols.play_circle, size: 32, color: Colors.white, shadows: [Shadow(color: Color(0x8C000000), blurRadius: 6)])),
    ]);
  }

  Widget _own(BuildContext context, StoryGroup? own) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final me = context.read<AppState>().active;
    const seam = _height * .7;
    return _tile(
      context,
      child: Stack(children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: seam,
          child: _cover(context, own?.stories.first, own?.author.avatarUrl ?? me?.avatarUrl, own?.author.name ?? me?.displayName ?? me?.handle ?? ''),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: seam,
          bottom: 0,
          child: Container(
            color: cs.surfaceContainerLowest,
            alignment: Alignment.bottomCenter,
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(s('storyCreate'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: seam - 17,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary, border: Border.all(color: cs.surfaceContainerLowest, width: 3)),
              child: Icon(Symbols.add, size: 20, weight: 700, color: cs.onPrimary),
            ),
          ),
        ),
        // The picture opens the account's stories; the foot always adds one.
        Positioned.fill(
          child: Column(children: [
            Expanded(
              child: Semantics(
                button: true,
                label: s(own == null ? 'storyAdd' : 'storyViewOwn'),
                child: InkWell(onTap: () => own == null ? _create(context) : _open(context, own), child: const SizedBox.expand()),
              ),
            ),
            Semantics(
              button: true,
              label: s('storyAdd'),
              excludeSemantics: own == null,
              child: InkWell(onTap: () => _create(context), child: const SizedBox(height: 64, width: double.infinity)),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _other(BuildContext context, StoryGroup g) {
    final cs = Theme.of(context).colorScheme;
    return _tile(
      context,
      child: Stack(fit: StackFit.expand, children: [
        _cover(context, g.stories.first, g.author.avatarUrl, g.author.name),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [.5, 1], colors: [Color(0x00000000), Color(0x8C000000)]),
          ),
        ),
        PositionedDirectional(
          top: 6,
          start: 6,
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(shape: BoxShape.circle, color: g.allViewed ? const Color(0x33000000) : cs.primary),
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(shape: BoxShape.circle, color: cs.surface),
              child: Avatar(g.author.avatarUrl, size: 28, fallback: g.author.name),
            ),
          ),
        ),
        PositionedDirectional(
          start: 8,
          end: 8,
          bottom: 8,
          child: Text(
            g.author.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 12.5, height: 1.15, fontWeight: FontWeight.w600, shadows: [Shadow(color: Color(0x8C000000), offset: Offset(0, 1), blurRadius: 3)]),
          ),
        ),
        Semantics(
          button: true,
          label: S.of(context).f('storyOf', {'name': g.author.name}),
          excludeSemantics: true,
          child: Material(type: MaterialType.transparency, child: InkWell(onTap: () => _open(context, g))),
        ),
      ]),
    );
  }
}

/// Plays the stories of [groups] one after the other (StoryViewer.svelte):
/// a picture for five seconds, a video for its length.
class StoryViewer extends StatefulWidget {
  final Api api;
  final List<StoryGroup> groups;
  final int start;
  const StoryViewer({super.key, required this.api, required this.groups, this.start = 0});
  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _emojis = ['❤️', '😂', '😮', '😢', '🔥', '👏'];

  /// Longer than this is holding the story still, not a tap.
  static const _hold = Duration(milliseconds: 300);

  late int _group = widget.start;
  int _index = 0;
  late final _bar = AnimationController(vsync: this, duration: const Duration(seconds: 5));
  VideoPlayerController? _video;
  bool _ready = false;
  int _shown = 0; // counts the stories opened: late answers to older ones are dropped

  /// What keeps the story still: a finger, a sheet, the app being away.
  final _pauses = <String>{};
  Duration _downAt = Duration.zero;
  bool _held = false;
  bool _reacting = false;

  StoryGroup get _author => widget.groups[_group];
  Story get _story => _author.stories[_index];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bar.addStatusListener((st) {
      if (st == AnimationStatus.completed) _next();
    });
    WakelockPlus.enable().catchError((_) {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _show();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable().catchError((_) {});
    _dropVideo();
    _bar.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => state == AppLifecycleState.resumed ? _resume('away') : _pause('away');

  void _dropVideo() {
    _video?.removeListener(_tick);
    _video?.dispose();
    _video = null;
  }

  ImageProvider _image(Story st) => ResizeImage.resizeIfNeeded(
        (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round(),
        null,
        CachedNetworkImageProvider(st.mediaUrl, cacheManager: AppImageCache.instance),
      );

  Future<void> _show() async {
    final shown = ++_shown;
    final st = _story;
    _bar.stop();
    _bar.value = 0;
    _dropVideo();
    setState(() => _ready = false);
    if (!st.isOwn) widget.api.viewStory(st.id).catchError((_) {});

    if (st.isVideo) {
      // Where videos can't play, the story waits for the reader.
      if (!Player.supported) return;
      final c = _video = VideoPlayerController.networkUrl(Uri.parse(st.mediaUrl));
      try {
        await c.initialize();
        if (!mounted || shown != _shown) return;
        c.addListener(_tick);
        setState(() => _ready = true);
        if (_pauses.isEmpty) await c.play();
        return;
      } catch (_) {
        if (!mounted || shown != _shown) return;
        _dropVideo();
      }
    } else {
      // The five seconds start with the picture on screen, not with its
      // download; one that doesn't come is passed over.
      await precacheImage(_image(st), context, onError: (_, _) {}).timeout(const Duration(seconds: 10), onTimeout: () {});
      if (!mounted || shown != _shown) return;
    }
    setState(() => _ready = true);
    if (_pauses.isEmpty) _bar.forward();
  }

  void _tick() {
    final v = _video!.value;
    if (v.isCompleted) return _next();
    final total = v.duration.inMilliseconds;
    // Short of 1, which is the pictures' sign to move on.
    if (total > 0) _bar.value = (v.position.inMilliseconds / total).clamp(0.0, .999);
  }

  void _pause(String why) {
    _pauses.add(why);
    _bar.stop();
    if (_video?.value.isInitialized ?? false) _video!.pause();
  }

  void _resume(String why) {
    if (!_pauses.remove(why) || _pauses.isNotEmpty || !_ready) return;
    final v = _video;
    v == null ? _bar.forward() : v.play();
  }

  void _next() {
    if (_index < _author.stories.length - 1) {
      _index++;
    } else if (_group < widget.groups.length - 1) {
      _group++;
      _index = 0;
    } else {
      // Nothing may move on again while the page is closing.
      _shown++;
      _ready = false;
      _dropVideo();
      Navigator.pop(context);
      return;
    }
    _show();
  }

  void _previous() {
    if (_index > 0) {
      _index--;
    } else if (_group > 0) {
      _group--;
      _index = _author.stories.length - 1;
    }
    _show();
  }

  Future<void> _react(String emoji) async {
    if (_reacting) return;
    final st = _story;
    final old = st.reaction;
    final now = old == emoji ? null : emoji;
    _reacting = true;
    setState(() => st.reaction = now);
    try {
      await widget.api.reactToStory(st.id, now);
    } catch (e) {
      st.reaction = old;
      if (mounted) toast(context, errorText(S.of(context), e));
    } finally {
      _reacting = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _delete() async {
    final s = S.of(context);
    final st = _story;
    _pause('sheet');
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        content: Text(s('storyDeleteConfirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(s('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(s('delete'))),
        ],
      ),
    );
    if (!mounted) return;
    if (yes == true) {
      try {
        await widget.api.deleteStory(st.id);
        if (mounted) Navigator.pop(context);
        return;
      } catch (e) {
        if (!mounted) return;
        toast(context, errorText(S.of(context), e));
      }
    }
    _resume('sheet');
  }

  Future<void> _viewers() async {
    _pause('sheet');
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _Viewers(count: _story.viewCount, load: widget.api.storyViewers(_story.id)),
    );
    if (mounted) _resume('sheet');
  }

  @override
  Widget build(BuildContext context) {
    // As with the taps: back is on the side where reading starts.
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return PageKeys(
      keys: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): rtl ? _previous : _next,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): rtl ? _next : _previous,
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
      },
      child: _page(context),
    );
  }

  Widget _page(BuildContext context) {
    final s = S.of(context);
    final g = _author, st = _story;
    final v = _video;
    const shadow = [Shadow(color: Color(0x99000000), offset: Offset(0, 1), blurRadius: 4)];

    final Widget media;
    if (!st.isVideo) {
      media = Image(
        key: ValueKey(st.id),
        image: _image(st),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Center(child: Icon(Symbols.broken_image, size: 56, color: Colors.white54)),
      );
    } else if (!Player.supported) {
      media = const SizedBox.expand();
    } else if (v != null && v.value.isInitialized) {
      media = Center(child: AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v)));
    } else {
      media = _ready ? const Center(child: Icon(Symbols.broken_image, size: 56, color: Colors.white54)) : const SizedBox.expand();
    }

    Widget zone(String label, VoidCallback onTap) => Semantics(
          button: true,
          label: label,
          onTap: onTap,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapUp: (_) {
              if (!_held) onTap();
            },
            child: const SizedBox.expand(),
          ),
        );

    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Stack(fit: StackFit.expand, children: [
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  _downAt = e.timeStamp;
                  _pause('finger');
                },
                onPointerUp: (e) {
                  _held = e.timeStamp - _downAt > _hold;
                  _resume('finger');
                },
                onPointerCancel: (_) => _resume('finger'),
                child: Stack(fit: StackFit.expand, children: [
                  media,
                  // Back is at the side reading starts from, right in Arabic,
                  // as the bars above run; the web has it left in both.
                  Row(children: [
                    Expanded(flex: 35, child: zone(s('storyPrevious'), _previous)),
                    const Spacer(flex: 30),
                    Expanded(flex: 35, child: zone(s('storyNextOne'), _next)),
                  ]),
                ]),
              ),
              // Keeps the bars and the name readable over a bright picture.
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 96,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x80000000), Color(0x00000000)])),
                  ),
                ),
              ),
              if (!_ready && !(st.isVideo && !Player.supported)) const IgnorePointer(child: Center(child: CircularProgressIndicator(color: Colors.white))),
              if (st.isVideo && !Player.supported)
                Center(
                  child: FilledButton.icon(
                    onPressed: () => openExternal(Uri.tryParse(st.mediaUrl)),
                    icon: const Icon(Symbols.open_in_new),
                    label: Text(s('openInBrowser')),
                  ),
                ),
              if (st.caption != null)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 80,
                  child: IgnorePointer(
                    child: Center(
                      child: _Scrim(
                        radius: 10,
                        child: Text(st.caption!, textAlign: TextAlign.center, textDirection: directionOf(st.caption!), style: const TextStyle(color: Colors.white, fontSize: 16, shadows: shadow)),
                      ),
                    ),
                  ),
                ),
              Positioned(
                top: 8,
                left: 8,
                right: 8,
                child: AnimatedBuilder(
                  animation: _bar,
                  builder: (_, _) => Row(spacing: 4, children: [
                    for (var i = 0; i < g.stories.length; i++)
                      Expanded(
                        child: LinearProgressIndicator(
                          value: i < _index ? 1 : i == _index ? _bar.value : 0,
                          minHeight: 3,
                          borderRadius: BorderRadius.circular(2),
                          color: Colors.white,
                          backgroundColor: const Color(0x4DFFFFFF),
                        ),
                      ),
                  ]),
                ),
              ),
              Positioned(
                top: 18,
                left: 12,
                right: 12,
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                    child: Avatar(g.author.avatarUrl, size: 32, fallback: g.author.name),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(g.author.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600, shadows: shadow)),
                      Text(ago(s, st.publishedAt), style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 11.5, shadows: shadow)),
                    ]),
                  ),
                  if (st.isOwn) IconButton(onPressed: _delete, color: Colors.white, icon: const Icon(Symbols.delete, size: 22), tooltip: s('storyDelete')),
                  IconButton(onPressed: () => Navigator.pop(context), color: Colors.white, icon: const Icon(Symbols.close, size: 22), tooltip: s('storyClose')),
                ]),
              ),
              Positioned(
                left: 8,
                right: 8,
                bottom: 14,
                child: Center(
                  child: st.isOwn
                      ? Material(
                          color: const Color(0x80000000),
                          borderRadius: BorderRadius.circular(99),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: _viewers,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                                const Icon(Symbols.visibility, size: 18, color: Colors.white),
                                Text(s.f('storyViews', {'n': st.viewCount}), style: const TextStyle(color: Colors.white, fontSize: 14)),
                              ]),
                            ),
                          ),
                        )
                      : _Scrim(
                          radius: 99,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            for (final e in _emojis)
                              Semantics(
                                button: true,
                                selected: st.reaction == e,
                                label: s.f('storyReact', {'emoji': e}),
                                excludeSemantics: true,
                                onTap: () => _react(e),
                                child: InkResponse(
                                  radius: 22,
                                  onTap: () => _react(e),
                                  child: SizedBox.square(
                                    dimension: 42,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(shape: BoxShape.circle, color: st.reaction == e ? const Color(0x66FFC850) : null),
                                      child: Center(
                                        child: AnimatedScale(scale: st.reaction == e ? 1.3 : 1, duration: const Duration(milliseconds: 150), child: Text(e, style: const TextStyle(fontSize: 22, height: 1.1))),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ]),
                        ),
                ),
              ),
              // What is left of the story's hours.
              PositionedDirectional(
                start: 0,
                end: 0,
                bottom: 0,
                height: 2,
                child: ColoredBox(
                  color: const Color(0x26FFFFFF),
                  child: FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: st.left,
                    child: const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFFEE2A7B), Color(0xFFF9A826)]))),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Scrim extends StatelessWidget {
  final double radius;
  final Widget child;
  const _Scrim({required this.radius, required this.child});
  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0x80000000),
        borderRadius: BorderRadius.circular(radius),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: child),
      );
}

class _Viewers extends StatelessWidget {
  final int count;
  final Future<List<(Account, DateTime)>> load;
  const _Viewers({required this.count, required this.load});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final grey = Theme.of(context).colorScheme.onSurfaceVariant;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
      child: SafeArea(
        child: FutureBuilder(
          future: load,
          builder: (_, r) {
            final rows = r.data;
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(s.f('storyViews', {'n': rows?.length ?? count}), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              const Divider(height: 1),
              if (rows == null || rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: r.hasError
                      ? Text('${s('error')}\n${errorText(s, r.error!)}', textAlign: TextAlign.center)
                      : rows == null
                          ? const CircularProgressIndicator()
                          : Text(s('storyNoViewers'), style: TextStyle(color: grey)),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final (a, at) = rows[i];
                      return ListTile(
                        leading: Avatar(a.avatarUrl, size: 40, fallback: a.name),
                        title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(a.acct, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Text(ago(s, at), style: TextStyle(fontSize: 12, color: grey)),
                      );
                    },
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}

/// A new story: one picture or video, a caption and its hours
/// (StoryComposer.svelte). Pops true once it is posted.
class StoryComposer extends StatefulWidget {
  final Api api;

  /// The file to start with, when there is one already.
  final String? path;
  const StoryComposer({super.key, required this.api, this.path});

  static final _videoFile = RegExp(r'\.(mp4|mov|webm|mkv|m4v|3gp)$', caseSensitive: false);

  @override
  State<StoryComposer> createState() => _StoryComposerState();
}

class _StoryComposerState extends State<StoryComposer> {
  late String? _path = widget.path;
  final _caption = TextEditingController();
  int _hours = 24;
  bool _sending = false;
  UploadStep? _step;
  String? _error;

  /// The file once the server has it: a second try doesn't send it again.
  Media? _uploaded;

  bool get _isVideo => _path != null && StoryComposer._videoFile.hasMatch(_path!);

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await FilePicker.pickFile(type: FileType.media);
    if (!mounted || f?.path == null) return;
    _setFile(f!.path);
  }

  void _setFile(String? path) => setState(() {
        _path = path;
        _uploaded = null;
        _error = null;
      });

  Future<void> _post() async {
    final s = S.of(context);
    setState(() {
      _sending = true;
      _step = null;
      _error = null;
    });
    try {
      final media = _uploaded ??= await widget.api.uploadMedia(_path!, onProgress: (p) {
        if (mounted) setState(() => _step = p);
      });
      await widget.api.createStory(mediaId: media.id, caption: _caption.text, hours: _hours);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is ApiException && e.message == 'story.limit_reached' ? s('storyLimit') : '${s('storyFailed')}\n${errorText(s, e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final path = _path;
    final label = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant);

    final Widget preview;
    if (path == null) {
      preview = InkWell(
        onTap: _pick,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, spacing: 6, children: [
            Icon(Symbols.add_photo_alternate, size: 56, color: cs.onSurfaceVariant),
            Text(s('storyPick'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(s('storyPickHint'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ]),
        ),
      );
    } else {
      preview = ColoredBox(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          if (_isVideo)
            _FilePreview(key: ValueKey(path), path: path)
          else
            Image.file(File(path), fit: BoxFit.contain, cacheWidth: 1080, errorBuilder: (_, _, _) => const Center(child: Icon(Symbols.image, size: 56, color: Colors.white54))),
          if (_caption.text.trim().isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: IgnorePointer(
                child: Center(
                  child: _Scrim(radius: 10, child: Text(_caption.text.trim(), textAlign: TextAlign.center, textDirection: directionOf(_caption.text), style: const TextStyle(color: Colors.white, fontSize: 16))),
                ),
              ),
            ),
          if (!_sending)
            PositionedDirectional(
              top: 8,
              end: 8,
              child: IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0x80000000), foregroundColor: Colors.white),
                onPressed: () => _setFile(null),
                icon: const Icon(Symbols.close, size: 18),
                tooltip: s('storyRemoveFile'),
              ),
            ),
        ]),
      );
    }

    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(onPressed: _sending ? null : () => Navigator.pop(context), icon: const Icon(Symbols.close), tooltip: s('storyClose')),
          title: Text(s('storyNew')),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12),
              child: FilledButton(onPressed: path == null || _sending ? null : _post, child: Text(s(_sending ? 'storyPosting' : 'post'))),
            ),
          ],
          bottom: _sending ? PreferredSize(preferredSize: const Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3, value: _step == null || _step!.done >= _step!.total ? null : _step!.percent / 100)) : null,
        ),
        body: ContentWidth(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Center(
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .5,
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: Material(
                    color: cs.surfaceContainer,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: cs.outlineVariant)),
                    clipBehavior: Clip.antiAlias,
                    child: preview,
                  ),
                ),
              ),
            ),
            if (_sending) Padding(padding: const EdgeInsets.only(top: 12), child: Text(uploadText(s, _step), textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))),
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(8)),
                child: Text(_error!, style: TextStyle(fontSize: 13.5, color: cs.onErrorContainer)),
              ),
            const SizedBox(height: 16),
            Text(s('storyCaption'), style: label),
            const SizedBox(height: 6),
            TextField(
              controller: _caption,
              enabled: !_sending,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: s('storyCaptionHint'), isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
            ),
            const SizedBox(height: 8),
            Text(s('storyDuration'), style: label),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [for (final h in const [8, 16, 24]) ButtonSegment(value: h, label: Text(s('storyHours$h')))],
              selected: {_hours},
              onSelectionChanged: _sending ? null : (v) => setState(() => _hours = v.first),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The video just picked: a tap plays and pauses it.
class _FilePreview extends StatefulWidget {
  final String path;
  const _FilePreview({super.key, required this.path});
  @override
  State<_FilePreview> createState() => _FilePreviewState();
}

class _FilePreviewState extends State<_FilePreview> {
  VideoPlayerController? _c;

  @override
  void initState() {
    super.initState();
    if (!Player.supported) return;
    final c = _c = VideoPlayerController.file(File(widget.path));
    c.initialize().then((_) {
      if (!mounted) return;
      c.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() {});
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null || !c.value.isInitialized) return const Center(child: Icon(Symbols.movie, size: 56, color: Colors.white54));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => c.value.isPlaying ? c.pause() : c.play(),
      child: Stack(alignment: Alignment.center, children: [
        AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
        if (!c.value.isPlaying) const Icon(Symbols.play_circle, size: 64, color: Colors.white70),
      ]),
    );
  }
}
