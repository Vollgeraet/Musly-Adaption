import 'package:flutter/material.dart';

/// 1.25.0: Menü-Symbole nach dem Musicolet-Vorbild, die es in den
/// Material-Symbolen nicht gibt. Gezeichnet auf dem gleichen 24er-Raster;
/// Größe und Farbe kommen wie bei [Icon] aus dem [IconTheme].
class QueueAppendIcon extends StatelessWidget {
  const QueueAppendIcon({super.key});

  @override
  Widget build(BuildContext context) => _MenuIcon(_paintQueueAppend);

  /// Drei Zeilen, unten rechts ein kleines Dreieck.
  static void _paintQueueAppend(Canvas canvas, Color color) {
    final p = Paint()..color = color;
    canvas.drawRect(const Rect.fromLTWH(2.5, 5, 17, 2), p);
    canvas.drawRect(const Rect.fromLTWH(2.5, 9, 17, 2), p);
    canvas.drawRect(const Rect.fromLTWH(2.5, 13, 13, 2), p);
    canvas.drawPath(
      Path()
        ..moveTo(17.4, 13)
        ..lineTo(22.3, 16)
        ..lineTo(17.4, 19)
        ..close(),
      p,
    );
  }
}

/// Audio-Cutter: Ausschnitt zwischen zwei Schnittmarken, außen gedämpft
/// der abgeschnittene Rest.
class AudioCutterIcon extends StatelessWidget {
  const AudioCutterIcon({super.key});

  @override
  Widget build(BuildContext context) => _MenuIcon(_paintCutter);

  static void _paintCutter(Canvas canvas, Color color) {
    final p = Paint()..color = color;
    final dim = Paint()..color = color.withValues(alpha: color.a * 0.5);
    canvas.drawRect(const Rect.fromLTWH(0, 7.9, 3, 8.2), dim);
    canvas.drawRect(const Rect.fromLTWH(21, 7.9, 3, 8.2), dim);
    canvas.drawRect(const Rect.fromLTWH(4.4, 3, 1.6, 18), p);
    canvas.drawRect(const Rect.fromLTWH(18, 3, 1.6, 18), p);
    canvas.drawRect(const Rect.fromLTWH(6.8, 7, 10.4, 10), p);
  }
}

class _MenuIcon extends StatelessWidget {
  final void Function(Canvas canvas, Color color) paint;
  const _MenuIcon(this.paint);

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return CustomPaint(
      size: Size.square(theme.size ?? 24),
      painter: _MenuIconPainter(paint, theme.color ?? Colors.white),
    );
  }
}

class _MenuIconPainter extends CustomPainter {
  final void Function(Canvas canvas, Color color) draw;
  final Color color;
  _MenuIconPainter(this.draw, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    draw(canvas, color);
  }

  @override
  bool shouldRepaint(_MenuIconPainter old) =>
      old.color != color || old.draw != draw;
}
