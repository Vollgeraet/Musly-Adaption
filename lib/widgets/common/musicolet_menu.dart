import 'package:flutter/material.dart';

/// v139: Gemeinsame Bausteine für die Einstellungs-Popups im
/// Musicolet-Stil (Wiedergabeliste, Player).

/// Zeile: Text 16, normal, System-Schrift, 12 oben/unten, Symbol 24 in
/// Textfarbe, 20 Abstand zum Text.
class MusicoletMenuRow extends StatelessWidget {
  static const double sidePadding = 16;
  static const double vPad = 11.5; // v155: Zeile 1 px niedriger
  static const TextStyle textStyle = TextStyle(
    fontFamily: 'MiSans',
    fontFamilyFallback: ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
    fontSize: 16,
    fontWeight: FontWeight.w400, // v153: eine Stufe dünner
    letterSpacing: 0,
  );

  final IconData? icon;
  final Widget? iconWidget;
  final String title;
  final VoidCallback? onTap;
  final bool enabled;
  final Color? iconColor;

  const MusicoletMenuRow({
    super.key,
    this.icon,
    this.iconWidget,
    required this.title,
    this.onTap,
    this.enabled = true,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // v154: gleiches Weiß wie der Titel im Song-Menü (titleMedium) –
    // onSurface ist bei Systemfarben (Material You) leicht gräulich.
    final textWhite =
        theme.textTheme.titleMedium?.color ?? theme.colorScheme.onSurface;
    final color = enabled ? textWhite : theme.disabledColor;
    // v156: Symbole wieder im ursprünglichen Weiß (onSurface).
    final iconCol = enabled
        ? (iconColor ?? theme.colorScheme.onSurface)
        : theme.disabledColor;
    final hasIcon = icon != null || iconWidget != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding:
              const EdgeInsets.fromLTRB(sidePadding, vPad, sidePadding, vPad),
          child: Row(
            children: [
              if (hasIcon) ...[
                SizedBox(
                  width: 24,
                  height: 24,
                  child: IconTheme(
                    data: IconThemeData(color: iconCol, size: 24),
                    child: iconWidget ?? Icon(icon, color: iconCol, size: 24),
                  ),
                ),
                const SizedBox(width: 20),
              ],
              Expanded(
                child: Text(title, style: textStyle.copyWith(color: color)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dünne Trennlinie (1,2 px), links und rechts so weit eingerückt wie die
/// Symbole.
class MusicoletThinDivider extends StatelessWidget {
  const MusicoletThinDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 1.2,
      margin: const EdgeInsets.fromLTRB(MusicoletMenuRow.sidePadding, 6,
          MusicoletMenuRow.sidePadding, 6),
      color: isDark ? Colors.white24 : Colors.black26,
    );
  }
}

/// A-B-Wiederholungs-Symbol wie in Musicolet: "A" oben links mit Pfeil
/// nach rechts, darunter Pfeil nach links mit "B" unten rechts.
class AbRepeatIcon extends StatelessWidget {
  final double size;
  final Color? color;
  const AbRepeatIcon({super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Colors.white;
    return CustomPaint(size: Size(size, size), painter: _AbPainter(c));
  }
}

class _AbPainter extends CustomPainter {
  final Color color;
  _AbPainter(this.color);

  void _letter(Canvas canvas, String t, Offset topLeft, double s) {
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(
          color: color,
          fontSize: 11 * s,
          height: 1.0,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, topLeft * s);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final p = Paint()..color = color;
    // Pfeil oben: nach rechts.
    canvas.drawRect(Rect.fromLTRB(10.5 * s, 5.6 * s, 19 * s, 7.4 * s), p);
    canvas.drawPath(
        Path()
          ..moveTo(22.5 * s, 6.5 * s)
          ..lineTo(18.5 * s, 3.3 * s)
          ..lineTo(18.5 * s, 9.7 * s)
          ..close(),
        p);
    // Pfeil unten: nach links.
    canvas.drawRect(Rect.fromLTRB(5 * s, 16.6 * s, 13.5 * s, 18.4 * s), p);
    canvas.drawPath(
        Path()
          ..moveTo(1.5 * s, 17.5 * s)
          ..lineTo(5.5 * s, 14.3 * s)
          ..lineTo(5.5 * s, 20.7 * s)
          ..close(),
        p);
    _letter(canvas, 'A', const Offset(2.2, 4.2), s);
    _letter(canvas, 'B', const Offset(14.6, 11.6), s);
  }

  @override
  bool shouldRepaint(_AbPainter old) => old.color != color;
}
