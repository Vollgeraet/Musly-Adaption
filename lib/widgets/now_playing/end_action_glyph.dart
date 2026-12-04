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
    // Einheitliches 1:1-Feld, Icon mittig.
    return SizedBox(
      width: size,
      height: size,
      child: Center(child: Icon(icon, size: size, color: c)),
    );
  }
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
