import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:volume_controller/volume_controller.dart';
import '../../providers/player_provider.dart';
import '../../services/system_volume.dart';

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
  StreamSubscription<double>? _volumeSub;

  static const int _steps = 15;

  @override
  void initState() {
    super.initState();
    VolumeController.instance.showSystemUI = false;
    VolumeController.instance.getVolume().then((volume) {
      if (mounted) setState(() => _systemVolume = volume);
    });
    _volumeSub = SystemVolume.instance.changes.listen((volume) {
      if (mounted && !_isDragging) {
        setState(() => _systemVolume = volume);
      }
    });
  }

  @override
  void dispose() {
    _volumeSub?.cancel();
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
    final screenWidth = MediaQuery.sizeOf(context).width;

    // Der Platz im Layout bleibt so hoch wie die Fortschrittsleiste (30), das
    // Fenster selbst ist höher und ragt darüber hinaus (OverflowBox), damit
    // sich beim Einblenden nichts verschiebt oder skaliert.
    return SizedBox(
      height: 30,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          // Fenster beginnt links (wo die Startzeit steht) und endet bei ca.
          // 75 % der Bildschirmbreite.
          final byScreen = screenWidth * 0.75 - (screenWidth - maxWidth) / 2;
          final windowWidth = byScreen.clamp(maxWidth * 0.5, maxWidth);

          return OverflowBox(
            alignment: Alignment.centerLeft,
            minWidth: 0,
            maxWidth: windowWidth,
            minHeight: 0,
            maxHeight: 44,
            child: Container(
              width: windowWidth,
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xE62A2A2A),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(
                children: [
                  const Icon(Icons.volume_down_rounded,
                      color: Colors.white70, size: 22),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 24,
                    child: Text(
                      stepLabel,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final barWidth = c.maxWidth;
                        double valueAt(double dx) =>
                            (dx.clamp(0.0, barWidth) / barWidth)
                                .clamp(0.0, 1.0);
                        return GestureDetector(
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
                          child: SizedBox(
                            height: 30,
                            child: CustomPaint(
                              size: Size(barWidth, 30),
                              painter:
                                  _RedDotSliderPainter(volume: currentVolume),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  // Abstand rechts wie zwischen Symbol und Zahl, die Leiste
                  // endet also nicht am Fensterrand.
                  const SizedBox(width: 12),
                ],
              ),
            ),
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
