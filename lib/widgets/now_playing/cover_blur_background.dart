import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// v146: Hintergrund der Player-Ansicht: das Cover, je nach Stufe
/// unterschiedlich stark weichgezeichnet und abgedunkelt (Musicolet
/// "Unscharfer Hintergrund"). Stufe 0 = einfarbig grau.
class CoverBlurBackground extends StatelessWidget {
  final ImageProvider? image;
  final int level;
  final Widget child;

  const CoverBlurBackground({
    super.key,
    required this.image,
    required this.level,
    required this.child,
  });

  static const _grey = Color(0xFF303030);

  @override
  Widget build(BuildContext context) {
    final img = image;
    Widget bg;
    if (level <= 0 || img == null) {
      bg = const ColoredBox(color: _grey);
    } else {
      // Weichzeichnung in logischen Pixeln; das Bild wird verkleinert
      // dekodiert (spart Speicher/Rechenzeit, sieht weichgezeichnet gleich
      // aus).
      final sigma = switch (level) { 1 => 6.0, 2 => 18.0, _ => 45.0 };
      final darken = switch (level) { 1 => 0.45, 2 => 0.38, _ => 0.30 };
      bg = Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
                sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror),
            child: Image(
              image: ResizeImage(img, width: 400, allowUpscaling: false),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, __, ___) => const ColoredBox(color: _grey),
            ),
          ),
          ColoredBox(color: Colors.black.withValues(alpha: darken)),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: bg),
        child,
      ],
    );
  }
}
