import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/live.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'timeline.dart';

/// Keeps one of the server's event streams open while [child] is on screen:
/// not under another page, nor with the app in the background.
class LiveArea extends StatefulWidget {
  /// Null: nothing to listen to now.
  final String? path;
  final void Function(LiveEvent e) onEvent;

  /// After a time without the stream, whose events are lost.
  final VoidCallback? onReopen;
  final Widget child;
  const LiveArea({super.key, required this.path, required this.onEvent, this.onReopen, required this.child});
  @override
  State<LiveArea> createState() => _LiveAreaState();
}

class _LiveAreaState extends State<LiveArea> with WidgetsBindingObserver {
  LiveStream? _stream;
  bool _onScreen = true, _foreground = true, _opened = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onScreen = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(LiveArea old) {
    super.didUpdateWidget(old);
    if (old.path == widget.path) return;
    _stop();
    _opened = false;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  void _stop() {
    _stream?.stop();
    _stream = null;
  }

  void _sync() {
    final path = widget.path;
    if (path == null || !_onScreen || !_foreground) return _stop();
    if (_stream != null) return;
    final app = context.read<AppState>();
    _stream = LiveStream(
      api: () => app.api,
      path: path,
      onEvent: (e) => widget.onEvent(e),
      onOpen: () {
        if (_opened) widget.onReopen?.call();
        _opened = true;
      },
    )..start();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The new post [e] brings, or null. Replies belong to their conversation.
Post? newPostOf(LiveEvent e) {
  if (e.name != 'update' || e.map.isEmpty) return null;
  try {
    final p = Post.fromJson(e.map);
    return p.parentId == null ? p : null;
  } catch (_) {
    return null;
  }
}

/// A [LiveArea] whose new posts go to the list with the key [list].
class LivePosts extends StatelessWidget {
  final String? path;
  final GlobalKey<PagedListState<Post>> list;
  final Widget child;
  const LivePosts({super.key, required this.path, required this.list, required this.child});

  @override
  Widget build(BuildContext context) => LiveArea(
        path: path,
        onEvent: (e) {
          final p = newPostOf(e);
          if (p != null) list.currentState?.addLive(p);
        },
        onReopen: () => list.currentState?.checkNew(),
        child: child,
      );
}
