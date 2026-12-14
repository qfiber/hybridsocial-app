import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SizedBox(width: 400, child: child))));

void main() {
  testWidgets('a long post is folded from the first frame, with no later resize', (t) async {
    final key = GlobalKey();
    await t.pumpWidget(_app(Collapsible(key: key, child: const SizedBox(height: 900))));
    final first = t.getSize(find.byKey(key)).height;
    expect(first, lessThan(400)); // 248 plus the pill
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(t.getSize(find.byKey(key)).height, first);

    await t.tap(find.byIcon(Icons.expand_more));
    await t.pump();
    expect(t.getSize(find.byKey(key)).height, greaterThan(900));
    await t.ensureVisible(find.byIcon(Icons.expand_less));
    await t.tap(find.byIcon(Icons.expand_less));
    await t.pump();
    expect(t.getSize(find.byKey(key)).height, first);
  });

  testWidgets('a short post shows whole, without the pill', (t) async {
    final key = GlobalKey();
    await t.pumpWidget(_app(Collapsible(key: key, child: const SizedBox(height: 120))));
    expect(t.getSize(find.byKey(key)).height, 120);
    expect(find.byIcon(Icons.expand_more).hitTestable(), findsNothing);
  });
}
