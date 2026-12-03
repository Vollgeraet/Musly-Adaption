import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:volume_controller/volume_controller.dart';
import '../../providers/player_provider.dart';

/// Kompakte Lautstärkeanzeige, die kurzzeitig anstelle der
/// Fortschrittsleiste eingeblendet wird, wenn das Lautstärke-Icon in
/// den Wiedergabe-Steuerelementen angetippt wird (Musicolet-Vorbild).
///
/// Hinweis: Android liefert die Systemlautstärke normiert (0.0-1.0);
/// die angezeigte Stufenzahl ist eine Annäherung auf einer üblichen
/// 15-stufigen Skala, da die exakte Stufenzahl des Geräts ohne
/// zusätzlichen nativen Code nicht auslesbar ist.
class VolumeQuickPopup extends StatefulWidget {
  const VolumeQuickPopup({super.key});

  @override
  State<VolumeQuickPopup> createState() => _VolumeQuickPopupState();
}

class _VolumeQuickPopupState extends State<VolumeQuickPopup> {
  bool _isDragging = false;
  double _dragValue = 0.0;
  double _systemVolume = 0.0;

  static const int _steps = 15;

  @override
  void initState() {
    super.initState();
    VolumeController.instance.showSystemUI = false;
    VolumeController.instance.getVolume().then((volume) {
      if (mounted) setState(() => _systemVolume = volume);
    });
    VolumeController.instance.addListener((volume) {
      if (mounted && !_isDragging) {
        setState(() => _systemVolume = volume);
      }
    });
  }

  @override
  void dispose() {
    VolumeController.instance.removeListener();
    super.dispose();
  }

  void _onVolumeChanged(double val, PlayerProvider player) {
    if (player.isRemotePlayback) {
      player.setVolume(val);
    } else {
      VolumeController.instance.setVolume(val);
      player.setVolume(val);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final isRemote = player.isRemotePlayback;
    final baseVolume = isRemote ? player.volume : _systemVolume;
    final currentVolume = _isDragging ? _dragValue : baseVolume;
    final stepLabel = (currentVolume.clamp(0.0, 1.0) * _steps).round().toString();
    final screenWidth = MediaQuery.of(context).size.width;

    // Gleiche Höhe wie die Fortschrittsleiste (30), damit sich beim Ein- und
    // Ausblenden nichts verschiebt oder skaliert.
    return SizedBox(
      height: 30,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          // Leiste beginnt dort, wo die Startzeit steht (linker Rand) und
          // endet bei ca. 75 % der Bildschirmbreite.
          final byScreen = screenWidth * 0.75 - (screenWidth - maxWidth) / 2;
          final barWidth = byScreen.clamp(maxWidth * 0.5, maxWidth * 0.9);

          double valueAt(double dx) =>
              (dx.clamp(0.0, barWidth) / barWidth).clamp(0.0, 1.0);

          return Row(
            children: [
              SizedBox(
                width: barWidth,
                height: 30,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (details) {
                    setState(() {
                      _isDragging = true;
                      _dragValue = baseVolume;
                    });
                  },
                  onHorizontalDragUpdate: (details) {
                    final val = valueAt(details.localPosition.dx);
                    setState(() => _dragValue = val);
                    _onVolumeChanged(val, player);
                  },
                  onHorizontalDragEnd: (details) =>
                      setState(() => _isDragging = false),
                  onTapDown: (details) {
                    final val = valueAt(details.localPosition.dx);
                    setState(() => _dragValue = val);
                    _onVolumeChanged(val, player);
                  },
                  child: CustomPaint(
                    size: Size(barWidth, 30),
                    painter: _RedDotSliderPainter(volume: currentVolume),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.volume_down_rounded,
                  color: Colors.white70, size: 18),
              const SizedBox(width: 4),
              Text(
                stepLabel,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RedDotSliderPainter extends CustomPainter {
  final double volume;
  _RedDotSliderPainter({required this.volume});

  @override
  void paint(Canvas canvas, Size size) {
    final trackPaint = Paint()..color = Colors.white24;
    final activePaint = Paint()..color = Colors.white70;
    final dotPaint = Paint()..color = Colors.redAccent;

    final y = size.height / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(0, y - 2, size.width, 4), const Radius.circular(2)),
      trackPaint,
    );
    final activeWidth = size.width * volume.clamp(0.0, 1.0);
    if (activeWidth > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(0, y - 2, activeWidth, 4), const Radius.circular(2)),
        activePaint,
      );
    }
    canvas.drawCircle(Offset(activeWidth, y), 6, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _RedDotSliderPainter oldDelegate) =>
      oldDelegate.volume != volume;
}
