import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';

import '../core/private_dir.dart';
import '../l10n/strings.dart';

/// On a computer: files dragged from the file manager onto [child], and
/// pictures or files pasted with Ctrl+V (⌘V) while typing in it, go to
/// [onFiles]. Elsewhere [child] as it is: phones share into the app.
class FileDrop extends StatefulWidget {
  final Widget child;
  final void Function(List<String> paths) onFiles;

  /// Off while nothing more can be added.
  final bool enabled;
  const FileDrop({super.key, required this.child, required this.onFiles, this.enabled = true});

  static bool get offered => !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  /// The clipboard's files, else its picture saved as a file; empty when it
  /// holds neither, such as when it holds text.
  static Future<List<String>> fromClipboard() async {
    try {
      final files = [
        for (final f in await Pasteboard.files())
          if (f.isNotEmpty && FileSystemEntity.isFileSync(_path(f))) _path(f),
      ];
      if (files.isNotEmpty) return files;
      final bytes = await Pasteboard.image;
      if (bytes == null || bytes.isEmpty) return const [];
      final (data, ext) = await asUploadable(bytes);
      final dir = await privateTempDir();
      final file = File('${dir.path}/pasted-${DateTime.now().millisecondsSinceEpoch}.$ext');
      await file.writeAsBytes(data);
      return [file.path];
    } catch (_) {
      return const [];
    }
  }

  /// Some systems give file:// addresses.
  static String _path(String f) => f.startsWith('file://') ? Uri.parse(f).toFilePath() : f;

  /// PNG and JPEG as they are; anything else, such as the BMP that Windows
  /// copies, becomes PNG, which every server takes.
  static Future<(Uint8List, String)> asUploadable(Uint8List bytes) async {
    bool starts(List<int> sig) => bytes.length >= sig.length && [for (var i = 0; i < sig.length; i++) bytes[i]].join(',') == sig.join(',');
    if (starts(const [0x89, 0x50, 0x4E, 0x47])) return (bytes, 'png');
    if (starts(const [0xFF, 0xD8, 0xFF])) return (bytes, 'jpg');
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    if (png == null) throw const FormatException('not a picture');
    return (png.buffer.asUint8List(), 'png');
  }

  /// Whether [e] is the keys that paste: Ctrl+V, or ⌘V on a Mac.
  static bool isPaste(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.keyV) return false;
    final k = HardwareKeyboard.instance;
    if (k.isShiftPressed || k.isAltPressed) return false;
    return !kIsWeb && Platform.isMacOS ? k.isMetaPressed : k.isControlPressed;
  }

  @override
  State<FileDrop> createState() => _FileDropState();
}

class _FileDropState extends State<FileDrop> {
  bool _over = false;

  /// Ctrl+V: what the clipboard holds as files or a picture is attached; text
  /// is pasted into the field as before.
  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (!widget.enabled || !FileDrop.isPaste(e)) return KeyEventResult.ignored;
    final target = FocusManager.instance.primaryFocus?.context;
    () async {
      final files = await FileDrop.fromClipboard();
      if (!mounted) return;
      if (files.isNotEmpty) return widget.onFiles(files);
      if (target != null && target.mounted) Actions.maybeInvoke(target, const PasteTextIntent(SelectionChangedCause.keyboard));
    }();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!FileDrop.offered) return widget.child;
    final cs = Theme.of(context).colorScheme;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _key,
      child: DropTarget(
        enable: widget.enabled,
        onDragEntered: (_) => setState(() => _over = true),
        onDragExited: (_) => setState(() => _over = false),
        onDragDone: (d) {
          setState(() => _over = false);
          final paths = [for (final f in d.files) if (f.path.isNotEmpty) f.path];
          if (paths.isNotEmpty) widget.onFiles(paths);
        },
        child: Stack(children: [
          widget.child,
          if (_over)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: .08),
                    border: Border.all(color: cs.primary, width: 2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(99)),
                    child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                      Icon(Symbols.upload_file, color: cs.onPrimary),
                      Text(S.of(context)('dropFiles'), style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
