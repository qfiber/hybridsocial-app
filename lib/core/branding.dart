import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'models.dart';

/// Colour emoji fonts of GNU/Linux, Windows and Apple systems. Android uses
/// its own whatever the list says.
const emojiFonts = ['Noto Color Emoji', 'Segoe UI Emoji', 'Apple Color Emoji'];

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

/// Lifts a brand colour for dark mode the way the web app does
/// (frontend/src/lib/stores/theme.ts `liftForDark`): +0.13 lightness, capped
/// at 0.82, and +0.05 saturation (#6c3edd becomes #9572eb).
Color liftForDark(Color c, [double deltaL = 0.13]) {
  final h = HSLColor.fromColor(c);
  return h
      .withLightness((h.lightness + deltaL).clamp(0.0, 0.82))
      .withSaturation((h.saturation + 0.05).clamp(0.0, 1.0))
      .toColor();
}

/// [target] recoloured to [source]'s hue, keeping its own saturation and
/// lightness (web `withHueOf`); a near-grey source turns the result grey.
Color withHueOf(Color target, Color source) {
  final t = HSLColor.fromColor(target);
  final src = HSLColor.fromColor(source);
  return HSLColor.fromAHSL(1, src.hue, src.saturation < 0.08 ? src.saturation : t.saturation, t.lightness).toColor();
}

/// The web app's designed palettes (frontend/src/app.css). Used for every
/// token the operator has not set, so an unconfigured server still looks
/// like its own web app rather than like stock Material.
class _Ramp {
  final Color bg, card, container, input, text, textSecondary, textTertiary, outline, border, error, secondary, chip;
  const _Ramp({
    required this.bg,
    required this.card,
    required this.container,
    required this.input,
    required this.text,
    required this.textSecondary,
    required this.textTertiary,
    required this.outline,
    required this.border,
    required this.error,
    required this.secondary,
    required this.chip,
  });

  static const light = _Ramp(
    bg: Color(0xFFF8FAFB),
    card: Color(0xFFFFFFFF),
    container: Color(0xFFECEEEF),
    input: Color(0xFFF2F4F5),
    text: Color(0xFF191C1D),
    textSecondary: Color(0xFF3D4949),
    textTertiary: Color(0xFF6B7A79),
    outline: Color(0xFFBCC9C8),
    border: Color(0x26BCC9C8), // rgba(188, 201, 200, 0.15)
    error: Color(0xFFBA1A1A),
    secondary: Color(0xFF3C6564),
    chip: Color(0xFFDDD6FB), // --color-secondary-container
  );

  static const dark = _Ramp(
    bg: Color(0xFF0E0F15),
    card: Color(0xFF1C1D27),
    container: Color(0xFF131319),
    input: Color(0xFF0A0A0F),
    text: Color(0xFFF6F5FB),
    textSecondary: Color(0xFFAEB0C2),
    textTertiary: Color(0xFF7E7F92),
    outline: Color(0xFF3A3B48),
    border: Color(0x24CAC8E6), // rgba(202, 200, 230, 0.14)
    error: Color(0xFFEF4444),
    secondary: Color(0xFFA7CBCA),
    chip: Color(0xFF2A2440),
  );
}

/// Builds the app's light and dark themes from the server's published theme,
/// with the same tokens and the same rules as the web app:
///  * light: the operator's colours as set, the web's defaults for the rest;
///  * dark ("hybrid dark model"): only the brand hues (primary, secondary,
///    accent, gradient) are derived from the light theme, lifted for dark;
///    everything else comes from the web's designed dark ramp; an explicit
///    `dark_<key>` always wins.
class Branding {
  final ServerTheme theme;
  Branding(this.theme);

  /// 'light' | 'dark' | 'auto', the operator's default.
  ThemeMode get operatorMode => switch (theme.mode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  /// Card radius. The web keeps its own radii whatever the operator picks
  /// (border_radius is only set as a data attribute nothing styles yet):
  /// cards 14 (--radius-xl), so only "sharp" is honoured here.
  double get radius => switch (theme['border_radius']) {
        'none' || 'sharp' => 2,
        _ => 14,
      };

  VisualDensity get density => switch (theme['density']) {
        'compact' => VisualDensity.compact,
        'spacious' => VisualDensity.comfortable,
        _ => VisualDensity.standard,
      };

  /// The web's fonts (bundled): Manrope, with Rubik for Arabic.
  static const webFonts = ['Manrope', 'Rubik'];

  /// The operator's font, if it is a named family (not a generic CSS one).
  /// Flutter falls back to the platform font when it isn't installed.
  String? get fontFamily {
    final v = theme['font_family'];
    if (v == null) return null;
    final first = v.split(',').first.trim().replaceAll('"', '').replaceAll("'", '');
    const generic = {'system-ui', 'sans-serif', 'serif', 'monospace', 'ui-sans-serif', '-apple-system', 'inherit'};
    return first.isEmpty || generic.contains(first) ? null : first;
  }

  // Built once: a new theme never equals the last, and the app would animate to it.
  late final _light = _build(Brightness.light), _dark = _build(Brightness.dark);
  ThemeData light() => _light;
  ThemeData dark() => _dark;

  /// A token for this brightness: in dark only `dark_<key>` (or, for brand
  /// keys, the lifted light value); in light the plain key.
  Color? _c(String key, Brightness b) {
    if (b == Brightness.light) return parseColor(theme[key]);
    final override = parseColor(theme['dark_$key']);
    if (override != null) return override;
    const brand = {'color_primary', 'color_secondary', 'color_accent', 'gradient_start', 'gradient_end'};
    final light = parseColor(theme[key]);
    return brand.contains(key) && light != null ? liftForDark(light) : null;
  }

  ThemeData _build(Brightness b) {
    final dark = b == Brightness.dark;
    final ramp = dark ? _Ramp.dark : _Ramp.light;
    final primary = _c('color_primary', b) ?? (dark ? const Color(0xFF8B5CF6) : defaultPrimary);
    final secondary = _c('color_secondary', b) ?? ramp.secondary;
    final accent = _c('color_accent', b) ?? secondary;
    final onPrimary = _c('color_primary_contrast', b) ?? Colors.white;
    final bg = _c('color_bg', b) ?? ramp.bg;
    final text = _c('color_text', b) ?? ramp.text;
    // Dark soft = a 16% tint of the brand over the page, as the web does.
    final soft = _c('color_primary_soft', b) ??
        (dark ? Color.alphaBlend(primary.withValues(alpha: .16), bg) : const Color(0xFFE6DDFB));
    final hover = _c('color_primary_hover', b) ??
        (dark ? withHueOf(const Color(0xFFA78BFA), primary) : const Color(0xFF5A2FC4));

    final scheme = ColorScheme.fromSeed(seedColor: primary, brightness: b).copyWith(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: soft,
      onPrimaryContainer: dark ? text : hover,
      secondary: secondary,
      secondaryContainer: soft,
      onSecondaryContainer: dark ? text : hover,
      tertiary: accent,
      error: _c('color_danger', b) ?? ramp.error,
      surface: bg,
      onSurface: text,
      onSurfaceVariant: _c('color_text_secondary', b) ?? ramp.textSecondary,
      // Web: cards/menus/bottom bar = surface-container-lowest (fixed by the
      // web's ramp, not an operator token); the header = --color-surface.
      surfaceContainerLowest: ramp.card,
      surfaceContainerLow: ramp.card,
      surfaceContainer: ramp.container,
      surfaceContainerHigh: ramp.input,
      surfaceContainerHighest: ramp.container,
      outline: ramp.outline,
      outlineVariant: _c('color_border', b) ?? ramp.border,
    );

    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    OutlineInputBorder field(Color c, [double w = 1]) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(radius), borderSide: BorderSide(color: c, width: w));
    final fam = fontFamily;
    final base = ThemeData(
      useMaterial3: true,
      brightness: b,
      fontFamily: fam ?? webFonts.first,
      // The system's colour emoji first: otherwise a computer may draw some
      // of them (❤ 😂 😢) from a plain font, in black and white.
      fontFamilyFallback: [...emojiFonts, ...(fam == null ? webFonts.sublist(1) : webFonts)],
    );
    return base.copyWith(
      colorScheme: scheme,
      visualDensity: density,
      scaffoldBackgroundColor: scheme.surface,
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        shape: shape.copyWith(side: BorderSide(color: scheme.outlineVariant)),
        elevation: 0,
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: _c('color_surface', b) ?? ramp.bg,
        toolbarHeight: 64,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: ramp.card,
        indicatorColor: soft,
        surfaceTintColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: s.contains(WidgetState.selected) ? primary : scheme.onSurfaceVariant),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surface,
        indicatorColor: soft,
        selectedIconTheme: IconThemeData(color: primary),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: primary, foregroundColor: onPrimary),
      // Web buttons are pills (app.css .btn: radius full, 14/600).
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: const StadiumBorder(), backgroundColor: primary, foregroundColor: onPrimary),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(shape: const StadiumBorder(), side: BorderSide(color: scheme.outline)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: ramp.card,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: ramp.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: scheme.outlineVariant)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: field(scheme.outline),
        enabledBorder: field(scheme.outline),
        focusedBorder: field(primary, 2),
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: primary),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primary,
        selectionColor: primary.withValues(alpha: .3),
        selectionHandleColor: primary,
      ),
      extensions: [
        BrandExtras(
          link: _c('color_text_link', b) ?? primary,
          gradient: _gradient(b, scheme),
          success: _c('color_success', b) ?? const Color(0xFF22C55E),
          warning: _c('color_warning', b) ?? const Color(0xFFF59E0B),
          info: _c('color_info', b) ?? const Color(0xFF3B82F6),
          wash: _c('color_bg_wash', b) ?? (dark ? const Color(0xFF1C1546) : const Color(0xFFF4F1FD)),
          chip: ramp.chip,
          textTertiary: ramp.textTertiary,
          header: _c('color_surface', b) ?? ramp.bg,
        ),
      ],
    );
  }

  /// CSS angle → Flutter alignments (0deg = to top, 90deg = to right).
  LinearGradient _gradient(Brightness b, ColorScheme s) {
    final start = _c('gradient_start', b) ?? s.primary;
    final end = _c('gradient_end', b) ?? s.secondary;
    final deg = double.tryParse((theme['gradient_direction'] ?? '135deg').replaceAll('deg', '').trim()) ?? 135;
    final r = deg * math.pi / 180;
    final to = Alignment(math.sin(r), -math.cos(r));
    return LinearGradient(colors: [start, end], begin: -to, end: to);
  }
}

/// Theme values Material has no slot for.
class BrandExtras extends ThemeExtension<BrandExtras> {
  final Color link;
  final LinearGradient gradient;
  final Color success, warning, info, wash;

  /// Hashtag chips / active rows (--color-secondary-container).
  final Color chip;

  /// Meta lines: edited, pinned, trending reason (--color-text-tertiary).
  final Color textTertiary;

  /// The top bar (--color-surface).
  final Color header;
  const BrandExtras({
    required this.link,
    required this.gradient,
    this.success = const Color(0xFF22C55E),
    this.warning = const Color(0xFFF59E0B),
    this.info = const Color(0xFF3B82F6),
    this.wash = const Color(0xFFF4F1FD),
    this.chip = const Color(0xFFDDD6FB),
    this.textTertiary = const Color(0xFF6B7A79),
    this.header = const Color(0xFFF8FAFB),
  });

  static BrandExtras of(BuildContext c) =>
      Theme.of(c).extension<BrandExtras>() ??
      BrandExtras(link: Theme.of(c).colorScheme.primary, gradient: const LinearGradient(colors: [defaultPrimary, Color(0xFF7183DA)]));

  @override
  BrandExtras copyWith({
    Color? link,
    LinearGradient? gradient,
    Color? success,
    Color? warning,
    Color? info,
    Color? wash,
    Color? chip,
    Color? textTertiary,
    Color? header,
  }) =>
      BrandExtras(
        link: link ?? this.link,
        gradient: gradient ?? this.gradient,
        success: success ?? this.success,
        warning: warning ?? this.warning,
        info: info ?? this.info,
        wash: wash ?? this.wash,
        chip: chip ?? this.chip,
        textTertiary: textTertiary ?? this.textTertiary,
        header: header ?? this.header,
      );

  @override
  BrandExtras lerp(ThemeExtension<BrandExtras>? other, double t) {
    if (other is! BrandExtras) return this;
    return BrandExtras(
      link: Color.lerp(link, other.link, t)!,
      gradient: LinearGradient.lerp(gradient, other.gradient, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      info: Color.lerp(info, other.info, t)!,
      wash: Color.lerp(wash, other.wash, t)!,
      chip: Color.lerp(chip, other.chip, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      header: Color.lerp(header, other.header, t)!,
    );
  }
}
