import 'package:flutter/material.dart';

/// v135/v137: "Mehr"-Symbol: weißes Quadrat mit abgerundeten Ecken und drei
/// waagrechten, ausgestanzten Punkten (zeigen die Hintergrundfarbe).
class SongMoreIcon extends StatelessWidget {
  /// Größe des Symbolfelds (wie bei [Icon.size]).
  final double size;
  final Color color;

  const SongMoreIcon({super.key, this.size = 24, this.color = Colors.white});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _SongMorePainter(color)),
    );
  }
}

class _SongMorePainter extends CustomPainter {
  final Color color;
  _SongMorePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide * 0.82;
    final rect = Rect.fromCenter(
        center: size.center(Offset.zero), width: side, height: side);
    canvas.saveLayer(rect.inflate(1), Paint());
    canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(side * 0.2)),
        Paint()..color = color);
    final clear = Paint()..blendMode = BlendMode.clear;
    final r = side * 0.095;
    final gap = side * 0.29;
    final c = rect.center;
    for (final dx in [-gap, 0.0, gap]) {
      canvas.drawCircle(c.translate(dx, 0), r, clear);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SongMorePainter old) => old.color != color;
}
