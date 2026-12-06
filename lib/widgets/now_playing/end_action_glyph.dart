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
          char == '1' ? _symRepeatOne : _symRepeatQ,
          c,
        ),
      );
    }
    // Nächsten Titel spielen: "1" aus MUI PlusOne (ohne Plus) schwebt knapp
    // über Material Symbols "trending_flat" (Pfeil an der Unterstrich-
    // Position); nicht größer als "Titel wiederholen".
    // v71: Warteschlange: "Q" allein bzw. "Q" über dem Pfeil.
    if (kind == EndGlyphKind.char && char == 'Q') {
      return CustomPaint(
        size: Size(size, size),
        painter: _SymbolPainter(_symStopQ, c),
      );
    }
    if (kind == EndGlyphKind.charArrow && char == 'Q') {
      return CustomPaint(
        size: Size(size, size),
        painter: _SymbolPainter([..._symNextQueueQ, _symNextTrack[1]], c),
      );
    }
    if (kind == EndGlyphKind.char && char == '1') {
      return CustomPaint(
        size: Size(size, size),
        painter: _SymbolPainter(_symStopOne, c),
      );
    }
    if (kind == EndGlyphKind.charBarArrow) {
      return CustomPaint(
        size: Size(size, size),
        painter: _SymbolPainter(_symLoadPause, c),
      );
    }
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
  // v63: innere 1 = die 1 aus "Nächsten Titel spielen", auf 6 px Höhe skaliert.
  [10.293, 10.043, 10.293, 10.993, 11.533, 10.497, 11.533, 15.000, 12.967, 15.000, 12.967, 9.000],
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
  // v61: Haken steiler (Abfall 2,0 statt 1,2 auf 5 Breite, Dicke gleich).
  // v62: langer Strich 0,25 breiter (2,75), je 0,125 nach links und rechts.
  [6.000, 4.562, 6.000, 6.382, 8.375, 5.432, 8.375, 14.062, 11.125, 14.062, 11.125, 2.562],
  // Pfeil: Schaft 0,5 dicker (2,346 statt 1,846), symmetrisch zur Spitze.
  // v58: Schaft 0,25 dünner (2,096), symmetrisch.
  [16.385, 21.438, 15.069, 20.146, 16.883, 18.333, 3.000, 18.333, 3.000, 16.237, 16.883, 16.237, 15.092, 14.423, 16.408, 13.131, 20.538, 17.285, 16.385, 21.438],
];

// v63: "Wiedergabe beenden" = dieselbe 1 ohne Pfeil, Stamm mittig.
// v68: 15,25 px hoch, Unterkante bei 19.
const List<List<double>> _symStopOne = [
  [7.027, 6.402, 7.027, 8.816, 10.177, 7.556, 10.177, 19.000, 13.823, 19.000, 13.823, 3.750],
];

// v71: "Q" (Roboto, wght 900, Apache 2.0/OFL) für "Wiedergabe beenden" (Warteschlange), mittig.
const List<List<double>> _symStopQ = [
  [14.058, 15.510, 17.962, 18.606, 15.865, 20.375, 12.029, 17.279],
  [18.125, 10.538, 18.125, 11.106, 18.118, 11.502, 18.097, 11.888, 18.062, 12.263, 18.013, 12.629, 17.950, 12.983, 17.873, 13.328, 17.783, 13.662, 17.678, 13.986, 17.560, 14.298, 17.431, 14.599, 17.290, 14.888, 17.137, 15.166, 16.973, 15.432, 16.796, 15.686, 16.608, 15.928, 16.409, 16.159, 16.199, 16.377, 15.979, 16.582, 15.751, 16.773, 15.513, 16.952, 15.266, 17.117, 15.011, 17.269, 14.745, 17.408, 14.471, 17.534, 14.189, 17.645, 13.899, 17.742, 13.602, 17.824, 13.298, 17.891, 12.987, 17.943, 12.668, 17.980, 12.343, 18.002, 12.010, 18.010, 11.674, 18.002, 11.346, 17.980, 11.026, 17.943, 10.713, 17.891, 10.407, 17.824, 10.108, 17.742, 9.817, 17.645, 9.534, 17.534, 9.258, 17.408, 8.992, 17.269, 8.735, 17.117, 8.488, 16.952, 8.250, 16.773, 8.021, 16.582, 7.802, 16.377, 7.591, 16.159, 7.392, 15.928, 7.204, 15.686, 7.027, 15.432, 6.863, 15.166, 6.710, 14.888, 6.569, 14.599, 6.440, 14.298, 6.322, 13.986, 6.217, 13.662, 6.127, 13.328, 6.050, 12.983, 5.987, 12.629, 5.938, 12.263, 5.903, 11.888, 5.882, 11.502, 5.875, 11.106, 5.875, 10.538, 5.882, 10.142, 5.903, 9.756, 5.938, 9.380, 5.987, 9.014, 6.050, 8.659, 6.127, 8.314, 6.217, 7.979, 6.322, 7.654, 6.440, 7.340, 6.569, 7.038, 6.709, 6.748, 6.861, 6.470, 7.024, 6.204, 7.198, 5.949, 7.384, 5.707, 7.582, 5.476, 7.790, 5.258, 8.007, 5.053, 8.234, 4.861, 8.471, 4.683, 8.718, 4.517, 8.974, 4.365, 9.239, 4.227, 9.514, 4.101, 9.798, 3.989, 10.089, 3.893, 10.388, 3.811, 10.694, 3.744, 11.007, 3.692, 11.327, 3.655, 11.655, 3.632, 11.990, 3.625, 12.323, 3.632, 12.649, 3.655, 12.968, 3.692, 13.280, 3.744, 13.585, 3.811, 13.883, 3.893, 14.173, 3.989, 14.457, 4.101, 14.732, 4.227, 14.998, 4.365, 15.255, 4.517, 15.502, 4.683, 15.741, 4.861, 15.969, 5.053, 16.189, 5.258, 16.399, 5.476, 16.599, 5.707, 16.787, 5.949, 16.964, 6.204, 17.129, 6.470, 17.282, 6.748, 17.424, 7.038, 17.554, 7.340, 17.673, 7.654, 17.779, 7.979, 17.871, 8.314, 17.948, 8.659, 18.012, 9.014, 18.061, 9.380, 18.097, 9.756, 18.118, 10.142, 18.125, 10.538],
  [14.692, 11.106, 14.692, 10.519, 14.690, 10.263, 14.681, 10.015, 14.667, 9.775, 14.648, 9.542, 14.623, 9.317, 14.592, 9.099, 14.556, 8.890, 14.514, 8.688, 14.467, 8.493, 14.415, 8.307, 14.357, 8.128, 14.294, 7.958, 14.226, 7.795, 14.153, 7.641, 14.074, 7.494, 13.990, 7.356, 13.901, 7.225, 13.807, 7.103, 13.708, 6.989, 13.605, 6.883, 13.496, 6.786, 13.382, 6.697, 13.263, 6.616, 13.139, 6.543, 13.011, 6.479, 12.878, 6.423, 12.741, 6.376, 12.600, 6.338, 12.454, 6.308, 12.304, 6.286, 12.149, 6.274, 11.990, 6.269, 11.825, 6.274, 11.665, 6.286, 11.510, 6.308, 11.361, 6.338, 11.217, 6.376, 11.078, 6.423, 10.945, 6.479, 10.817, 6.543, 10.695, 6.616, 10.578, 6.697, 10.465, 6.786, 10.358, 6.883, 10.256, 6.989, 10.159, 7.103, 10.067, 7.225, 9.981, 7.356, 9.899, 7.494, 9.823, 7.641, 9.752, 7.795, 9.686, 7.958, 9.626, 8.128, 9.571, 8.307, 9.521, 8.493, 9.476, 8.688, 9.437, 8.890, 9.402, 9.099, 9.373, 9.317, 9.350, 9.542, 9.331, 9.775, 9.318, 10.015, 9.310, 10.263, 9.308, 10.519, 9.308, 11.106, 9.310, 11.359, 9.318, 11.605, 9.331, 11.844, 9.350, 12.076, 9.373, 12.300, 9.402, 12.517, 9.437, 12.726, 9.476, 12.928, 9.521, 13.122, 9.571, 13.309, 9.627, 13.488, 9.688, 13.660, 9.754, 13.824, 9.826, 13.980, 9.903, 14.128, 9.986, 14.269, 10.073, 14.402, 10.166, 14.526, 10.265, 14.642, 10.368, 14.750, 10.476, 14.849, 10.590, 14.940, 10.708, 15.022, 10.832, 15.096, 10.961, 15.162, 11.095, 15.218, 11.234, 15.266, 11.379, 15.305, 11.528, 15.336, 11.684, 15.358, 11.844, 15.371, 12.010, 15.375, 12.168, 15.371, 12.323, 15.358, 12.473, 15.336, 12.618, 15.305, 12.759, 15.266, 12.895, 15.218, 13.027, 15.162, 13.154, 15.096, 13.276, 15.022, 13.394, 14.940, 13.507, 14.849, 13.614, 14.750, 13.717, 14.642, 13.815, 14.526, 13.907, 14.402, 13.995, 14.269, 14.078, 14.128, 14.156, 13.980, 14.228, 13.824, 14.296, 13.660, 14.358, 13.488, 14.415, 13.309, 14.467, 13.122, 14.514, 12.928, 14.556, 12.726, 14.592, 12.517, 14.623, 12.300, 14.648, 12.076, 14.667, 11.844, 14.681, 11.605, 14.690, 11.359, 14.692, 11.106],
];

// v71: dasselbe "Q" über dem Pfeil aus _symNextTrack (Nächste Warteschlange).
// v73: 10 % kleiner als v71 (v72 verworfen), obere und linke Kante unverändert.
const List<List<double>> _symNextQueueQ = [
  [10.434, 10.622, 13.082, 12.722, 11.660, 13.922, 9.058, 11.822],
  [13.192, 7.251, 13.192, 7.636, 13.188, 7.904, 13.174, 8.166, 13.150, 8.421, 13.117, 8.668, 13.074, 8.909, 13.022, 9.143, 12.960, 9.369, 12.889, 9.589, 12.809, 9.801, 12.722, 10.005, 12.626, 10.201, 12.522, 10.389, 12.411, 10.569, 12.291, 10.742, 12.164, 10.906, 12.028, 11.063, 11.886, 11.210, 11.737, 11.349, 11.582, 11.479, 11.421, 11.601, 11.254, 11.713, 11.080, 11.816, 10.900, 11.910, 10.714, 11.995, 10.523, 12.071, 10.326, 12.136, 10.125, 12.192, 9.919, 12.237, 9.708, 12.272, 9.492, 12.298, 9.271, 12.313, 9.045, 12.318, 8.818, 12.313, 8.595, 12.298, 8.378, 12.272, 8.165, 12.237, 7.958, 12.192, 7.756, 12.136, 7.558, 12.071, 7.366, 11.995, 7.179, 11.910, 6.998, 11.816, 6.824, 11.713, 6.657, 11.601, 6.495, 11.479, 6.340, 11.349, 6.191, 11.210, 6.048, 11.063, 5.913, 10.906, 5.786, 10.742, 5.666, 10.569, 5.554, 10.389, 5.451, 10.201, 5.355, 10.005, 5.267, 9.801, 5.188, 9.589, 5.117, 9.369, 5.055, 9.143, 5.003, 8.909, 4.960, 8.668, 4.927, 8.421, 4.903, 8.166, 4.889, 7.904, 4.884, 7.636, 4.884, 7.251, 4.889, 6.982, 4.903, 6.720, 4.927, 6.465, 4.960, 6.217, 5.003, 5.976, 5.055, 5.742, 5.117, 5.515, 5.188, 5.294, 5.267, 5.082, 5.355, 4.877, 5.450, 4.680, 5.553, 4.491, 5.663, 4.311, 5.782, 4.138, 5.908, 3.974, 6.042, 3.817, 6.183, 3.669, 6.330, 3.530, 6.485, 3.400, 6.645, 3.279, 6.812, 3.167, 6.986, 3.064, 7.166, 2.970, 7.353, 2.885, 7.545, 2.809, 7.743, 2.744, 7.945, 2.688, 8.152, 2.643, 8.365, 2.607, 8.582, 2.582, 8.805, 2.567, 9.032, 2.562, 9.258, 2.567, 9.479, 2.582, 9.695, 2.607, 9.907, 2.643, 10.113, 2.688, 10.315, 2.744, 10.512, 2.809, 10.705, 2.885, 10.891, 2.970, 11.072, 3.064, 11.246, 3.167, 11.414, 3.279, 11.575, 3.400, 11.731, 3.530, 11.879, 3.669, 12.022, 3.817, 12.157, 3.974, 12.285, 4.138, 12.405, 4.311, 12.517, 4.491, 12.621, 4.680, 12.717, 4.877, 12.805, 5.082, 12.886, 5.294, 12.958, 5.515, 13.020, 5.742, 13.073, 5.976, 13.116, 6.217, 13.149, 6.465, 13.173, 6.720, 13.188, 6.982, 13.192, 7.251],
  [10.864, 7.636, 10.864, 7.238, 10.863, 7.064, 10.857, 6.896, 10.847, 6.733, 10.834, 6.575, 10.817, 6.422, 10.797, 6.275, 10.772, 6.133, 10.744, 5.995, 10.712, 5.864, 10.676, 5.737, 10.637, 5.616, 10.595, 5.501, 10.548, 5.390, 10.499, 5.286, 10.445, 5.186, 10.388, 5.092, 10.328, 5.004, 10.264, 4.921, 10.197, 4.844, 10.127, 4.772, 10.053, 4.706, 9.976, 4.645, 9.895, 4.590, 9.811, 4.541, 9.724, 4.498, 9.634, 4.460, 9.541, 4.428, 9.445, 4.402, 9.346, 4.381, 9.244, 4.367, 9.140, 4.358, 9.032, 4.355, 8.920, 4.358, 8.811, 4.367, 8.706, 4.381, 8.605, 4.402, 8.507, 4.428, 8.413, 4.460, 8.323, 4.498, 8.236, 4.541, 8.153, 4.590, 8.074, 4.645, 7.998, 4.706, 7.925, 4.772, 7.856, 4.844, 7.790, 4.921, 7.728, 5.004, 7.669, 5.092, 7.614, 5.186, 7.562, 5.286, 7.514, 5.390, 7.469, 5.501, 7.428, 5.616, 7.391, 5.737, 7.357, 5.864, 7.327, 5.995, 7.300, 6.133, 7.277, 6.275, 7.257, 6.422, 7.241, 6.575, 7.229, 6.733, 7.220, 6.896, 7.214, 7.064, 7.212, 7.238, 7.212, 7.636, 7.214, 7.808, 7.220, 7.974, 7.229, 8.136, 7.241, 8.293, 7.257, 8.445, 7.277, 8.592, 7.300, 8.734, 7.327, 8.871, 7.357, 9.003, 7.391, 9.130, 7.429, 9.251, 7.470, 9.368, 7.515, 9.479, 7.564, 9.585, 7.616, 9.686, 7.672, 9.781, 7.732, 9.871, 7.795, 9.956, 7.861, 10.034, 7.931, 10.107, 8.005, 10.174, 8.082, 10.236, 8.162, 10.292, 8.246, 10.342, 8.333, 10.386, 8.424, 10.425, 8.519, 10.457, 8.617, 10.484, 8.719, 10.504, 8.824, 10.519, 8.933, 10.528, 9.045, 10.531, 9.153, 10.528, 9.257, 10.519, 9.359, 10.504, 9.457, 10.484, 9.553, 10.457, 9.645, 10.425, 9.735, 10.386, 9.821, 10.342, 9.904, 10.292, 9.984, 10.236, 10.060, 10.174, 10.133, 10.107, 10.203, 10.034, 10.269, 9.956, 10.332, 9.871, 10.392, 9.781, 10.448, 9.686, 10.500, 9.585, 10.550, 9.479, 10.595, 9.368, 10.638, 9.251, 10.677, 9.130, 10.712, 9.003, 10.744, 8.871, 10.772, 8.734, 10.797, 8.592, 10.817, 8.445, 10.834, 8.293, 10.847, 8.136, 10.857, 7.974, 10.863, 7.808, 10.864, 7.636],
];

// v74: "Warteschlange wiederholen" = repeat + dasselbe Q (v75: 6,35 px hoch inkl. Schwanz, Unterkante 15,3, waagrecht mittig).
const List<List<double>> _symRepeatQ = [
  [12.780, 13.456, 14.260, 14.629, 13.465, 15.300, 12.011, 14.126],
  [14.322, 11.571, 14.322, 11.786, 14.319, 11.936, 14.311, 12.083, 14.298, 12.225, 14.280, 12.363, 14.256, 12.498, 14.227, 12.628, 14.192, 12.755, 14.153, 12.878, 14.108, 12.996, 14.059, 13.110, 14.005, 13.220, 13.947, 13.325, 13.885, 13.426, 13.818, 13.522, 13.747, 13.614, 13.671, 13.702, 13.592, 13.784, 13.509, 13.862, 13.422, 13.935, 13.332, 14.002, 13.238, 14.065, 13.141, 14.123, 13.041, 14.175, 12.937, 14.223, 12.830, 14.265, 12.720, 14.302, 12.607, 14.333, 12.492, 14.358, 12.374, 14.378, 12.253, 14.392, 12.130, 14.400, 12.004, 14.403, 11.877, 14.400, 11.752, 14.392, 11.631, 14.378, 11.512, 14.358, 11.396, 14.333, 11.283, 14.302, 11.173, 14.265, 11.065, 14.223, 10.961, 14.175, 10.860, 14.123, 10.762, 14.065, 10.669, 14.002, 10.578, 13.935, 10.492, 13.862, 10.408, 13.784, 10.329, 13.702, 10.253, 13.614, 10.182, 13.522, 10.115, 13.426, 10.053, 13.325, 9.995, 13.220, 9.941, 13.110, 9.892, 12.996, 9.847, 12.878, 9.808, 12.755, 9.773, 12.628, 9.744, 12.498, 9.720, 12.363, 9.702, 12.225, 9.689, 12.083, 9.681, 11.936, 9.678, 11.786, 9.678, 11.571, 9.681, 11.421, 9.689, 11.274, 9.702, 11.132, 9.720, 10.993, 9.744, 10.858, 9.773, 10.728, 9.808, 10.600, 9.847, 10.477, 9.892, 10.358, 9.941, 10.244, 9.994, 10.134, 10.052, 10.029, 10.113, 9.928, 10.180, 9.831, 10.250, 9.739, 10.325, 9.652, 10.404, 9.569, 10.486, 9.491, 10.572, 9.419, 10.662, 9.351, 10.756, 9.288, 10.853, 9.231, 10.953, 9.178, 11.058, 9.130, 11.165, 9.088, 11.276, 9.051, 11.389, 9.020, 11.505, 8.995, 11.623, 8.975, 11.745, 8.961, 11.869, 8.953, 11.996, 8.950, 12.123, 8.953, 12.246, 8.961, 12.367, 8.975, 12.485, 8.995, 12.601, 9.020, 12.714, 9.051, 12.824, 9.088, 12.931, 9.130, 13.036, 9.178, 13.137, 9.231, 13.234, 9.288, 13.328, 9.351, 13.418, 9.419, 13.505, 9.491, 13.588, 9.569, 13.668, 9.652, 13.743, 9.739, 13.815, 9.831, 13.882, 9.928, 13.944, 10.029, 14.002, 10.134, 14.056, 10.244, 14.106, 10.358, 14.151, 10.477, 14.191, 10.600, 14.226, 10.728, 14.255, 10.858, 14.279, 10.993, 14.298, 11.132, 14.311, 11.274, 14.319, 11.421, 14.322, 11.571],
  [13.021, 11.786, 13.021, 11.564, 13.020, 11.467, 13.016, 11.373, 13.011, 11.281, 13.004, 11.193, 12.994, 11.108, 12.983, 11.025, 12.969, 10.946, 12.953, 10.869, 12.935, 10.796, 12.916, 10.725, 12.894, 10.657, 12.870, 10.593, 12.844, 10.531, 12.816, 10.472, 12.786, 10.417, 12.755, 10.364, 12.721, 10.315, 12.685, 10.269, 12.648, 10.225, 12.608, 10.185, 12.567, 10.148, 12.524, 10.115, 12.479, 10.084, 12.432, 10.056, 12.383, 10.032, 12.333, 10.011, 12.281, 9.993, 12.227, 9.978, 12.172, 9.967, 12.115, 9.959, 12.057, 9.954, 11.996, 9.952, 11.934, 9.954, 11.873, 9.959, 11.814, 9.967, 11.758, 9.978, 11.703, 9.993, 11.651, 10.011, 11.600, 10.032, 11.552, 10.056, 11.505, 10.084, 11.461, 10.115, 11.418, 10.148, 11.378, 10.185, 11.339, 10.225, 11.302, 10.269, 11.267, 10.315, 11.235, 10.364, 11.204, 10.417, 11.175, 10.472, 11.148, 10.531, 11.123, 10.593, 11.100, 10.657, 11.079, 10.725, 11.060, 10.796, 11.043, 10.869, 11.028, 10.946, 11.015, 11.025, 11.004, 11.108, 10.995, 11.193, 10.988, 11.281, 10.983, 11.373, 10.980, 11.467, 10.979, 11.564, 10.979, 11.786, 10.980, 11.882, 10.983, 11.975, 10.988, 12.066, 10.995, 12.154, 11.004, 12.239, 11.015, 12.321, 11.028, 12.400, 11.043, 12.477, 11.060, 12.550, 11.079, 12.621, 11.100, 12.689, 11.123, 12.754, 11.148, 12.816, 11.176, 12.876, 11.205, 12.932, 11.236, 12.985, 11.270, 13.036, 11.305, 13.083, 11.342, 13.127, 11.381, 13.168, 11.422, 13.205, 11.465, 13.240, 11.510, 13.271, 11.557, 13.299, 11.606, 13.324, 11.657, 13.345, 11.710, 13.363, 11.764, 13.378, 11.821, 13.390, 11.880, 13.398, 11.941, 13.403, 12.004, 13.404, 12.064, 13.403, 12.122, 13.398, 12.179, 13.390, 12.234, 13.378, 12.288, 13.363, 12.339, 13.345, 12.389, 13.324, 12.437, 13.299, 12.484, 13.271, 12.528, 13.240, 12.571, 13.205, 12.612, 13.168, 12.651, 13.127, 12.688, 13.083, 12.723, 13.036, 12.756, 12.985, 12.788, 12.932, 12.817, 12.876, 12.845, 12.816, 12.870, 12.754, 12.894, 12.689, 12.916, 12.621, 12.935, 12.550, 12.953, 12.477, 12.969, 12.400, 12.983, 12.321, 12.994, 12.239, 13.004, 12.154, 13.011, 12.066, 13.016, 11.975, 13.020, 11.882, 13.021, 11.786],
  [7.0, 22.0, 3.0, 18.0, 7.0, 14.0, 8.4, 15.45, 6.85, 17.0, 17.0, 17.0, 17.0, 13.0, 19.0, 13.0, 19.0, 19.0, 6.85, 19.0, 8.4, 20.55, 7.0, 22.0],
  [5.0, 11.0, 5.0, 5.0, 17.15, 5.0, 15.6, 3.45, 17.0, 2.0, 21.0, 6.0, 17.0, 10.0, 15.6, 8.55, 17.15, 7.0, 7.0, 7.0, 7.0, 11.0, 5.0, 11.0],
];

// v76: "Laden Sie das nächste Lied und Pause": dieselbe 1 (MUI PlusOne ohne
// Plus), 0,5 daneben MUI "Minimize" senkrecht gedreht (so hoch und breit wie
// der Stamm der 1), beide 0,5 über dem Pfeil MUI "TrendingFlat"
// (m22 12-4-4v3H3v2h15v3z), Schaft auf derselben Höhe wie bei den anderen.
const List<List<double>> _symLoadPause = [
  // v81: 1 und Strich 3,63 dick (+20 %), Nase bis x=5, schräges Ende;
  // Schaft 2,5 dick, Abstand 1 zu Schaft; Pfeil 4,5–22.
  // v82: 53°-Spitze verworfen; Spitze 5 lang, 7 hoch (v80: 6).
  // v83: Abstände 1,1; Nase bis x=4,5.
  // v84: 1 um 0,2 und Strich um 0,1 nach links: Abstand 1↔Strich 1,2,
  // Strich↔Pfeilkopf 0,805 (je +0,1); Pfeil unverändert.
  // v85: nochmals 1 −0,2, Strich −0,1: Abstand 1↔Strich 1,3, Strich↔Pfeilkopf 0,905.
  [11.165, 3.435, 7.535, 3.435, 4.100, 5.496, 5.100, 9.129, 7.535, 7.668, 7.535, 14.935, 11.165, 14.935],
  [12.465, 3.435, 16.095, 3.435, 16.095, 14.935, 12.465, 14.935],
  [22.000, 17.285, 17.000, 13.785, 17.000, 16.035, 4.500, 16.035, 4.500, 18.535, 17.000, 18.535, 17.000, 20.785],
];

class _SymbolPainter extends CustomPainter {
  final List<List<double>> polys;
  final Color color;
  _SymbolPainter(this.polys, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final path = Path()..fillType = PathFillType.nonZero; // Q-Innenraum bleibt offen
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
    // v89: Einfache Ansicht aktiv → nur ein Symbol, kein Trennstrich.
    final simple = player.simpleChoice;
    if (simple != null) {
      return switch (simple) {
        0 => EndActionGlyph(
            char: '1', kind: EndGlyphKind.charArrow, size: size, color: color),
        1 => EndActionGlyph(
            char: 'Q', kind: EndGlyphKind.repeat, size: size, color: color),
        _ => EndActionGlyph(
            char: '1', kind: EndGlyphKind.repeat, size: size, color: color),
      };
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        EndActionGlyph.song(player.songEndAction, player.repeatMode,
            size: size, color: color),
        Padding(
          // v69: links 1 px weniger Abstand zum Titel-Symbol.
          padding: EdgeInsets.only(left: size * 0.2 - 1, right: size * 0.2),
          // v68/v69: Trennstrich 0,95 breit, dunkler (30 %),
          // oben und unten je 1,5 länger als ursprünglich.
          child: Container(
            width: 0.95,
            height: size * 0.7 + 3.3, // v70: je 0,15 länger
            color: color.withValues(alpha: 0.22), // v70: dunkler
          ),
        ),
        EndActionGlyph.queue(player.queueEndAction, player.repeatMode,
            size: size, color: color, queueRepeat: player.queueRepeat),
      ],
    );
  }
}
