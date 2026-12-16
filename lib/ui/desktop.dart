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

/// Turns whole pages with the mouse wheel: one for each notch, however far the
/// system says a notch goes. Left to itself the list would jump by that
/// distance and stay between two pages. Goes inside each page, as the innermost
/// one to want the wheel is the one that gets it.
class WheelTurns extends StatefulWidget {
  final void Function(int by) onTurn;
  final Widget child;
  const WheelTurns({super.key, required this.onTurn, required this.child});
  @override
  State<WheelTurns> createState() => _WheelTurnsState();
}

/// Counts wheel movement into pages to turn: 1, -1 or 0. One count for all
/// pages, as the wheel goes on over the next one.
abstract final class _Notches {
  static double _sum = 0;
  static Duration _last = Duration.zero, _turned = Duration.zero;

  static int turn(PointerScrollEvent e) {
    final dy = e.scrollDelta.dy;
    final pause = e.timeStamp - _last, since = e.timeStamp - _turned;
    _last = e.timeStamp;
    // Fine wheels send a notch in many small parts.
    if (pause.inMilliseconds.abs() > 200 || _sum.sign != dy.sign) _sum = 0;
    // The turn before is still under way; what is left of a quick spin is let go.
    if (!since.isNegative && since < const Duration(milliseconds: 350)) return 0;
    _sum += dy;
    if (_sum.abs() < 30) return 0;
    _sum = 0;
    _turned = e.timeStamp;
    return dy > 0 ? 1 : -1;
  }
}

/// Over the pages of [controller], whose content feels no pointer while they
/// move: the list itself would then take the wheel and stop halfway.
class WheelHold extends StatelessWidget {
  final PageController controller;
  final Widget child;
  const WheelHold({super.key, required this.controller, required this.child});

  @override
  Widget build(BuildContext context) => Stack(children: [
        child,
        // In front, so it is asked first, but letting every touch through.
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerSignal: (e) {
              if (e is! PointerScrollEvent || !controller.hasClients || !controller.position.isScrollingNotifier.value) return;
              GestureBinding.instance.pointerSignalResolver.register(e, (_) {});
            },
          ),
        ),
      ]);
}

class _WheelTurnsState extends State<WheelTurns> {
  void _onWheel(PointerSignalEvent e) {
    final by = _Notches.turn(e as PointerScrollEvent);    if (by != 0) widget.onTurn(by);
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerSignal: (e) {
          if (e is PointerScrollEvent && e.scrollDelta.dy != 0) GestureBinding.instance.pointerSignalResolver.register(e, _onWheel);
        },
        child: widget.child,
      );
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
      if (position == null || !position.haveDimensions) return;
      if (position is! PageMetrics) return position.pointerScroll(e.scrollDelta.dy);
      final by = _Notches.turn(e);
      if (by == 0) return;
      final page = position.viewportDimension;
      final to = ((position.pixels / page).round() + by) * page;
      position.animateTo(to.clamp(position.minScrollExtent, position.maxScrollExtent), duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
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
