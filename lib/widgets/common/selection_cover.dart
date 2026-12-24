import 'package:flutter/material.dart';

import 'album_artwork.dart';

/// 1.37.0: Cover während der Mehrfachauswahl (Vorbild Musicolet): abgedunkelt
/// mit einem Kästchen, bei gewählten Titeln mit großem Haken.
class SelectionCover extends StatelessWidget {
  final String? coverArt;
  final double size;
  final bool selected;

  /// false = Liste ohne Cover, dann nur das Kästchen auf dunklem Grund.
  final bool showArtwork;

  const SelectionCover({
    super.key,
    required this.coverArt,
    required this.selected,
    this.size = 44,
    this.showArtwork = true,
  });

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      foregroundPainter: _CheckPainter(selected),
      child: showArtwork
          ? AlbumArtwork(coverArt: coverArt, size: size, borderRadius: 0)
          : null,
    ),
  );
}

/// Alle Maße als Anteil der Cover-Breite, aus der Bildschirmaufnahme gemessen.
class _CheckPainter extends CustomPainter {
  final bool selected;
  const _CheckPainter(this.selected);

  static const _left = 0.257, _top = 0.262, _right = 0.741, _bottom = 0.738;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0x8C000000),
    );

    final box = Path();
    if (selected) {
      // Der Haken ragt oben rechts über das Kästchen, dort ist es offen.
      box
        ..moveTo(0.66 * s, _top * s)
        ..lineTo(_left * s, _top * s)
        ..lineTo(_left * s, _bottom * s)
        ..lineTo(_right * s, _bottom * s)
        ..lineTo(_right * s, 0.47 * s);
    } else {
      box.addRect(Rect.fromLTRB(_left * s, _top * s, _right * s, _bottom * s));
    }
    canvas.drawPath(
      box,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.028 * s
        ..color = const Color(0x59FFFFFF),
    );
    if (!selected) return;

    final check = Path()
      ..addPolygon([
        for (final (x, y) in const [
          (0.347, 0.475),
          (0.408, 0.411),
          (0.5, 0.495),
          (0.771, 0.235),
          (0.84, 0.296),
          (0.5, 0.633),
        ])
          Offset(x * s, y * s),
      ], true);
    canvas.drawPath(
      check,
      Paint()
        ..color = const Color(0x99000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 0.02 * s),
    );
    canvas.drawPath(check, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.selected != selected;
}
