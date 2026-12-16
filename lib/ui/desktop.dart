import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// What a phone does with a finger, a computer does with the mouse: pages and
/// lists can be dragged with it too, also to refresh them.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

/// Keys that work while [child] is what the user is looking at, wherever the
/// focus is: not under a dialog or another page, nor in a tab behind.
class PageKeys extends StatefulWidget {
  final Map<SingleActivator, VoidCallback> keys;
  final Widget child;
  const PageKeys({super.key, required this.keys, required this.child});
  @override
  State<PageKeys> createState() => _PageKeysState();
}

class _PageKeysState extends State<PageKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool get _inView {
    if (!TickerMode.valuesOf(context).enabled) return false;
    // A tab's page is in a navigator of its own, inside a page of the app's.
    BuildContext? c = context;
    while (c != null) {
      final route = ModalRoute.of(c);
      if (route == null) return true;
      if (!route.isCurrent) return false;
      c = route.navigator?.context;
    }
    return true;
  }

  bool _onKey(KeyEvent e) {
    if (!mounted || e is KeyUpEvent) return false;
    for (final MapEntry(key: k, value: run) in widget.keys.entries) {
      if (!k.accepts(e, HardwareKeyboard.instance)) continue;
      // Arrows and the like belong to the text being written.
      final writing = primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
      final plain = !k.control && !k.alt && k.trigger != LogicalKeyboardKey.f5;
      if ((writing && plain) || !_inView) return false;
      run();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Lets the mouse wheel scroll the list in [child] from the empty margins
/// beside it, as a web page does.
class MarginScroll extends StatefulWidget {
  final Widget child;
  const MarginScroll({super.key, required this.child});
  @override
  State<MarginScroll> createState() => _MarginScrollState();
}

class _MarginScrollState extends State<MarginScroll> {
  BuildContext? _list;

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || e.scrollDelta.dy == 0) return;
    // Over the list itself, the list comes first and takes the event.
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final c = _list;
      if (c == null || !c.mounted) return;
      final position = Scrollable.maybeOf(c)?.position;
      if (position != null && position.haveDimensions) position.pointerScroll(e.scrollDelta.dy);
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: _onSignal,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) {
            if (n.depth == 0 && n.metrics.axis == Axis.vertical) _list = n.context;
            return false;
          },
          child: widget.child,
        ),
      );
}
