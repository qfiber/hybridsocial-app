import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/l10n/strings.dart';
import 'package:hybridsocial/ui/file_preview.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('the kind goes by the name', () {
    expect([for (final n in ['a.MP4', 'b.avi', 'c.m4a', 'd.ogg', 'e.jpg', 'f']) LocalMedia.kindOf(n)], ['video', 'video', 'audio', 'audio', 'image', 'image']);
  });

  testWidgets('a picture opens large from its thumbnail, and closes', (t) async {
    final dir = Directory.systemTemp.createTempSync('preview');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.png')
      ..writeAsBytesSync(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
    final media = LocalMedia(file.path, kind: 'image');
    final s = S(const Locale('ar'));
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (c) => Center(child: SizedBox(width: 104, height: 104, child: GestureDetector(onTap: () => showFilePreview(c, media), child: FileThumb(media))))),
    ));
    await t.tap(find.byType(FileThumb));
    await t.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await t.tap(find.byTooltip(S.of(t.element(find.byType(InteractiveViewer)))('closePreview')));
    await t.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(s('closePreview'), 'إغلاق المعاينة');
  });
}
