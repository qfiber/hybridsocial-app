import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hybridsocial/core/api.dart';
import 'package:hybridsocial/core/auth.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/state/app_state.dart';
import 'package:hybridsocial/ui/file_drop.dart';
import 'package:hybridsocial/ui/post_card.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _App extends AppState {
  final asked = <http.Request>[];
  @override
  late final Api api = Api('example.social', token: 't', client: MockClient((r) async {
    asked.add(r);
    return http.Response('{}', 200);
  }));
}

/// A picture of 2×1 pixels as Windows puts it on the clipboard: a BMP.
Uint8List bmp() {
  final b = ByteData(62);
  b.setUint8(0, 0x42);
  b.setUint8(1, 0x4D);
  b.setUint32(2, 62, Endian.little); // file size
  b.setUint32(10, 54, Endian.little); // where the pixels start
  b.setUint32(14, 40, Endian.little); // header size
  b.setInt32(18, 2, Endian.little); // width
  b.setInt32(22, 1, Endian.little); // height
  b.setUint16(26, 1, Endian.little); // planes
  b.setUint16(28, 24, Endian.little); // bits per pixel
  b.setUint32(34, 8, Endian.little); // pixel bytes, rows padded to 4
  for (final (i, v) in [0, 0, 255, 255, 0, 0].indexed) {
    b.setUint8(54 + i, v);
  }
  return b.buffer.asUint8List();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a pasted picture is sent as PNG or JPEG: a BMP becomes PNG', (t) async {
    await t.runAsync(() async {
      final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2]);
      expect((await FileDrop.asUploadable(png)).$2, 'png');
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);
      expect((await FileDrop.asUploadable(jpeg)).$2, 'jpg');
      final (data, ext) = await FileDrop.asUploadable(bmp());
      expect(ext, 'png');
      expect(data.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });
  });

  for (final lang in ['en', 'ar']) {
    testWidgets('with a mouse, resting on the like button opens the reactions, and one click reacts ($lang)', (t) async {
      t.view.physicalSize = const Size(500, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = S(lang);
      final app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
      final post = Post.fromJson({'id': 'p1', 'content': '<p>hello</p>', 'created_at': '2026-12-24T00:00:00Z', 'visibility': 'public', 'account': {'id': 'u', 'handle': 'u'}});
      await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          locale: Locale(lang),
          supportedLocales: S.supported,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: Padding(padding: const EdgeInsets.only(top: 200), child: SingleChildScrollView(child: PostCard(post: post)))),
        ),
      ));
      await t.pump(const Duration(milliseconds: 300));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byIcon(Symbols.thumb_up)));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip(s('react_love')), findsNothing, reason: 'not before 200 ms');
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byTooltip(s('react_love')), findsOneWidget);
      expect(t.takeException(), isNull);
      await mouse.moveTo(t.getCenter(find.byTooltip(s('react_love'))));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byTooltip(s('react_love')), findsOneWidget, reason: 'moving onto the row keeps it open');
      await t.tap(find.byTooltip(s('react_love')));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip(s('react_love')), findsNothing);
      expect(app.asked.where((r) => r.method == 'POST' && r.url.path.contains('react')), isNotEmpty);
      expect(app.asked.where((r) => r.method == 'POST' && r.url.path.contains('react')).first.body, contains('love'));
      await mouse.moveTo(const Offset(5, 5));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 15));
    });
  }

  testWidgets('touch keeps the dial: a finger resting on the button opens no row', (t) async {
    final app = _App()..active = Session(domain: 'example.social', token: 't', accountId: 'me', handle: 'me');
    final post = Post.fromJson({'id': 'p1', 'content': '<p>hello</p>', 'created_at': '2026-12-24T00:00:00Z', 'visibility': 'public', 'account': {'id': 'u', 'handle': 'u'}});
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        supportedLocales: S.supported,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SingleChildScrollView(child: PostCard(post: post))),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    final finger = await t.startGesture(t.getCenter(find.byIcon(Symbols.thumb_up)));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip(S('en')('react_love')), findsNothing);
    await finger.up();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 15));
  });
}
