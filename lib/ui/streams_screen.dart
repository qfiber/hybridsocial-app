import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/models.dart';
import '../core/open_external.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'compose_screen.dart';
import 'desktop.dart';
import 'forms.dart';
import 'media_viewer.dart';
import 'post_card.dart';
import 'profile_screen.dart';
import 'volume.dart';
import 'web_icons.dart';
import 'widgets.dart';

Media? _clipOf(Post p) => p.media.where((m) => m.type == 'video').firstOrNull;

/// The video feed, one clip to a screen, laid out and behaving as the web's
/// (frontend/src/routes/(app)/streams/+page.svelte, StreamPlayer.svelte).
class StreamsView extends StatefulWidget {
  const StreamsView({super.key});
  @override
  State<StreamsView> createState() => StreamsViewState();
}

class StreamsViewState extends State<StreamsView> {
  static const _sorts = ['trending', 'newest', 'oldest'];

  /// Between two clips (the web feed's gap).
  static const _gap = 16.0;

  SharedPreferences? _prefs;
  bool _muted = true, _federated = false, _all = false;

  /// Moves to the next clip when one ends. Off unless chosen, on this device.
  bool _advance = false;

  /// Nothing is shown over the clips, from one to the next, until a tap.
  bool _bare = false;

  /// The clip it moved to, which then plays even where autoplay is off.
  String? _carried;
  String _sort = 'trending';
  final _search = TextEditingController();
  String _query = '';
  Timer? _searchTimer;
  bool _searchOpen = false, _sortOpen = false;

  var _pages = PageController();
  int _index = 0;
  List<Post> _clips = [];
  String? _next;
  bool _loading = true, _loadingMore = false;
  Object? _error;
  int _request = 0; // a newer load makes older answers worthless
  bool _opened = false;

  /// Where each clip was left, in this session.
  final _positions = <String, Duration>{};
  String? _playing;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The tab is built with the app; nothing loads until it is first opened.
    if (!_opened && TickerMode.valuesOf(context).enabled) {
      _opened = true;
      _start();
    }
  }

  void _onLevel() => setState(() {});

  Future<void> _start() async {
    await MediaVolume.load();
    if (!mounted) return;
    MediaVolume.level.addListener(_onLevel);
    final prefs = _prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _muted = prefs.getBool('streams_muted') ?? true;
    _federated = prefs.getBool('streams_federated') ?? false;
    _all = prefs.getBool('streams_all') ?? false;
    _advance = prefs.getBool('streams_advance') ?? false;
    final sort = prefs.getString('streams_sort');
    if (_sorts.contains(sort)) _sort = sort!;
    await _load();
  }

  @override
  void dispose() {
    MediaVolume.level.removeListener(_onLevel);
    _searchTimer?.cancel();
    _search.dispose();
    _pages.dispose();
    if (_playing != null) _keepAwake(false);
    super.dispose();
  }

  /// Tapping the open tab: back to the first clip, or new ones when there.
  void scrollToTop() {
    if (_index > 0 && _pages.hasClients) {
      _pages.animateToPage(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    } else if (!_loading) {
      _load();
    }
  }

  Future<ResultPage<Post>> _fetch([String? maxId]) =>
      context.read<AppState>().api.streams(sort: _sort, all: _all, federated: _federated, query: _query, maxId: maxId);

  Future<void> refresh() => _load();

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
    });
    try {
      final r = await _fetch();
      if (!mounted || request != _request) return;
      final old = _pages;
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      setState(() {
        _positions.clear();
        _pages = PageController();
        _index = 0;
        _clips = [for (final p in r.items) if (_clipOf(p) != null) p];
        _next = r.nextMaxId;
        _loading = false;
      });
      _maybeMore();
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// The next page, two clips before the end.
  Future<void> _maybeMore() async {
    final next = _next;
    if (next == null || _loadingMore || _loading || _index < _clips.length - 3) return;
    final request = _request;
    setState(() => _loadingMore = true);
    var ok = false;
    try {
      final r = await _fetch(next);
      if (!mounted || request != _request) return;
      final seen = {for (final p in _clips) p.id};
      _clips = [..._clips, for (final p in r.items) if (_clipOf(p) != null && seen.add(p.id)) p];
      _next = r.nextMaxId == next ? null : r.nextMaxId;
      ok = true;
    } catch (_) {
      // The next swipe tries again.
    } finally {
      if (mounted && request == _request) setState(() => _loadingMore = false);
    }
    if (ok && mounted && request == _request) _maybeMore();
  }

  Future<void> _toggleAutoplay() async {
    _carried = null;
    final app = context.read<AppState>();
    try {
      await app.setAutoplay(!app.caps.autoplay);
    } catch (e) {
      if (mounted) toast(context, errorText(S.of(context), e));
    }
  }

  void _toggleMuted() {
    setState(() => _muted = !_muted);
    _prefs?.setBool('streams_muted', _muted);
  }

  /// Down to nothing is muted, and anything more brings the sound back.
  void _setVolume(double v) {
    if (_muted != (v == 0)) _toggleMuted();
    MediaVolume.set(v);
  }

  void _toggleAdvance() {
    setState(() => _advance = !_advance);
    _prefs?.setBool('streams_advance', _advance);
    toast(context, S.of(context)(_advance ? 'streamsAdvanceOn' : 'streamsAdvanceOff'));
  }

  /// Clip [id] reached its end: on to the next, unless something is open
  /// over the feed, such as the comments. Tells whether it went.
  bool _onEnd(String id) {
    if (!_advance || _searchOpen || _sortOpen || _index + 1 >= _clips.length || _clips[_index].id != id) return false;
    for (BuildContext? c = context; c != null;) {
      final route = ModalRoute.of(c);
      if (route == null) break;
      if (!route.isCurrent) return false;
      c = route.navigator?.context;
    }
    setState(() => _carried = _clips[_index + 1].id);
    _turn(1);
    return true;
  }

  void _toggleAll() {
    _all = !_all;
    _prefs?.setBool('streams_all', _all);
    _load();
  }

  void _toggleFederated() {
    _federated = !_federated;
    _prefs?.setBool('streams_federated', _federated);
    toast(context, S.of(context)(_federated ? 'streamsFedOn' : 'streamsFedOff'));
    _load();
  }

  void _pickSort(String v) {
    setState(() => _sortOpen = false);
    if (v == _sort) return;
    _sort = v;
    _prefs?.setString('streams_sort', v);
    _load();
  }

  void _onSearch(String v) {
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 300), () {
      if (v.trim() == _query) return;
      _query = v.trim();
      _load();
    });
  }

  void _report(Post p, double watched, double total, bool completed, bool replayed) {
    final app = context.read<AppState>();
    if (app.guest) return; // the server counts the views of accounts
    app.api
        .reportView(p.id, watched: watched, total: total, completed: completed, replayed: replayed)
        // Counting views never gets in the way of watching.
        .catchError((_) {});
  }

  void _onPlaying(String id, bool on) {
    if (on) {
      _playing = id;
      _keepAwake(true);
    } else if (_playing == id) {
      _playing = null;
      _keepAwake(false);
    }
  }

  static void _keepAwake(bool on) => WakelockPlus.toggle(enable: on).catchError((_) {});

  /// The clip [by] places further, for the keys and the mouse wheel.
  void _turn(int by) {
    final to = _index + by;
    if (_loading || !_pages.hasClients || to < 0 || to >= _clips.length) return;
    _pages.animateToPage(to, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final autoplay = context.select<AppState, bool>((a) => a.caps.autoplay);
    final visible = TickerMode.valuesOf(context).enabled;

    final controls = Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
      _RoundButton(svg: _Svg.play, filled: true, on: autoplay, label: s(autoplay ? 'autoplayOn' : 'autoplayOff'), onTap: _toggleAutoplay),
      _RoundButton(svg: _Svg.aspect, on: _all, label: s(_all ? 'streamsAll' : 'streamsPortrait'), onTap: _toggleAll),
      _RoundButton(svg: _Svg.globe, on: _federated, label: s(_federated ? 'streamsFedOn' : 'streamsFedOff'), onTap: _toggleFederated),
      _RoundButton(
        svg: _Svg.search,
        label: s('streamsSearch'),
        onTap: () => setState(() {
          _sortOpen = false;
          _searchOpen = !_searchOpen;
        }),
      ),
      _RoundButton(
        svg: _Svg.sort,
        label: s('streamsSort'),
        onTap: () => setState(() {
          _searchOpen = false;
          _sortOpen = !_sortOpen;
        }),
      ),
    ]);

    final advance = _RoundButton(svg: _Svg.advance, on: _advance, label: s(_advance ? 'streamsAdvanceOn' : 'streamsAdvanceOff'), onTap: _toggleAdvance);

    // Without a clip there is nothing to hold the controls, and the filter
    // that emptied the feed must stay within reach.
    Widget state(List<Widget> children) => Stack(children: [
          Center(child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: children)),
          PositionedDirectional(top: 12, end: 12, child: controls),
        ]);

    final Widget body;
    if (_loading) {
      body = DecoratedBox(
        decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(12)),
        child: const SizedBox.expand(),
      );
    } else if (_error != null) {
      body = state([Text(s('streamsFailed')), OutlinedButton(onPressed: _load, child: Text(s('retry')))]);
    } else if (_clips.isEmpty) {
      body = state([
        if (_loadingMore)
          const CircularProgressIndicator()
        else ...[
          WebIcon(WebIcons.streams, size: 48, stroke: 1.5, color: cs.onSurfaceVariant),
          Text(s('streamsEmpty')),
          Text(s('streamsEmptyHint'), style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
        ],
      ]);
    } else {
      body = LayoutBuilder(
        builder: (context, box) {
          // Each page is a clip and the gap under it, so the page is taller
          // than the room there is; what hangs over is cut.
          final pageHeight = box.maxHeight + _gap;
          return ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: pageHeight,
              maxHeight: pageHeight,
              child: WheelHold(
                controller: _pages,
                child: RefreshIndicator(
                  onRefresh: _load,
                  child: PageView.builder(
                    key: ValueKey(_pages),
                    controller: _pages,
                    scrollDirection: Axis.vertical,
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: _clips.length,
                    onPageChanged: (i) {
                      setState(() => _index = i);
                      _maybeMore();
                    },
                    itemBuilder: (_, i) {
                      final p = _clips[i];
                      return WheelTurns(
                        key: ValueKey(p.id),
                        onTurn: _turn,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: _gap),
                          child: Center(
                            child: SizedBox(
                              width: math.min(box.maxWidth, box.maxHeight * 9 / 16),
                              child: StreamClip(
                                post: p,
                                video: _clipOf(p)!,
                                active: visible && i == _index,
                                autoplay: autoplay || _carried == p.id,
                                muted: _muted,
                                controls: controls,
                                extra: advance,
                                hold: _searchOpen || _sortOpen,
                                onEnd: () => _onEnd(p.id),
                                bare: _bare,
                                onBare: (on) => setState(() => _bare = on),
                                volume: _muted ? 0 : MediaVolume.level.value,
                                onVolume: _setVolume,
                                onMute: _toggleMuted,
                                resumeAt: _positions[p.id] ?? Duration.zero,
                                onProgress: (at) => _positions[p.id] = at,
                                onPlaying: (on) => _onPlaying(p.id, on),
                                onView: (w, t, c, r) => _report(p, w, t, c, r),
                                onRemoved: () => setState(() {
                                  _clips = [for (final x in _clips) if (x.id != p.id) x];
                                  _index = _index.clamp(0, math.max(0, _clips.length - 1));
                                }),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    return PageKeys(
      keys: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _turn(1),
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _turn(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _turn(-1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _turn(-1),
        const SingleActivator(LogicalKeyboardKey.keyM): _toggleMuted,
      },
      child: _page(body, s, cs),
    );
  }

  Widget _page(Widget body, S s, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      child: Stack(children: [
        Positioned.fill(child: body),
        if (_searchOpen)
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: _Glass(
              child: Row(spacing: 8, children: [
                Expanded(
                  child: AutoDirection(
                    controller: _search,
                    builder: (dir) => TextField(
                      controller: _search,
                      textDirection: dir,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      style: const TextStyle(fontSize: 14),
                      onChanged: _onSearch,
                      decoration: InputDecoration(
                        hintText: s('streamsSearchHint'),
                        isDense: true,
                        filled: true,
                        fillColor: cs.surfaceContainer,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        prefixIcon: Padding(padding: const EdgeInsets.all(8), child: _Svg(_Svg.search, size: 16, color: cs.onSurfaceVariant)),
                        prefixIconConstraints: const BoxConstraints(minWidth: 36),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(99), borderSide: BorderSide(color: cs.outlineVariant)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(99), borderSide: BorderSide(color: cs.outlineVariant)),
                      ),
                    ),
                  ),
                ),
                Tooltip(
                  message: s('streamsCloseSearch'),
                  child: InkResponse(
                    onTap: () => setState(() => _searchOpen = false),
                    radius: 20,
                    child: SizedBox.square(dimension: 32, child: Center(child: WebIcon(WebIcons.close, size: 18, stroke: 2.2, color: cs.onSurfaceVariant))),
                  ),
                ),
              ]),
            ),
          ),
        if (_sortOpen)
          PositionedDirectional(
            top: 8,
            end: 8,
            child: _Glass(
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                for (final v in _sorts)
                  Semantics(
                    button: true,
                    selected: v == _sort,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(99),
                      onTap: () => _pickSort(v),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: v == _sort ? cs.secondaryContainer : null,
                          border: Border.all(color: v == _sort ? Colors.transparent : cs.outlineVariant),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          s(switch (v) { 'newest' => 'streamsNewest', 'oldest' => 'streamsOldest', _ => 'streamsTrending' }),
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: v == _sort ? cs.primary : cs.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// One clip in its 9:16 frame with everything the web lays over it.
class StreamClip extends StatefulWidget {
  final Post post;
  final Media video;

  /// The clip on screen, in a tab and page that can be seen.
  final bool active;
  final bool autoplay, muted;
  final Widget controls;

  /// Starts the second row, under [controls].
  final Widget extra;

  /// Keeps everything over the clip in sight.
  final bool hold;

  /// Hides what lies over a clip while it plays; [onBare] asks for a change.
  final bool bare;
  final ValueChanged<bool> onBare;

  /// 0 while [muted].
  final double volume;
  final ValueChanged<double> onVolume;
  final VoidCallback onMute, onRemoved;

  /// At the clip's end; true when the feed moves on.
  final bool Function() onEnd;
  final Duration resumeAt;
  final ValueChanged<Duration> onProgress;
  final ValueChanged<bool> onPlaying;

  /// Once when the clip starts, and each time it reaches its end.
  final void Function(double watched, double total, bool completed, bool replayed) onView;
  const StreamClip({
    super.key,
    required this.post,
    required this.video,
    required this.active,
    required this.autoplay,
    required this.muted,
    required this.controls,
    required this.extra,
    this.hold = false,
    required this.onMute,
    required this.onRemoved,
    required this.onEnd,
    required this.bare,
    required this.onBare,
    required this.volume,
    required this.onVolume,
    required this.resumeAt,
    required this.onProgress,
    required this.onPlaying,
    required this.onView,
  });

  @override
  State<StreamClip> createState() => _StreamClipState();
}

class _StreamClipState extends State<StreamClip> {
  static final _noVideo = ValueNotifier(const VideoPlayerValue.uninitialized());
  VideoPlayerController? _c;
  bool _wanted = false; // should be playing as soon as it can
  bool _offline = false;
  bool _caption = false;
  bool _playing = false, _ended = false;
  bool _impression = false, _endReported = false;
  late String _text = ComposeScreen.plainText(widget.post.contentHtml);
  Object? _shown; // what the clip's look depends on, besides the position
  bool? _glyph; // true: play, false: pause
  Timer? _glyphTimer;

  bool _moved = false; // it ended, and the feed is on its way to the next
  final _fingers = <int>{};
  Timer? _bareTimer;

  /// A clip that stands still keeps its buttons, always.
  bool get _hidden => widget.bare && !widget.hold && (_wanted || _moved || !widget.active);

  /// Hides what lies over the clip after a while of playing untouched.
  void _hideSoon() {
    _bareTimer?.cancel();
    if (_playing && widget.active && _fingers.isEmpty) _bareTimer = Timer(const Duration(seconds: 3), _hide);
  }

  void _hide() {
    // A caption is being read; and a screen reader needs the buttons there.
    if (!mounted || !_playing || !widget.active || widget.bare || widget.hold || _caption || MediaQuery.accessibleNavigationOf(context)) return;
    widget.onBare(true);
  }

  void _wake() {
    if (widget.bare) widget.onBare(false);
    _hideSoon();
  }

  void _down(PointerDownEvent e) {
    _fingers.add(e.pointer);
    _bareTimer?.cancel();
  }

  void _up(PointerEvent e) {
    _fingers.remove(e.pointer);
    _hideSoon();
  }

  @override
  void initState() {
    super.initState();
    if (widget.active && widget.autoplay) _play();
  }

  @override
  void didUpdateWidget(StreamClip old) {
    super.didUpdateWidget(old);
    if (old.post.contentHtml != widget.post.contentHtml) _text = ComposeScreen.plainText(widget.post.contentHtml);
    if (old.volume != widget.volume) _c?.setVolume(widget.volume);
    if (old.hold != widget.hold) _hideSoon();
    if (old.active == widget.active && old.autoplay == widget.autoplay) return;
    if (_wide) return; // it is being watched over the page
    if (widget.active && widget.autoplay) {
      _play();
    } else if (!widget.active || old.autoplay != widget.autoplay) {
      _pause();
    }
  }

  @override
  void dispose() {
    _glyphTimer?.cancel();
    _bareTimer?.cancel();
    _c?.removeListener(_tick);
    _c?.dispose();
    if (_playing) widget.onPlaying(false);
    super.dispose();
  }

  /// The file is only fetched once the clip is to be played.
  Future<void> _play() async {
    if (!Player.supported) return;
    _wanted = true;
    _moved = false;
    _offline = false;
    final ready = _c;
    if (ready != null) {
      if (ready.value.isInitialized) ready.play();
      return;
    }
    final c = _c = VideoPlayerController.networkUrl(
      Uri.parse(widget.video.url),
      // A muted clip must not stop the music playing on the phone.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: widget.muted),
    );
    try {
      await c.initialize();
      if (!mounted || _c != c) return;
      await c.setVolume(widget.volume);
      final at = widget.resumeAt;
      if (at > Duration.zero && at < c.value.duration - const Duration(seconds: 1)) await c.seekTo(at);
      if (!mounted || _c != c) return;
      c.addListener(_tick);
      if (_wanted) await c.play();
      if (mounted) setState(() {});
    } catch (_) {
      // Back to the picture; a tap tries again.
      if (!mounted || _c != c) return;
      c.dispose();
      setState(() {
        _c = null;
        _wanted = false;
      });
      final there = await Player.reachable(widget.video.url);
      if (mounted && _c == null) setState(() => _offline = !there);
    }
  }

  /// A wide clip across the phone's long side, with the same player.
  bool _wide = false;

  Future<void> _turnWide() async {
    _wide = true;
    await WideVideo.open(context, _c!);
    _wide = false;
    if (!mounted) return;
    _wake();
    final volume = _c?.value.volume ?? widget.volume;
    if (volume != widget.volume) widget.onVolume(volume);
    widget.active ? _wanted = _c?.value.isPlaying ?? false : _pause();
    setState(() {});
  }

  void _pause() {
    _wanted = false;
    if (_c?.value.isInitialized ?? false) _c!.pause();
  }

  void _tick() {
    final v = _c!.value;
    final total = v.duration.inMilliseconds / 1000;
    if (v.isPlaying != _playing) {
      _playing = v.isPlaying;
      widget.onPlaying(_playing);
      _hideSoon();
      // Once it is known whether this is the end, and the feed moves on.
      if (!_playing) {
        scheduleMicrotask(() {
          if (mounted && widget.active && !_playing && !_moved) _wake();
        });
      }
    }
    if (v.position > Duration.zero) widget.onProgress(v.position);
    if (total > 0) {
      if (!_impression && v.isPlaying && v.position > Duration.zero) {
        _impression = true;
        widget.onView(0, total, false, false);
      }
      if (v.isCompleted && !_ended) {
        _wanted = false;
        widget.onView(total, total, true, _endReported);
        _endReported = true;
        if (widget.active && !_wide) _moved = widget.onEnd();
      }
      _ended = v.isCompleted;
    }
    final look = (_wanted, v.isInitialized, v.isBuffering, v.size, v.duration);
    if (look != _shown) setState(() => _shown = look);
  }

  void _toggle() {
    // The first tap only brings back what was hidden.
    if (_hidden) return _wake();
    if (!Player.supported) {
      openExternal(Uri.tryParse(widget.video.url));
      return;
    }
    final on = !_wanted;
    on ? _play() : _pause();
    _glyphTimer?.cancel();
    setState(() => _glyph = on);
    _glyphTimer = Timer(const Duration(milliseconds: 450), () => setState(() => _glyph = null));
  }

  void _seek(double progress) {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    // Just short of the end, so holding the handle there isn't a full view.
    final total = c.value.duration.inMilliseconds;
    c.seekTo(Duration(milliseconds: (progress * total).round().clamp(0, math.max(0, total - 100))));
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: _down,
        onPointerUp: _up,
        onPointerCancel: _up,
        onPointerHover: (_) => _wake(),
        child: MouseRegion(
          cursor: _hidden ? SystemMouseCursors.none : MouseCursor.defer,
          child: VolumeArea(value: widget.volume, onChanged: widget.onVolume, child: _frame(context)),
        ),
      );

  Widget _frame(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final video = widget.video;
    final v = _c?.value;
    final ready = v != null && v.isInitialized;
    // Only a clip known to be vertical is cropped to fill the frame.
    final fit = (video.aspect ?? 1) < 1 ? BoxFit.cover : BoxFit.contain;
    final poster = video.previewUrl;

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          Semantics(
            button: true,
            label: video.description ?? s(_wanted ? 'pauseClip' : 'playClip'),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggle,
              child: ready
                  ? FittedBox(
                      fit: fit,
                      clipBehavior: Clip.hardEdge,
                      // The server's numbers first: a player can tell another shape at the start.
                      child: video.aspect != null
                          ? SizedBox(width: 1000 * video.aspect!, height: 1000, child: VideoPlayer(_c!))
                          : SizedBox(width: math.max(1, v.size.width), height: math.max(1, v.size.height), child: VideoPlayer(_c!)),
                    )
                  : poster != null && poster != video.url
                      ? NetImage(poster, fit: fit, fallback: const SizedBox.expand())
                      : const SizedBox.expand(),
            ),
          ),
          if (_wanted && (!ready || v.isBuffering)) const Center(child: _Loading()),
          if (_offline)
            IgnorePointer(
              child: Center(
                child: Container(
                  margin: const EdgeInsets.all(32),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
                  child: Column(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                    const Icon(Icons.refresh, size: 40, color: Colors.white),
                    Text(s('mediaOffline'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                  ]),
                ),
              ),
            ),
          if (_glyph != null)
            Center(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(_glyph),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 450),
                  builder: (_, t, child) => Opacity(
                    opacity: t < .3 ? t / .3 : (1 - t) / .7,
                    child: Transform.scale(scale: t < .3 ? .7 + t : 1 + (t - .3) / 7, child: child),
                  ),
                  child: _Disc(size: 64, child: _Svg(_glyph! ? _Svg.play : _Svg.pause, size: 34, filled: true)),
                ),
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: _hidden,
              child: AnimatedOpacity(opacity: _hidden ? 0 : 1, duration: const Duration(milliseconds: 250), child: _over(s, cs, ready)),
            ),
          ),
        ]),
      ),
    );
  }

  /// What lies over the clip.
  Widget _over(S s, ColorScheme cs, bool ready) {
    final p = widget.post, text = _text;
    const shadow = [Shadow(color: Color(0x99000000), offset: Offset(0, 1), blurRadius: 2)];
    return Stack(children: [
      // Who and what, over a shade that keeps them readable.
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: Stack(children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0x99000000), Color(0x00000000)])),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 32, 12, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
              GestureDetector(
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(accountId: p.account.id, initial: p.account))),
                child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                  Avatar(p.account.avatarUrl, size: 28, fallback: p.account.name),
                  Flexible(
                    child: Text(
                      p.account.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600, shadows: shadow),
                    ),
                  ),
                ]),
              ),
              if (_caption && text.isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .3),
                  child: SingleChildScrollView(
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(
                        text,
                        textDirection: directionOf(text),
                        style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.4, shadows: shadow),
                      ),
                    ),
                  ),
                ),
              Material(
                color: cs.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(99),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: PostCard(
                    post: p,
                    onDeleted: widget.onRemoved,
                    barEnd: text.isEmpty
                        ? const SizedBox.shrink()
                        : Semantics(
                            button: true,
                            label: s(_caption ? 'hideCaption' : 'showCaption'),
                            child: InkResponse(
                              radius: 17,
                              onTap: () => setState(() => _caption = !_caption),
                              child: SizedBox.square(
                                dimension: 34,
                                child: Center(child: _Svg(_Svg.caption, color: _caption ? cs.primary : cs.onSurfaceVariant)),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
      PositionedDirectional(top: 12, end: 12, child: widget.controls),
      PositionedDirectional(
        top: 56,
        end: 12,
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          if (ready && WideVideo.offeredFor(_c!))
            Tooltip(
              message: s('turnWide'),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _turnWide,
                child: const _Disc(size: 36, child: Icon(Icons.screen_rotation, size: 18, color: Colors.white)),
              ),
            ),
          widget.extra,
        ]),
      ),
      PositionedDirectional(
        top: 12 - _SeekRing.margin,
        start: 12 - _SeekRing.margin,
        child: ValueListenableBuilder(
          valueListenable: _c ?? _noVideo,
          builder: (_, v, child) => _SeekRing(position: v.position, duration: v.duration, onSeek: _seek, child: child!),
          child: Semantics(
            button: true,
            label: s(widget.muted ? 'unmute' : 'mute'),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onMute,
              child: _Disc(size: 34, child: _Svg(widget.muted ? _Svg.muted : _Svg.sound, filled: true)),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// How [text] reads, from its first letter with a direction (`dir="auto"`).
TextDirection directionOf(String text) {
  final m = RegExp(r'[A-Za-zÀ-ɏͰ-֏]|[֐-ࣿיִ-﷿ﹰ-ﻼ]').firstMatch(text)?.group(0);
  return m != null && RegExp(r'[֐-ࣿיִ-ﻼ]').hasMatch(m) ? TextDirection.rtl : TextDirection.ltr;
}

/// Where a dial at [last] lands when the finger is at [raw] (both 0–1 from
/// 12 o'clock, clockwise): crossing the top holds it at that end instead of
/// jumping to the other.
double dialProgress(double last, double raw) {
  if (last > .75 && raw < .25) return 1;
  if (last < .25 && raw > .75) return 0;
  if (last == 1 && raw < .5) return 1;
  if (last == 0 && raw > .5) return 0;
  return raw;
}

/// The progress ring around the mute button; its handle seeks.
class _SeekRing extends StatefulWidget {
  static const ring = 56.0, radius = 24.0;

  /// Room for the finger outside the drawn ring.
  static const margin = 8.0;
  final Duration position, duration;
  final ValueChanged<double> onSeek;
  final Widget child;
  const _SeekRing({required this.position, required this.duration, required this.onSeek, required this.child});
  @override
  State<_SeekRing> createState() => _SeekRingState();
}

class _SeekRingState extends State<_SeekRing> {
  double? _held; // where the finger holds the handle

  double get _progress => widget.duration > Duration.zero ? (widget.position.inMilliseconds / widget.duration.inMilliseconds).clamp(0.0, 1.0) : 0;

  void _move(Offset at) {
    final d = at - const Offset(_SeekRing.ring / 2 + _SeekRing.margin, _SeekRing.ring / 2 + _SeekRing.margin);
    var a = math.atan2(d.dy, d.dx) + math.pi / 2;
    if (a < 0) a += 2 * math.pi;
    setState(() => _held = dialProgress(_held ?? _progress, a / (2 * math.pi)));
    widget.onSeek(_held!);
  }

  void _release() => setState(() => _held = null);

  static String _clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    const side = _SeekRing.ring + 2 * _SeekRing.margin;
    final progress = _held ?? _progress;
    return SizedBox.square(
      dimension: side,
      child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
        Semantics(
          slider: true,
          value: _clock(widget.position),
          child: Listener(
            onPointerDown: (e) => _move(e.localPosition),
            onPointerMove: (e) => _move(e.localPosition),
            onPointerUp: (_) => _release(),
            onPointerCancel: (_) => _release(),
            // Takes the finger for itself: the feed must not scroll under it.
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: {EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(EagerGestureRecognizer.new, (_) {})},
              child: CustomPaint(
                size: const Size.square(side),
                painter: _RingPainter(progress, _held != null, Theme.of(context).colorScheme.primary),
              ),
            ),
          ),
        ),
        widget.child,
        // Comes and goes with the buttons around it.
        if (widget.duration > Duration.zero)
          Positioned(
            top: side - _SeekRing.margin + 4,
            left: -20,
            right: -20,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0x8C000000), borderRadius: BorderRadius.circular(99)),
                  child: Text(
                    '${_clock(widget.position)} / ${_clock(widget.duration)}',
                    textDirection: TextDirection.ltr,
                    softWrap: false,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final bool held;
  final Color color;
  const _RingPainter(this.progress, this.held, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, _SeekRing.radius, line..color = const Color(0x47FFFFFF));
    final turn = progress * 2 * math.pi;
    if (progress > 0) {
      canvas.drawArc(Rect.fromCircle(center: c, radius: _SeekRing.radius), -math.pi / 2, turn, false, line..color = color);
    }
    final at = c + Offset.fromDirection(turn - math.pi / 2, _SeekRing.radius);
    final r = held ? 7.0 : 4.0;
    canvas.drawCircle(at + const Offset(0, 1), r, Paint()..color = const Color(0x80000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1));
    canvas.drawCircle(at, r, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.held != held || old.color != color;
}

/// Shown only for a real wait: a quick start doesn't flash it.
class _Loading extends StatefulWidget {
  const _Loading();
  @override
  State<_Loading> createState() => _LoadingState();
}

class _LoadingState extends State<_Loading> {
  bool _shown = false;
  late final _timer = Timer(const Duration(milliseconds: 300), () => setState(() => _shown = true));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _shown
      ? const IgnorePointer(
          child: _Disc(
            size: 56,
            child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white, backgroundColor: Color(0x4DFFFFFF))),
          ),
        )
      : const SizedBox.shrink();
}

class _Disc extends StatelessWidget {
  final double size;
  final Widget child;
  final Color color;
  const _Disc({required this.size, required this.child, this.color = const Color(0x73000000)});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        child: child,
      );
}

class _RoundButton extends StatelessWidget {
  final String svg, label;
  final bool on, filled;
  final VoidCallback onTap;
  const _RoundButton({required this.svg, required this.label, required this.onTap, this.on = false, this.filled = false});
  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: _Disc(size: 36, color: on ? Theme.of(context).colorScheme.primary : const Color(0x73000000), child: _Svg(svg, filled: filled)),
          ),
        ),
      );
}

/// The see-through pill the search and the sort open in.
class _Glass extends StatelessWidget {
  final Widget child;
  const _Glass({required this.child});
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 20, offset: Offset(0, 6))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: Material(
              color: Theme.of(context).colorScheme.surface.withValues(alpha: .82),
              child: Padding(padding: const EdgeInsets.all(8), child: child),
            ),
          ),
        ),
      );
}

/// The player's icons, with the web's own shapes.
class _Svg extends StatelessWidget {
  static const advance = '<path d="M7 4l5 5 5-5M7 11l5 5 5-5M6 20h12"/>';
  static const play = '<path d="M8 5v14l11-7z"/>';
  static const pause = '<path d="M6 5h4v14H6zM14 5h4v14h-4z"/>';
  static const aspect = '<rect x="4" y="3" width="10" height="18" rx="2"/><path d="M17 8h3v8h-3"/>';
  static const globe = '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>';
  static const search = '<circle cx="11" cy="11" r="7"/><line x1="21" y1="21" x2="16.65" y2="16.65"/>';
  static const sort = '<path d="M3 6h18M6 12h12M10 18h4"/>';
  static const caption = '<path d="M4 7h16M4 12h16M4 17h10"/>';
  static const muted =
      '<path d="M3.63 3.63a.996.996 0 0 0 0 1.41L7.29 8.7 7 9H4a1 1 0 0 0-1 1v4a1 1 0 0 0 1 1h3l3.29 3.29c.63.63 1.71.18 1.71-.71v-4.17l4.18 4.18c-.49.37-1.02.68-1.6.91v2.06a8.9 8.9 0 0 0 3.02-1.32l1.65 1.65a.996.996 0 1 0 1.41-1.41L5.05 3.63a.996.996 0 0 0-1.42 0zM19 12c0 .82-.15 1.61-.41 2.34l1.53 1.53A8.9 8.9 0 0 0 21 12c0-4.28-2.99-7.86-7-8.77v2.06c2.89.86 5 3.54 5 6.71z"/>';
  static const sound =
      '<path d="M3 10v4a1 1 0 0 0 1 1h3l3.29 3.29c.63.63 1.71.18 1.71-.71V6.41c0-.89-1.08-1.34-1.71-.71L7 9H4a1 1 0 0 0-1 1zm13.5 2A4.5 4.5 0 0 0 14 7.97v8.05c1.48-.73 2.5-2.25 2.5-4.02zM14 3.23v2.06c2.89.86 5 3.54 5 6.71s-2.11 5.85-5 6.71v2.06c4.01-.91 7-4.49 7-8.77s-2.99-7.86-7-8.77z"/>';

  final String shape;
  final double size;
  final bool filled;
  final Color color;
  const _Svg(this.shape, {this.size = 18, this.filled = false, this.color = Colors.white});

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" '
        '${filled ? 'fill="#000"' : 'fill="none" stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"'}>$shape</svg>',
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
}
