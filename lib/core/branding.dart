import 'package:material_ui/material_ui.dart';

import 'models.dart';

/// HybridSocial's own colours, used before sign-in and for any token the
/// server's operator has not set.
const defaultPrimary = Color(0xFF6C3EDD);

Color? parseColor(String? v) {
  if (v == null) return null;
  var s = v.trim();
  if (s.startsWith('#')) s = s.substring(1);
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  if (s.length == 6) s = 'FF$s';
  if (s.length == 8 && v.trim().startsWith('#') && v.trim().length == 9) {
    // CSS #RRGGBBAA → Flutter AARRGGBB
    s = s.substring(6) + s.substring(0, 6);
  }
  final n = int.tryParse(s, radix: 16);
  return n == null ? null : Color(n);
}

/// Builds the app's light and dark themes from the server's published theme,
/// the same tokens the web app uses (color_primary, color_bg, dark_* …).
/// The web derives dark from light; we do the same with Material's
/// ColorScheme.fromSeed, then apply any explicit dark_* overrides.
class Branding {
  final ServerTheme theme;
  Branding(this.theme);

  /// 'light' | 'dark' | 'auto', the operator's default.
  ThemeMode get operatorMode => switch (theme.mode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  double get radius => switch (theme['border_radius']) {
        'none' || 'sharp' => 2,
        'small' => 6,
        'pill' || 'full' => 24,
        'large' => 18,
        _ => 12,
      };

  VisualDensity get density => switch (theme['density']) {
        'compact' => VisualDensity.compact,
        'spacious' => VisualDensity.comfortable,
        _ => VisualDensity.standard,
      };

  ThemeData light() => _build(Brightness.light);
  ThemeData dark() => _build(Brightness.dark);

  Color? _c(String key, Brightness b) =>
      b == Brightness.dark ? parseColor(theme['dark_$key']) : parseColor(theme[key]);

  ThemeData _build(Brightness b) {
    final dark = b == Brightness.dark;
    final primary = _c('color_primary', b) ?? parseColor(theme['color_primary']) ?? defaultPrimary;
    var scheme = ColorScheme.fromSeed(seedColor: primary, brightness: b);

    // Light side: the operator's exact colours. Dark side: only explicit
    // dark_* values, plus the primary — light backgrounds must not leak in.
    scheme = scheme.copyWith(
      primary: dark ? (_c('color_primary', b) ?? scheme.primary) : primary,
      onPrimary: _c('color_primary_contrast', b) ?? (dark ? scheme.onPrimary : Colors.white),
      primaryContainer: _c('color_primary_soft', b) ?? scheme.primaryContainer,
      secondary: _c('color_secondary', b) ?? scheme.secondary,
      tertiary: _c('color_accent', b) ?? scheme.tertiary,
      error: _c('color_danger', b) ?? scheme.error,
      surface: _c('color_bg', b) ?? scheme.surface,
      surfaceContainerLow: _c('color_surface', b) ?? scheme.surfaceContainerLow,
      onSurface: _c('color_text', b) ?? scheme.onSurface,
      onSurfaceVariant: _c('color_text_secondary', b) ?? scheme.onSurfaceVariant,
      outlineVariant: _c('color_border', b) ?? scheme.outlineVariant,
    );

    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      visualDensity: density,
      scaffoldBackgroundColor: scheme.surface,
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        shape: shape.copyWith(side: BorderSide(color: scheme.outlineVariant)),
        elevation: 0,
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      appBarTheme: AppBarTheme(backgroundColor: scheme.surface, foregroundColor: scheme.onSurface, scrolledUnderElevation: 1),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: shape)),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: shape)),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radius)),
        filled: true,
        fillColor: scheme.surfaceContainerLow,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      extensions: [BrandExtras(link: _c('color_text_link', b) ?? scheme.primary, gradient: _gradient(b, scheme))],
    );
  }

  LinearGradient _gradient(Brightness b, ColorScheme s) {
    final start = _c('gradient_start', b) ?? parseColor(theme['gradient_start']) ?? s.primary;
    final end = _c('gradient_end', b) ?? parseColor(theme['gradient_end']) ?? s.secondary;
    return LinearGradient(colors: [start, end], begin: Alignment.topLeft, end: Alignment.bottomRight);
  }
}

/// Theme values Material has no slot for.
class BrandExtras extends ThemeExtension<BrandExtras> {
  final Color link;
  final LinearGradient gradient;
  const BrandExtras({required this.link, required this.gradient});

  static BrandExtras of(BuildContext c) =>
      Theme.of(c).extension<BrandExtras>() ??
      BrandExtras(link: Theme.of(c).colorScheme.primary, gradient: const LinearGradient(colors: [defaultPrimary, Color(0xFF7183DA)]));

  @override
  BrandExtras copyWith({Color? link, LinearGradient? gradient}) =>
      BrandExtras(link: link ?? this.link, gradient: gradient ?? this.gradient);

  @override
  BrandExtras lerp(ThemeExtension<BrandExtras>? other, double t) {
    if (other is! BrandExtras) return this;
    return BrandExtras(link: Color.lerp(link, other.link, t)!, gradient: LinearGradient.lerp(gradient, other.gradient, t)!);
  }
}
