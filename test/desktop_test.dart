import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/ui/desktop.dart';
import 'package:hybridsocial/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('page keys work in view only, and leave plain keys to the text being written', (t) async {
    var downs = 0, reloads = 0;
    final nav = GlobalKey<NavigatorState>();
    final shown = ValueNotifier(true);
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: shown,
          builder: (_, on, _) => TickerMode(
            enabled: on,
            child: PageKeys(
              keys: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () => downs++,
                const SingleActivator(LogicalKeyboardKey.f5): () => reloads++,
              },
              child: const TextField(),
            ),
          ),
        ),
      ),
    ));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    expect((downs, reloads), (1, 1));

    await t.tap(find.byType(TextField));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    expect((downs, reloads), (1, 2), reason: 'the arrow moves in the text');
    primaryFocus!.unfocus();

    shown.value = false;
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    expect(reloads, 2, reason: 'in a tab behind');

    shown.value = true;
    nav.currentState!.push(DialogRoute(context: nav.currentContext!, builder: (_) => const AlertDialog()));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    expect(reloads, 2, reason: 'under a dialog');
  });

  testWidgets('the wheel scrolls the list from the margins, and once over it', (t) async {
    t.view.physicalSize = const Size(1200, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = ScrollController();
    await t.pumpWidget(MaterialApp(
      home: ContentWidth(child: ListView.builder(controller: c, itemExtent: 100, itemCount: 50, itemBuilder: (_, i) => Text('$i'))),
    ));
    await t.pump();
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    for (final (at, to) in const [(Offset(40, 300), 120.0), (Offset(600, 300), 240.0)]) {
      await t.sendEventToBinding(mouse.hover(at));
      await t.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
      await t.pump();
      expect(c.offset, to);
    }
  });

  testWidgets('from the margins the wheel turns whole pages', (t) async {
    t.view.physicalSize = const Size(1200, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = PageController();
    await t.pumpWidget(MaterialApp(
      home: ContentWidth(child: PageView.builder(controller: c, scrollDirection: Axis.vertical, itemCount: 5, itemBuilder: (_, i) => Text('$i'))),
    ));
    await t.pump();
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    for (final (dy, to) in const [(53.0, 1.0), (120.0, 2.0), (-53.0, 1.0)]) {
      final at = Duration(seconds: 100 + to.toInt() + (dy < 0 ? 5 : 0));
      await t.sendEventToBinding(mouse.hover(const Offset(40, 300), timeStamp: at));
      await t.sendEventToBinding(mouse.scroll(Offset(0, dy), timeStamp: at));
      await t.pumpAndSettle();
      expect(c.page, to);
    }
  });

  testWidgets('the mouse drags a list', (t) async {
    final c = ScrollController();
    await t.pumpWidget(MaterialApp(
      scrollBehavior: const AppScrollBehavior(),
      home: ListView.builder(controller: c, itemExtent: 100, itemCount: 50, itemBuilder: (_, i) => Text('$i')),
    ));
    await t.drag(find.byType(ListView), const Offset(0, -200), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(c.offset, greaterThan(100));
  });
}
