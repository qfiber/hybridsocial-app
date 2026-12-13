import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .28),
      child: Container(
        width: size,
        height: size,
        color: cs.primaryContainer,
        alignment: Alignment.center,
        child: url == null
            ? letter
            : CachedNetworkImage(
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
  const NetImage(this.url, {super.key, this.height, this.width, this.fit = BoxFit.contain, this.fallback});

  @override
  Widget build(BuildContext context) {
    final fb = fallback ?? const SizedBox.shrink();
    if (url.toLowerCase().split('?').first.endsWith('.svg')) {
      return SvgPicture.network(url, height: height, width: width, fit: fit, placeholderBuilder: (_) => SizedBox(height: height, width: width));
    }
    return CachedNetworkImage(
      imageUrl: url,
      height: height,
      width: width,
      fit: fit,
      errorWidget: (_, _, _) => SvgPicture.network(url, height: height, width: width, fit: fit, errorBuilder: (_, _, _) => fb),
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
    return HtmlWidget(
      html,
      textStyle: style ?? Theme.of(context).textTheme.bodyLarge,
      customStylesBuilder: (e) {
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
