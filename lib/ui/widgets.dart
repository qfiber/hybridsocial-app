import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/image_cache.dart';
import '../core/branding.dart';
import '../core/open_external.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'desktop.dart';

class Avatar extends StatelessWidget {
  final String? url;
  final double size;
  final String fallback;
  const Avatar(this.url, {super.key, this.size = 44, this.fallback = '?'});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final letter = Text(fallback.isEmpty ? '?' : fallback.characters.first.toUpperCase(),
        style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.bold, fontSize: size * .4));
    // Avatars are always circles on the web (Avatar.svelte).
    return ClipRRect(
      borderRadius: BorderRadius.circular(size / 2),
      child: Container(
        width: size,
        height: size,
        color: cs.primaryContainer,
        alignment: Alignment.center,
        child: url == null
            ? letter
            : CachedNetworkImage(
                cacheManager: AppImageCache.instance,
                imageUrl: url!,
                width: size,
                height: size,
                // Decode at the size shown (×3 for sharp screens), not the upload's.
                memCacheWidth: (size * 3).round(),
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => letter,
              ),
      ),
    );
  }
}

/// A server's logo; handles SVG, raster images, and the `.bin` URLs some
/// servers use for uploaded logos (tried as raster, then SVG).
class NetImage extends StatelessWidget {
  final String url;
  final double? height;
  final double? width;
  final BoxFit fit;
  final Widget? fallback;
  final AlignmentGeometry alignment;
  const NetImage(this.url, {super.key, this.height, this.width, this.fit = BoxFit.contain, this.fallback, this.alignment = Alignment.center});

  @override
  Widget build(BuildContext context) {
    final fb = fallback ?? const SizedBox.shrink();
    if (url.toLowerCase().split('?').first.endsWith('.svg')) {
      return SvgPicture.network(url, height: height, width: width, fit: fit, alignment: alignment, placeholderBuilder: (_) => SizedBox(height: height, width: width));
    }
    return CachedNetworkImage(
      cacheManager: AppImageCache.instance,
      imageUrl: url,
      height: height,
      width: width,
      // No wider than it can be shown. One that fills its place is cut at the
      // sides, so it needs more.
      memCacheWidth: ((width == null ? MediaQuery.sizeOf(context).width : fit == BoxFit.cover ? width! * 2 : width!) * MediaQuery.devicePixelRatioOf(context)).round(),
      fit: fit,
      alignment: alignment.resolve(Directionality.of(context)),
      errorWidget: (_, _, _) => SvgPicture.network(url, height: height, width: width, fit: fit, alignment: alignment, errorBuilder: (_, _, _) => fb),
    );
  }
}

const _blocks = {'p', 'li', 'blockquote', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'pre'};

final _rtlChar = RegExp(r'[֐-ࣿיִ-﷿ﹰ-﻿]');
final _ltrChar = RegExp(r'[A-Za-zÀ-ɏͰ-ϿЀ-ӿ]');
final _skip = RegExp(r'(https?://\S+)|([#@]\S+)');

/// The direction of [text]'s first strong letter (Unicode's "first strong"
/// rule, as dir="auto" uses), or null if it has none. Links, hashtags and
/// mentions are skipped so "#غزة …" or "https://… نص" go by their words.
TextDirection? textDirectionOf(String text) {
  var t = text.replaceAll(_skip, ' ');
  if (t.trim().isEmpty) t = text;
  for (final r in t.runes) {
    final c = String.fromCharCode(r);
    if (_rtlChar.hasMatch(c)) return TextDirection.rtl;
    if (_ltrChar.hasMatch(c)) return TextDirection.ltr;
  }
  return null;
}

/// Builds a text field with the direction of what [controller] holds, for
/// fields whose parent doesn't rebuild at every letter.
class AutoDirection extends StatelessWidget {
  final TextEditingController controller;
  final Widget Function(TextDirection? dir) builder;
  const AutoDirection({super.key, required this.controller, required this.builder});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(valueListenable: controller, builder: (_, v, _) => builder(textDirectionOf(v.text)));
}

/// Gives Android's navigation bar the [color] shown above it. Flutter's own
/// styles paint it black.
class SystemBars extends StatelessWidget {
  final Color color;
  final Widget child;
  const SystemBars({super.key, required this.color, required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = ThemeData.estimateBrightnessForColor(color) == Brightness.dark;
    return AnnotatedRegion(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        systemNavigationBarColor: color,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        // Android 15 and up ignore the colour and show the app through the
        // bar, under a tint of the system's unless this is off.
        systemNavigationBarContrastEnforced: false,
      ),
      child: child,
    );
  }
}

/// Renders post/bio HTML with links in the server's link colour.
class HtmlBody extends StatelessWidget {
  final String html;
  final void Function(Uri uri)? onLink;
  final TextStyle? style;
  const HtmlBody(this.html, {super.key, this.onLink, this.style});

  @override
  Widget build(BuildContext context) {
    final link = BrandExtras.of(context).link;
    final dir = textDirectionOf(html.replaceAll(RegExp(r'<[^>]*>'), ' '));
    final (remoteMedia, domain) = context.select((AppState a) => (a.remoteMedia, a.active?.domain));
    final body = HtmlWidget(
      html,
      // The setting covers images inside the text too: loading one tells its
      // server that this post was read, and from where.
      customWidgetBuilder: (e) {
        if (e.localName != 'img' || remoteMedia) return null;
        final host = Uri.tryParse(e.attributes['src'] ?? '')?.host ?? '';
        return host.isEmpty || host == domain ? null : InlineCustomWidget(child: Text(e.attributes['alt'] ?? ''));
      },
      textStyle: style ?? Theme.of(context).textTheme.bodyLarge,
      customStylesBuilder: (e) {
        // Like the web's dir="auto": each paragraph takes the direction of
        // its own first strong letter, so a German or English post reads
        // left-to-right inside the Arabic UI with its punctuation and
        // hashtags in place.
        if (_blocks.contains(e.localName)) {
          final dir = textDirectionOf(e.text);
          if (dir != null) return {'direction': dir == TextDirection.rtl ? 'rtl' : 'ltr', 'text-align': 'start'};
        }
        if (e.localName == 'a') return {'color': '#${link.toARGB32().toRadixString(16).substring(2)}', 'text-decoration': 'none'};
        if (e.classes.contains('invisible')) return {'display': 'none'};
        if (e.classes.contains('ellipsis')) return {'text-overflow': 'ellipsis'};
        return null;
      },
      onTapUrl: (url) async {
        final u = Uri.tryParse(url);
        if (u == null) return false;
        if (onLink != null) {
          onLink!(u);
        } else {
          await openExternal(u);
        }
        return true;
      },
    );
    return dir == null ? body : Directionality(textDirection: dir, child: body);
  }
}

/// Centered message with an optional retry button.
class Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final VoidCallback? onRetry;
  const Notice({super.key, required this.icon, required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: Text(s('retry'))),
          ],
        ]),
      ),
    );
  }
}

void toast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(text)));

/// A thin line while the server can't be reached: what is on screen was kept.
class OfflineStrip extends StatelessWidget {
  final String domain;
  const OfflineStrip(this.domain, {super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: Api.unreachable,
        builder: (context, gone, _) {
          if (!gone.contains(domain)) return const SizedBox.shrink();
          final cs = Theme.of(context).colorScheme;
          return Semantics(
            liveRegion: true,
            child: Container(
              width: double.infinity,
              color: cs.surfaceContainerHigh,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(S.of(context)('offline'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ),
          );
        },
      );
}

/// Wide screens (desktop, tablets) get a centered column instead of
/// stretched-out posts.
class ContentWidth extends StatelessWidget {
  final Widget child;
  const ContentWidth({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      MarginScroll(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: child)));
}

/// Caps a long post body at [maxHeight] with a fade and a "show more"
/// toggle, like the web's post card (collapsedHeight = 248).
class Collapsible extends StatefulWidget {
  final Widget child;
  final double maxHeight;
  const Collapsible({super.key, required this.child, this.maxHeight = 248});
  @override
  State<Collapsible> createState() => _CollapsibleState();
}

/// Folding is decided during layout, in the same pass that sizes the
/// text, so a post never changes height after it is built: measuring after
/// the frame made the feed jump whenever a post scrolled back into view.
class _CollapsibleState extends State<Collapsible> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    return _Fold(
      maxHeight: widget.maxHeight,
      open: _open,
      fade: cs.surfaceContainerLowest,
      children: [
        widget.child,
        _open
            ? _pill(context, s('showLessPill'), Icons.expand_less, () => setState(() => _open = false), top: 12)
            : _pill(context, s('showMorePill'), Icons.expand_more, () => setState(() => _open = true)),
      ],
    );
  }

  /// The web's "عرض المزيد" pill: bordered, 12/600, secondary text.
  Widget _pill(BuildContext context, String label, IconData icon, VoidCallback onTap, {double top = 8}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 8, 4),
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border.all(color: cs.outlineVariant),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
              const SizedBox(width: 2),
              Icon(icon, size: 18, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Fold extends MultiChildRenderObjectWidget {
  final double maxHeight;
  final bool open;
  final Color fade;
  const _Fold({required this.maxHeight, required this.open, required this.fade, required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFold(maxHeight, open, fade);

  @override
  void updateRenderObject(BuildContext context, _RenderFold r) => r
    ..maxHeight = maxHeight
    ..open = open
    ..fade = fade;
}

class _FoldData extends ContainerBoxParentData<RenderBox> {}

/// Two children: the content and the pill. Content taller than
/// [maxHeight] (by more than a line) is cut at it with a fade, and the pill
/// goes under it; shorter content shows whole and the pill is left out.
class _RenderFold extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _FoldData>, RenderBoxContainerDefaultsMixin<RenderBox, _FoldData> {
  _RenderFold(this._maxHeight, this._open, this._fade);

  double _maxHeight;
  set maxHeight(double v) {
    if (v == _maxHeight) return;
    _maxHeight = v;
    markNeedsLayout();
  }

  bool _open;
  set open(bool v) {
    if (v == _open) return;
    _open = v;
    markNeedsLayout();
  }

  Color _fade;
  set fade(Color v) {
    if (v == _fade) return;
    _fade = v;
    markNeedsPaint();
  }

  bool _overflows = false;
  double _shown = 0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FoldData) child.parentData = _FoldData();
  }

  @override
  void performLayout() {
    final content = firstChild!, pill = childAfter(content)!;
    final inner = BoxConstraints(minWidth: constraints.maxWidth, maxWidth: constraints.maxWidth);
    content.layout(inner, parentUsesSize: true);
    final h = content.size.height;
    _overflows = h > _maxHeight + 24; // don't fold for a line or so
    _shown = _overflows && !_open ? _maxHeight : h;
    (content.parentData! as _FoldData).offset = Offset.zero;
    if (_overflows) {
      pill.layout(inner, parentUsesSize: true);
      (pill.parentData! as _FoldData).offset = Offset(0, _shown);
      size = constraints.constrain(Size(constraints.maxWidth, _shown + pill.size.height));
    } else {
      pill.layout(inner.copyWith(maxHeight: 0, minHeight: 0));
      size = constraints.constrain(Size(constraints.maxWidth, h));
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final content = firstChild!, pill = childAfter(content)!;
    if (_overflows && !_open) {
      final clip = offset & Size(size.width, _shown);
      context.pushClipRect(needsCompositing, offset, Offset.zero & Size(size.width, _shown), (c, o) => c.paintChild(content, o));
      // Fade the last lines into the card.
      final band = Rect.fromLTWH(clip.left, clip.bottom - 56, clip.width, 56);
      context.canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_fade.withValues(alpha: 0), _fade],
          ).createShader(band),
      );
    } else {
      context.paintChild(content, offset);
    }
    if (_overflows) context.paintChild(pill, offset + (pill.parentData! as _FoldData).offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final content = firstChild!, pill = childAfter(content)!;
    if (_overflows) {
      final o = (pill.parentData! as _FoldData).offset;
      if (result.addWithPaintOffset(offset: o, position: position, hitTest: (r, p) => pill.hitTest(r, position: p))) return true;
    }
    if (position.dy > _shown) return false;
    return content.hitTest(result, position: position);
  }
}
