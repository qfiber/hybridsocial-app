import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a field takes the direction of what is written in it', (t) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: AutoDirection(controller: c, builder: (dir) => TextField(controller: c, textDirection: dir))),
    ));
    TextDirection? dir() => t.widget<EditableText>(find.byType(EditableText)).textDirection;
    for (final (text, want) in [('مرحبا', TextDirection.rtl), ('hello', TextDirection.ltr), ('שלום', TextDirection.rtl), ('', null)]) {
      await t.enterText(find.byType(TextField), text);
      await t.pump();
      expect(dir(), want, reason: text);
    }
  });

  testWidgets('the navigation bar has the colour of the app above it, not black', (t) async {
    Future<void> show(ThemeMode mode, {Widget? bottom}) async {
      await t.pumpWidget(MaterialApp(
        theme: ThemeData(scaffoldBackgroundColor: Colors.white),
        darkTheme: ThemeData.dark(),
        themeMode: mode,
        themeAnimationStyle: AnimationStyle.noAnimation,
        builder: (c, child) => SystemBars(color: mode == ThemeMode.dark ? const Color(0xFF0E0F15) : Colors.white, child: child!),
        home: Scaffold(appBar: AppBar(), bottomNavigationBar: bottom),
      ));
      await t.pumpAndSettle();
    }

    (Color?, Brightness?) bar() => (SystemChrome.latestStyle?.systemNavigationBarColor, SystemChrome.latestStyle?.systemNavigationBarIconBrightness);
    await show(ThemeMode.light);
    expect(bar(), (Colors.white, Brightness.dark));
    await show(ThemeMode.dark);
    expect(bar(), (const Color(0xFF0E0F15), Brightness.light));
    await show(ThemeMode.dark, bottom: const SystemBars(color: Color(0xFF1C1D27), child: SizedBox(height: 60, width: double.infinity)));
    expect(bar(), (const Color(0xFF1C1D27), Brightness.light));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
