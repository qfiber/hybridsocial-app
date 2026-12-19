import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/strings.dart';

/// How loud videos play, under the device's own volume: one choice for posts
/// and Streams, kept on this device. Muting is apart, so it is never 0.
abstract final class MediaVolume {
  static final level = ValueNotifier<double>(1);
  static bool _read = false;

  static Future<void> load() async {
    if (_read) return;
    _read = true;
    try {
      final v = (await SharedPreferences.getInstance()).getDouble('media_volume');
      if (v != null && v > 0 && v <= 1) level.value = v;
    } catch (e) {
      debugPrint('volume: $e');
    }
  }

  static Future<void> set(double v) async {
    if (v <= 0) return;
    level.value = v.clamp(0, 1);
    try {
      await (await SharedPreferences.getInstance()).setDouble('media_volume', level.value);
    } catch (e) {
      debugPrint('volume: $e');
    }
  }
}

/// Holding [child], or the mouse's right button on it, opens a volume slider
/// over it. It goes away by itself, or with a tap beside it.
class VolumeArea extends StatefulWidget {
  final double value;
  final ValueChanged<double> onChanged;
  final Widget child;
  const VolumeArea({super.key, required this.value, required this.onChanged, required this.child});
  @override
  State<VolumeArea> createState() => _VolumeAreaState();
}

class _VolumeAreaState extends State<VolumeArea> {
  bool _open = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _show() {
    setState(() => _open = true);
    _closeSoon();
  }

  void _close() {
    _timer?.cancel();
    if (mounted) setState(() => _open = false);
  }

  void _closeSoon() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 3), _close);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onLongPress: () {
          Feedback.forLongPress(context);
          _show();
        },
        onSecondaryTap: _show,
        child: Stack(fit: StackFit.passthrough, children: [
          widget.child,
          if (_open) ...[
            Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close)),
            Positioned.fill(
              child: Center(
                child: VolumePanel(
                  value: widget.value,
                  onStart: () => _timer?.cancel(),
                  onChanged: widget.onChanged,
                  onEnd: _closeSoon,
                ),
              ),
            ),
          ],
        ]),
      );
}

class VolumePanel extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback onStart, onEnd;
  const VolumePanel({super.key, required this.value, required this.onChanged, required this.onStart, required this.onEnd});

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(0.0, 1.0);
    return Container(
      // Without a height, a slider takes all there is.
      height: 56,
      constraints: const BoxConstraints(maxWidth: 280),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(99)),
      child: Material(
        type: MaterialType.transparency,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(v == 0 ? Icons.volume_off : (v < .5 ? Icons.volume_down : Icons.volume_up), color: Colors.white),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(activeTrackColor: Colors.white, inactiveTrackColor: Colors.white30, thumbColor: Colors.white, overlayColor: Colors.white24),
                child: Semantics(
                  label: S.of(context)('volume'),
                  child: Slider(value: v, onChangeStart: (_) => onStart(), onChanged: onChanged, onChangeEnd: (_) => onEnd()),
                ),
              ),
            ),
            SizedBox(width: 40, child: Text('${(v * 100).round()}%', textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontSize: 12))),
          ]),
        ),
      ),
    );
  }
}
