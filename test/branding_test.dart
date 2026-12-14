import 'package:flutter_test/flutter_test.dart';
import 'package:hybridsocial/core/branding.dart';
import 'package:hybridsocial/core/models.dart';
import 'package:hybridsocial/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';

String hex(Color c) => '#${c.toARGB32().toRadixString(16).substring(2)}';

void main() {
  test('liftForDark gives what the web computes for #6c3edd', () {
    // Worked through frontend/src/lib/stores/theme.ts by hand: #9572eb.
    expect(hex(liftForDark(const Color(0xFF6C3EDD))), '#9572eb');
  });

  test('dark theme uses the web dark ramp, not light backgrounds', () {
    final b = Branding(ServerTheme({'color_primary': '#6c3edd', 'color_bg': '#ffffff', 'color_surface': '#f8fafc'}));
    final d = b.dark().colorScheme;
    expect(hex(d.surface), '#0e0f15');
    expect(hex(d.surfaceContainerLow), '#1c1d27');
    final l = b.light().colorScheme;
    expect(hex(l.primary), '#6c3edd');
    expect(hex(l.surface), '#ffffff');
  });

  test('dark_* overrides win', () {
    final b = Branding(ServerTheme({'color_primary': '#6c3edd', 'dark_color_primary': '#00ff00', 'dark_color_bg': '#101010'}));
    expect(hex(b.dark().colorScheme.primary), '#00ff00');
    expect(hex(b.dark().colorScheme.surface), '#101010');
  });

  test('text direction follows the first strong letter', () {
    expect(textDirectionOf('Zahlreiche Störungen bei Instagram.'), TextDirection.ltr);
    expect(textDirectionOf('عاجل | مجمع ناصر الطبي'), TextDirection.rtl);
    expect(textDirectionOf('#Gaza عاجل'), TextDirection.rtl);
    expect(textDirectionOf('https://example.org نص'), TextDirection.rtl);
    expect(textDirectionOf('🙂 123'), isNull);
  });
}
