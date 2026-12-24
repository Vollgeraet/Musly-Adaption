import 'package:flutter/material.dart';

import '../../models/song.dart';
import '../../utils/formatters.dart';
import 'dotted_text.dart';

const _miSansFallback = ['MiSans VF', 'mipro', 'miui', 'sans-serif'];

/// Aus der Schrift gemessen: Oberkante und Größe des Covers (knapp über den
/// Buchstaben des Titels bis knapp unter die des Albums), Oberkante der
/// Laufzeit und Breite eines Zeichens.
typedef _Metrics = ({
  double coverTop,
  double coverSize,
  double durationTop,
  double charWidth,
});

/// 1.37.7: Inhalt einer Titelzeile für Wiedergabelisten und Warteschlangen:
/// Cover, Titel, Interpret, Album mit Laufzeit und der Menüknopf.
class SongRow extends StatelessWidget {
  /// Zeilenhöhe in allen Listen.
  static const height = 74.0;

  static const titleSize = 15.0;
  static const subSize = 12.0;

  /// Abstand vom oberen Rand der Zeile bis zur Titelzeile.
  static const _textTop = 10.0;
  static const _trailingTop = 14.0;

  /// So weit ragt das Cover über den Titel und unter das Album hinaus.
  static const _coverAbove = 1.5;
  static const _coverBelow = 0.5;

  /// Höhe der Großbuchstaben und Tiefe von g, p, y in MiSans, als Anteil der
  /// Schriftgröße (aus der Schriftdatei gemessen).
  static const _capHeight = 0.74;
  static const _descender = 0.217;

  final Song song;

  /// Farbe von Titel, Interpret und Album.
  final Color color;
  final Color durationColor;
  final FontWeight titleWeight;

  /// Baut das Cover (oder was an seiner Stelle steht) in der passenden Größe.
  final Widget Function(double size) cover;
  final Widget trailing;

  /// So weit liegt der Inhalt schon unter dem oberen Rand der Zeile.
  final double inset;

  const SongRow({
    super.key,
    required this.song,
    required this.color,
    required this.durationColor,
    this.titleWeight = FontWeight.w400,
    required this.cover,
    required this.trailing,
    this.inset = 0,
  });

  static (Object, _Metrics)? _cached;

  static _Metrics _measure(
      TextStyle title, TextStyle sub, TextScaler scaler) {
    final key = (title.height, sub.height, scaler);
    final cached = _cached;
    if (cached != null && cached.$1 == key) return cached.$2;

    (double, double, double) measure(TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: '0', style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final result = (
        painter.height,
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
        painter.width,
      );
      painter.dispose();
      return result;
    }

    final (titleHeight, titleBaseline, _) = measure(title);
    final (subHeight, subBaseline, digit) = measure(sub);
    final top = _textTop +
        titleBaseline -
        scaler.scale(titleSize) * _capHeight -
        _coverAbove;
    final bottom = _textTop +
        titleHeight +
        subHeight +
        subBaseline +
        scaler.scale(subSize) * _descender +
        _coverBelow;
    final metrics = (
      coverTop: top,
      coverSize: bottom - top,
      durationTop: _textTop + titleHeight + subHeight,
      charWidth: digit,
    );
    _cached = (key, metrics);
    return metrics;
  }

  @override
  Widget build(BuildContext context) {
    final title = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
      fontFamily: 'MiSans',
      fontFamilyFallback: _miSansFallback,
      fontSize: titleSize,
      letterSpacing: 0,
      fontWeight: titleWeight,
      color: color,
    );
    final sub =
        title.copyWith(fontSize: subSize, fontWeight: FontWeight.w300);
    final m = _measure(title, sub, MediaQuery.textScalerOf(context));
    // Fehlt Interpret oder Album, rückt das andere auf.
    final info = [
      for (final text in [song.artist, song.album])
        if (text != null && text.isNotEmpty) text,
    ];
    final seconds = song.duration ?? 0;

    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: m.coverTop - inset),
            child: SizedBox.square(
                dimension: m.coverSize, child: cover(m.coverSize)),
          ),
          const SizedBox(width: 10), // v178
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: _textTop - inset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DottedText(song.title, style: title),
                  for (final text in info) DottedText(text, style: sub),
                ],
              ),
            ),
          ),
          // 1.37.10: Alle drei Zeilen enden ein Zeichen vor der Laufzeit.
          if (seconds > 0)
            Padding(
              padding: EdgeInsets.only(
                  left: m.charWidth, top: m.durationTop - inset),
              child: Text(FormatUtils.formatSeconds(seconds),
                  maxLines: 1, style: sub.copyWith(color: durationColor)),
            ),
          Padding(
            padding: EdgeInsets.only(top: _trailingTop - inset),
            child: trailing,
          ),
        ],
      ),
    );
  }
}
