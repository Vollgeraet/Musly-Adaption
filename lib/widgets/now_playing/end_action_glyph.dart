import 'package:flutter/material.dart' hide RepeatMode;
import '../../providers/player_provider.dart';

/// Bauformen der Musicolet-artigen Wiedergabe-Symbole.
enum EndGlyphKind {
  /// Nur das Zeichen ("1" bzw. "Q"): Wiedergabe beenden.
  char,

  /// Zeichen steht auf einem Pfeil: nächsten Titel / nächste Warteschlange.
  charArrow,

  /// Zeichen + gleich hoher Strich, beides steht auf einem Pfeil:
  /// nächstes Lied laden und pausieren.
  charBarArrow,

  /// Wiederholen-Schleife mit dem Zeichen in der Mitte.
  repeat,
}

/// Zeichnet ein einzelnes Symbol. Alle Maße sind auf ein 24er-Raster
/// bezogen und skalieren mit [size] (= Höhe).
class EndActionGlyph extends StatelessWidget {
  final String char;
  final EndGlyphKind kind;
  final double size;
  final Color? color;

  const EndActionGlyph({
    super.key,
    required this.char,
    required this.kind,
    this.size = 24,
    this.color,
  });

  /// Symbol für "Wenn ein Titel endet...".
  factory EndActionGlyph.song(SongEndAction a, RepeatMode mode,
      {double size = 24, Color? color}) {
    final kind = mode == RepeatMode.one
        ? EndGlyphKind.repeat
        : switch (a) {
            SongEndAction.stop => EndGlyphKind.char,
            SongEndAction.loadPause => EndGlyphKind.charBarArrow,
            SongEndAction.next => EndGlyphKind.charArrow,
          };
    return EndActionGlyph(char: '1', kind: kind, size: size, color: color);
  }

  /// Symbol für "Wenn die aktuelle Warteschlange endet...".
  factory EndActionGlyph.queue(QueueEndAction a, RepeatMode mode,
      {double size = 24, Color? color, bool queueRepeat = false}) {
    final kind = (mode == RepeatMode.all ||
            (mode == RepeatMode.one && queueRepeat))
        ? EndGlyphKind.repeat
        : (a == QueueEndAction.nextQueue
            ? EndGlyphKind.charArrow
            : EndGlyphKind.char);
    return EndActionGlyph(char: 'Q', kind: kind, size: size, color: color);
  }

  /// Material-Icons (Outlined) von fonts.google.com/icons:
  /// Titel:  looks_one (nur dieser eine), keyboard_tab (weiter, dann
  ///         Wand = Pause), trending_flat (weiter), repeat_one.
  /// Queue:  queue_music (nur diese Warteschlange), playlist_play
  ///         (nächste Warteschlange abspielen), repeat.
  IconData get icon {
    final isSong = char == '1';
    switch (kind) {
      case EndGlyphKind.char:
        return isSong ? Icons.looks_one_outlined : Icons.queue_music_outlined;
      case EndGlyphKind.charBarArrow:
        return Icons.keyboard_tab_outlined;
      case EndGlyphKind.charArrow:
        return isSong
            ? Icons.trending_flat_outlined
            : Icons.playlist_play_outlined;
      case EndGlyphKind.repeat:
        return isSong ? Icons.repeat_one_outlined : Icons.repeat_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Colors.white;
    // Wiederholen-Symbole: Material Symbols (fonts.google.com/icons),
    // Pfade 1:1 übernommen, da Flutters Icons nur die alten Material Icons
    // enthalten.
    if (kind == EndGlyphKind.repeat) {
      return CustomPaint(
        size: Size(size, size),
        painter: _SymbolPainter(
          char == '1' ? _symRepeatOne : _symRepeat,
          c,
        ),
      );
    }
    // Nächsten Titel spielen: "1" aus MUI PlusOne (ohne Plus) schwebt knapp
    // über Material Symbols "trending_flat" (Pfeil an der Unterstrich-
    // Position); nicht größer als "Titel wiederholen".
    if (kind == EndGlyphKind.charArrow && char == '1') {
      return CustomPaint(
        size: Size(size, size),
        painter: _SymbolPainter(_symNextTrack, c),
      );
    }
    // Einheitliches 1:1-Feld, Icon mittig.
    return SizedBox(
      width: size,
      height: size,
      child: Center(child: Icon(icon, size: size, color: c)),
    );
  }
}

// Material Symbols "repeat" / "repeat_one" (Outlined, 400, 24 px),
// Apache 2.0. Koordinaten im 24er-Raster, je Liste ein Polygon (x, y, ...).
const List<List<double>> _symRepeat = [
  [7.0, 22.0, 3.0, 18.0, 7.0, 14.0, 8.4, 15.45, 6.85, 17.0, 17.0, 17.0, 17.0, 13.0, 19.0, 13.0, 19.0, 19.0, 6.85, 19.0, 8.4, 20.55, 7.0, 22.0],
  [5.0, 11.0, 5.0, 5.0, 17.15, 5.0, 15.6, 3.45, 17.0, 2.0, 21.0, 6.0, 17.0, 10.0, 15.6, 8.55, 17.15, 7.0, 7.0, 7.0, 7.0, 11.0, 5.0, 11.0],
];
const List<List<double>> _symRepeatOne = [
  [11.5, 15.0, 11.5, 10.5, 10.0, 10.5, 10.0, 9.0, 13.0, 9.0, 13.0, 15.0, 11.5, 15.0],
  [7.0, 22.0, 3.0, 18.0, 7.0, 14.0, 8.4, 15.45, 6.85, 17.0, 17.0, 17.0, 17.0, 13.0, 19.0, 13.0, 19.0, 19.0, 6.85, 19.0, 8.4, 20.55, 7.0, 22.0],
  [5.0, 11.0, 5.0, 5.0, 17.15, 5.0, 15.6, 3.45, 17.0, 2.0, 21.0, 6.0, 17.0, 10.0, 15.6, 8.55, 17.15, 7.0, 7.0, 7.0, 7.0, 11.0, 5.0, 11.0],
];


// "1" aus MUI PlusOne + Material Symbols "trending_flat" (beide Apache 2.0),
// zusammengesetzt im 24er-Raster.
const List<List<double>> _symNextTrack = [
  // v56: 1 um 1,5 kürzer (oben gekappt), Stamm 0,5 dicker (2,5 statt 2,0),
  // Unterkante 0,25 höher, damit der Abstand zum dickeren Schaft bleibt.
  // v57: 1 nach links, Fahne endet 0,5 vor dem linken Rand des Pfeils (x=3).
  // v58–v60: insgesamt 2,5 nach rechts, 1,25 nach oben.
  [6.000, 3.762, 6.000, 5.582, 8.500, 5.082, 8.500, 14.062, 11.000, 14.062, 11.000, 2.562],
  // Pfeil: Schaft 0,5 dicker (2,346 statt 1,846), symmetrisch zur Spitze.
  // v58: Schaft 0,25 dünner (2,096), symmetrisch.
  [16.385, 21.438, 15.069, 20.146, 16.883, 18.333, 3.000, 18.333, 3.000, 16.237, 16.883, 16.237, 15.092, 14.423, 16.408, 13.131, 20.538, 17.285, 16.385, 21.438],
];

class _SymbolPainter extends CustomPainter {
  final List<List<double>> polys;
  final Color color;
  _SymbolPainter(this.polys, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final path = Path();
    for (final p in polys) {
      path.moveTo(p[0] * s, p[1] * s);
      for (var i = 2; i < p.length; i += 2) {
        path.lineTo(p[i] * s, p[i + 1] * s);
      }
      path.close();
    }
    canvas.drawPath(path, Paint()..color = color..isAntiAlias = true);
  }

  @override
  bool shouldRepaint(covariant _SymbolPainter old) =>
      old.polys != polys || old.color != color;
}

/// Zusammenfassung beider Einstellungen für den Knopf im Player,
/// z. B. "1 | Q" = bei Titelende und Warteschlangenende stoppen.
class EndActionSummaryIcon extends StatelessWidget {
  final PlayerProvider player;
  final Color color;
  final double size;

  const EndActionSummaryIcon({
    super.key,
    required this.player,
    required this.color,
    this.size = 22,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        EndActionGlyph.song(player.songEndAction, player.repeatMode,
            size: size, color: color),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: size * 0.2),
          child: Container(
            width: 1.2,
            height: size * 0.7,
            color: color.withValues(alpha: 0.6),
          ),
        ),
        EndActionGlyph.queue(player.queueEndAction, player.repeatMode,
            size: size, color: color, queueRepeat: player.queueRepeat),
      ],
    );
  }
}
