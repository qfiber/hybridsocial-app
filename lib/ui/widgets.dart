import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/image_cache.dart';
import '../core/branding.dart';
import '../l10n/strings.dart';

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
    final body = HtmlWidget(
      html,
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
          await launchUrl(u, mode: LaunchMode.externalApplication);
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

/// Wide screens (desktop, tablets) get a centered column instead of
/// stretched-out posts.
class ContentWidth extends StatelessWidget {
  final Widget child;
  const ContentWidth({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: child));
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

class _CollapsibleState extends State<Collapsible> {
  final _key = GlobalKey();
  bool _overflows = false;
  bool _open = false;

  void _measure() {
    final h = _key.currentContext?.size?.height ?? 0;
    final o = h > widget.maxHeight + 24; // don't fold for a line or so
    if (o != _overflows && mounted) setState(() => _overflows = o);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final s = S.of(context);
    final bg = Theme.of(context).cardTheme.color ?? Theme.of(context).colorScheme.surface;
    final inner = KeyedSubtree(key: _key, child: widget.child);
    if (_open || !_overflows) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        inner,
        if (_open) _pill(context, s('showLessPill'), Icons.expand_less, () => setState(() => _open = false), top: 12),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: widget.maxHeight,
        child: ShaderMask(
          shaderCallback: (r) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [bg, bg, bg.withValues(alpha: 0)],
            stops: const [0, .8, 1],
          ).createShader(r),
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: inner),
        ),
      ),
      _pill(context, s('showMorePill'), Icons.expand_more, () => setState(() => _open = true)),
    ]);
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
