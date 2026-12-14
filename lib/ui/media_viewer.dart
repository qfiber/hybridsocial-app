import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/image_cache.dart';
import '../core/models.dart';
import '../l10n/strings.dart';

/// Full-screen swipeable images. Videos and audio open in the system player
/// for now (alpha); an in-app player can come later.
class MediaViewer extends StatefulWidget {
  final List<Media> media;
  final int index;
  const MediaViewer({super.key, required this.media, this.index = 0});
  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  late final _pc = PageController(initialPage: widget.index);
  late int _i = widget.index;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final cur = widget.media[_i];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: widget.media.length > 1 ? Text('${_i + 1} / ${widget.media.length}') : null,
        actions: [
          IconButton(
            tooltip: s('openInBrowser'),
            icon: const Icon(Icons.open_in_new),
            onPressed: () => launchUrl(Uri.parse(cur.url), mode: LaunchMode.externalApplication),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: _pc,
            itemCount: widget.media.length,
            onPageChanged: (i) => setState(() => _i = i),
            itemBuilder: (_, i) {
              final m = widget.media[i];
              if (!m.isImage) {
                return Center(
                  child: FilledButton.icon(
                    onPressed: () => launchUrl(Uri.parse(m.url), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(s('openInBrowser')),
                  ),
                );
              }
              return InteractiveViewer(
                maxScale: 5,
                child: Center(child: CachedNetworkImage(cacheManager: AppImageCache.instance, imageUrl: m.url, fit: BoxFit.contain, placeholder: (_, _) => const CircularProgressIndicator())),
              );
            },
          ),
        ),
        if (cur.description != null)
          Container(
            width: double.infinity,
            color: Colors.black87,
            padding: const EdgeInsets.all(12),
            child: Text(cur.description!, style: const TextStyle(color: Colors.white)),
          ),
      ]),
    );
  }
}
