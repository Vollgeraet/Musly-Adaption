import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../screens/media/tag_editor_screen.dart';
import '../../services/recommendation_service.dart';
import '../../services/subsonic_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/song_menu_actions.dart';
import '../modals/playlist_picker_dialog.dart';
import '../now_playing/now_playing_more_overlay.dart' show ServerFileActions;
import 'floating_panel.dart';
import 'floating_toast.dart';
import 'song_more_icon.dart';
import 'menu_icons.dart';
import '../modals/queue_picker_dialog.dart';
import 'package:musly/utils/context_extensions.dart';

/// v159: Mehrfachauswahl von Titeln (Musicolet-Vorbild): schwebende Leiste,
/// "Erweiterte Auswahl"-Menü und das Optionen-Menü für die Auswahl.

const _barColor = Color(0xFF353535);
const _barBorder = Color(0xFF5B5B5B);
const _menuColor = Color(0xFF323232);

/// Hintergrund einer ausgewählten Zeile.
Color selectedRowColor(BuildContext context) =>
    context.accentTint(0.26, AppTheme.darkBackground);

String _fmtTotal(int secs) {
  final h = secs ~/ 3600;
  final m = (secs % 3600) ~/ 60;
  final s = secs % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// v160: Liste, in der gerade ausgewählt wird (z. B. eine Wiedergabeliste).
/// Nur solange eine solche Liste offen ist, gibt es "Erweiterte Auswahl".
class SelectionHost {
  /// Titel in Anzeige-Reihenfolge.
  final List<Song> Function() songs;

  /// "Aus dieser Wiedergabeliste entfernen" (Titel-IDs).
  final Future<void> Function(Set<String> ids)? removeFromList;

  /// "Erweitertes Mischen".
  final void Function(List<Song> songs)? advancedShuffle;

  /// v182: Tab, in dem die Liste lebt (2 = Bibliothek, 0 = Warteschlange).
  final int tab;

  /// Beschriftung für das Entfernen aus der Liste.
  final String removeLabel;

  SelectionHost({
    required this.songs,
    this.removeFromList,
    this.advancedShuffle,
    this.tab = 2,
    this.removeLabel = 'Aus dieser Wiedergabeliste entfernen',
  });
}

/// v160: Globale Mehrfachauswahl. Bleibt beim Verlassen einer Liste
/// bestehen, bis "Abbrechen" gedrückt wird.
class SongSelectionController extends ChangeNotifier {
  SongSelectionController._();
  static final SongSelectionController instance = SongSelectionController._();

  bool _active = false;
  final List<Song> _selected = []; // in Auswahl-Reihenfolge
  final Set<String> _ids = {};
  final List<SelectionHost> _hosts = [];

  bool get active => _active;
  List<Song> get selected => List.unmodifiable(_selected);
  int get count => _selected.length;
  int get totalSeconds =>
      _selected.fold<int>(0, (sum, s) => sum + (s.duration ?? 0));
  /// v182: Liste des gerade sichtbaren Tabs (Bibliothek oder
  /// Warteschlange). -1 = keine Einschränkung (Desktop).
  SelectionHost? get host {
    for (var i = _hosts.length - 1; i >= 0; i--) {
      final h = _hosts[i];
      if (_visibleTab < 0 || h.tab == _visibleTab) return h;
    }
    return null;
  }

  int _visibleTab = -1;
  set visibleTab(int v) {
    if (_visibleTab == v) return;
    _visibleTab = v;
    Future.microtask(notifyListeners);
  }
  bool isSelected(String id) => _active && _ids.contains(id);

  void _add(Song s) {
    if (_ids.add(s.id)) _selected.add(s);
  }

  void _remove(String id) {
    if (_ids.remove(id)) _selected.removeWhere((s) => s.id == id);
  }

  /// Gedrückt halten: Auswahl beginnen (oder Titel umschalten).
  void startOrToggle(Song s) {
    if (_active) {
      toggle(s);
      return;
    }
    _active = true;
    _selected.clear();
    _ids.clear();
    _add(s);
    notifyListeners();
  }

  /// Auswahl ohne Titel beginnen ("Wählen Sie mehrere aus").
  void activate() {
    _active = true;
    notifyListeners();
  }

  void toggle(Song s) {
    _ids.contains(s.id) ? _remove(s.id) : _add(s);
    _removed();
  }

  void deselectId(String id) {
    _remove(id);
    _removed();
  }

  /// 1.37.0: Mit dem letzten abgewählten Titel endet die Auswahl.
  void _removed() {
    if (_selected.isEmpty) _active = false;
    notifyListeners();
  }

  void end() {
    _active = false;
    _selected.clear();
    _ids.clear();
    notifyListeners();
  }

  void selectAll(List<Song> list) {
    for (final s in list) {
      _add(s);
    }
    notifyListeners();
  }

  void deselectAll(List<Song> list) {
    for (final s in list) {
      _remove(s.id);
    }
    _removed();
  }

  /// Alles zwischen dem zuerst und dem zuletzt ausgewählten Titel.
  void selectRange(List<Song> list) {
    if (_selected.length < 2) return;
    final a = list.indexWhere((s) => s.id == _selected.first.id);
    final b = list.indexWhere((s) => s.id == _selected.last.id);
    if (a < 0 || b < 0) return;
    final lo = a < b ? a : b, hi = a < b ? b : a;
    for (var i = lo; i <= hi; i++) {
      _add(list[i]);
    }
    notifyListeners();
  }

  void invert(List<Song> list) {
    final toAdd = list.where((s) => !_ids.contains(s.id)).toList();
    for (final s in list) {
      _remove(s.id);
    }
    for (final s in toAdd) {
      _add(s);
    }
    _removed();
  }

  void registerHost(SelectionHost h) {
    _hosts.add(h);
    Future.microtask(notifyListeners);
  }

  void unregisterHost(SelectionHost h) {
    _hosts.remove(h);
    // Nicht während des Abbaus des Widget-Baums benachrichtigen.
    Future.microtask(notifyListeners);
  }
}

/// Schwebende Leiste: "N Titel ausgewählt ⏱ Dauer" (Antippen klappt die
/// Liste der ausgewählten Titel aus), darunter Optionen | Erweiterte
/// Auswahl (nur in einer Liste) | Abbrechen.
/// Hausschrift (MiSans) wie in den übrigen Menüs.
const TextStyle _selFont = TextStyle(
  fontFamily: 'MiSans',
  fontFamilyFallback: ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
  fontWeight: FontWeight.w400,
  letterSpacing: 0,
  color: Colors.white,
);

/// 1.37.0: Lässt die Leiste von unten hereinfahren und beim Ende der Auswahl
/// wieder hinaus.
class SongSelectionBarHost extends StatefulWidget {
  final bool visible;
  const SongSelectionBarHost({super.key, required this.visible});

  @override
  State<SongSelectionBarHost> createState() => _SongSelectionBarHostState();
}

class _SongSelectionBarHostState extends State<SongSelectionBarHost>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    reverseDuration: const Duration(milliseconds: 220),
    value: widget.visible ? 1 : 0,
  );

  /// Die Leiste kommt einen Moment nach den Kästchen.
  late final _shown = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
    reverseCurve: Curves.easeOut,
  );

  @override
  void didUpdateWidget(SongSelectionBarHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    widget.visible ? _controller.forward() : _controller.reverse();
  }

  @override
  void dispose() {
    _shown.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _shown,
        builder: (context, child) => _controller.isDismissed
            ? const SizedBox.shrink()
            : IgnorePointer(
                ignoring: !widget.visible,
                child: Transform.translate(
                  offset: Offset(0, 170 * (1 - _shown.value)),
                  child: Opacity(opacity: _shown.value, child: child),
                ),
              ),
        child: const SongSelectionBar(),
      );
}

class SongSelectionBar extends StatefulWidget {
  const SongSelectionBar({super.key});

  @override
  State<SongSelectionBar> createState() => _SongSelectionBarState();
}

class _SongSelectionBarState extends State<SongSelectionBar> {
  bool _expanded = false;
  final _key = GlobalKey();
  final _c = SongSelectionController.instance;

  Rect _barRect() {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return Rect.zero;
    final o = box.localToGlobal(Offset.zero);
    return o & box.size;
  }

  final _optionsIconKey = GlobalKey();

  /// v169: Mitte des Optionen-Symbols (global), linker Rand des Menüs.
  double? _optionsIconCenter() {
    final box =
        _optionsIconKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset(box.size.width / 2, 0)).dx;
  }

  Widget _action(Widget icon, String label, VoidCallback onTap,
      {Key? iconKey}) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                  height: 28,
                  child: Center(
                      child: KeyedSubtree(key: iconKey, child: icon))),
              const SizedBox(height: 2),
              Text(label,
                  maxLines: 1,
                  softWrap: false,
                  style: _selFont.copyWith(fontSize: 11.5)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // v166: Trennlinie in Randfarbe.
    final divider = Container(height: 1, color: _barBorder);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final host = _c.host;
        final selected = _c.selected;
        return Container(
          key: _key,
          decoration: BoxDecoration(
            color: _barColor,
            border: Border.all(color: _barBorder, width: 1.5),
            borderRadius: BorderRadius.circular(6),
            boxShadow: const [
              BoxShadow(
                  color: Colors.black45, blurRadius: 8, offset: Offset(0, 2)),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: SizedBox(
                    width: double.infinity,
                    height: kSelectionBarHeaderHeight,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 30),
                          child: Text(
                            '${_c.count} Titel ausgewählt  ⏱ ${_fmtTotal(_c.totalSeconds)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _selFont.copyWith(fontSize: 15),
                          ),
                        ),
                        Positioned(
                          right: 8,
                          top: 0,
                          bottom: 0,
                          child: Icon(
                            _expanded
                                ? Icons.keyboard_arrow_down_rounded
                                : Icons.keyboard_arrow_up_rounded,
                            size: 18,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_expanded) ...[
                  divider,
                  // Ausgewählte Titel; ⊖ nimmt einen Titel heraus.
                  SizedBox(
                    height: 250,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: selected.length,
                      itemBuilder: (_, i) {
                        final s = selected[i];
                        return InkWell(
                          onTap: () => _c.deselectId(s.id),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(18, 9, 16, 9),
                            child: Row(
                              children: [
                                const Icon(Icons.remove_circle_outline,
                                    size: 20, color: Colors.white70),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    s.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: _selFont.copyWith(
                                        fontSize: 19, color: Colors.white60),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
                divider,
                Row(
                  children: [
                    _action(const SongMoreIcon(size: 27), 'Optionen',
                        () => showSelectionOptions(context),
                        iconKey: _optionsIconKey),
                    if (host != null)
                      _action(
                        // v184: gleiches Mehrfachauswahl-Symbol wie in
                        // allen Menüs.
                        const Icon(Icons.select_all,
                            color: Colors.white, size: 26),
                        'Erweiterte Auswahl',
                        () => showAdvancedSelectionMenu(context,
                            anchor: _barRect(),
                            host: host,
                            optionsIconCenter: _optionsIconCenter()),
                      ),
                    _action(
                        const Icon(Icons.cancel,
                            size: 25, color: Colors.white),
                        'Abbrechen',
                        _c.end),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

const double kSelectionBarHeaderHeight = 27;

/// Optionen-Menü für die aktuelle Auswahl.
Future<void> showSelectionOptions(BuildContext context) {
  final c = SongSelectionController.instance;
  if (c.count == 0) return Future.value();
  final host = c.host;
  // Reihenfolge wie in der offenen Liste, sonst Auswahl-Reihenfolge.
  List<Song> songs = c.selected;
  if (host != null) {
    final ids = songs.map((s) => s.id).toSet();
    final inList = host.songs().where((s) => ids.contains(s.id)).toList();
    final seen = <String>{};
    final ordered = <Song>[];
    for (final s in inList) {
      if (seen.add(s.id)) ordered.add(s);
    }
    for (final s in songs) {
      if (seen.add(s.id)) ordered.add(s);
    }
    songs = ordered;
  }
  return SelectionOptionsModal.show(
    context,
    songs: songs,
    onDone: (clear) {
      if (clear) c.end();
    },
    onRemoveFromPlaylist: host?.removeFromList == null
        ? null
        : () => host!.removeFromList!(songs.map((s) => s.id).toSet()),
    removeLabel: host?.removeLabel ?? 'Aus dieser Wiedergabeliste entfernen',
    onAdvancedShuffle: host?.advancedShuffle,
  );
}

/// "Erweiterte Auswahl": Menü rechts über der Leiste.
Future<void> showAdvancedSelectionMenu(
  BuildContext context, {
  required Rect anchor,
  required SelectionHost host,
  double? optionsIconCenter,
}) {
  final c = SongSelectionController.instance;
  void onSelectAll() => c.selectAll(host.songs());
  void onClear() => c.deselectAll(host.songs());
  void onRange() => c.selectRange(host.songs());
  void onInvert() => c.invert(host.songs());
  final size = MediaQuery.sizeOf(context);
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: 'Schließen',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (ctx, _, __) {
      Widget item(SelectionIconKind kind, String text, VoidCallback action,
          {double padTop = 5.5, double padBottom = 5.5}) {
        return InkWell(
          onTap: () {
            Navigator.pop(ctx);
            action();
          },
          child: Padding(
            // v167: 15 px höher als v166 (nur Abstände, Schrift gleich).
            padding: EdgeInsets.fromLTRB(24, padTop, 16, padBottom), // v176: Inhalt bleibt stehen
            child: Row(
              children: [
                // v186: Grau wie bei Musicolet.
                SelectionIcon(
                    kind: kind, size: 24, color: const Color(0xFFC4C4C4)),
                const SizedBox(width: 28),
                Expanded(
                  child: Text(text, style: _selFont.copyWith(fontSize: 16)),
                ),
              ],
            ),
          ),
        );
      }

      return Stack(
        children: [
          Positioned(
            // v176: linker Rand 1 px links der Mitte des Optionen-Symbols.
            left: optionsIconCenter != null
                ? optionsIconCenter - 1
                : size.width * 0.19,
            right: 0,
            // v160: überlappt die Zeile "N Titel ausgewählt".
            // v165: 2 px tiefer.
            bottom: size.height - anchor.top - kSelectionBarHeaderHeight - 2.5,
            child: Material(
              color: _menuColor,
              elevation: 4,
              shadowColor: Colors.black87,
              borderRadius: BorderRadius.circular(4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1.23.8: Das Fenster hängt unten an der Leiste. Dieser
                  // Abstand bewegt nur die Oberkante des Fensters; die
                  // Position der Optionen bestimmt der Abstand unten.
                  // (Nutzerwert 25 aus 1.23.7, −2 wegen unten +2.)
                  const SizedBox(height: 17),
                  item(SelectionIconKind.all, 'Auswahl aller Titel dieser Liste',
                      onSelectAll),
                  item(SelectionIconKind.none,
                      'Titelauswahl dieser Liste aufheben', onClear,
                      padBottom: 1.75), // v171: Abstand 3.5 px
                  item(
                      SelectionIconKind.range,
                      'Titel zwischen zuerst und zuletzt ausgewähltem Titel',
                      onRange,
                      padTop: 1.75),
                  item(SelectionIconKind.invert, 'Auswahl invertieren',
                      onInvert),
                  // 1.23.8: Optionen 2 px höher (Oberkante bleibt).
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
  );
}

enum SelectionIconKind { advanced, all, none, range, invert }

/// Gezeichnete Auswahl-Symbole (gepunkteter Rahmen u. ä.).
class SelectionIcon extends StatelessWidget {
  final SelectionIconKind kind;
  final double size;
  final Color color;
  const SelectionIcon({
    super.key,
    required this.kind,
    this.size = 24,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size, size),
        painter: _SelectionIconPainter(kind, color),
      );
}

class _SelectionIconPainter extends CustomPainter {
  final SelectionIconKind kind;
  final Color color;
  _SelectionIconPainter(this.kind, this.color);

  // v186: Geometrie wie Material "select_all" (24er-Raster): gestrichelter
  // Rahmen 3..21 mit runden Eckstücken, Punkte 2×2 bei 7/11/15, inneres
  // Quadrat 7..17 (Loch 9..15) mit eckigen Ecken – wie bei Musicolet.
  static const _dots = [7.0, 11.0, 15.0];

  void _corner(Canvas c, double s, Paint p, double x, double y) {
    // x/y = linke obere Ecke des 2×2-Eckstücks; Rundung nach außen.
    final r = Radius.circular(2 * s);
    final rect = Rect.fromLTWH(x * s, y * s, 2 * s, 2 * s);
    c.drawRRect(
      RRect.fromRectAndCorners(
        rect,
        topLeft: x < 12 && y < 12 ? r : Radius.zero,
        topRight: x > 12 && y < 12 ? r : Radius.zero,
        bottomLeft: x < 12 && y > 12 ? r : Radius.zero,
        bottomRight: x > 12 && y > 12 ? r : Radius.zero,
      ),
      p,
    );
  }

  void _dot(Canvas c, double s, Paint p, double x, double y) =>
      c.drawRect(Rect.fromLTWH(x * s, y * s, 2 * s, 2 * s), p);

  void _innerFrame(Canvas c, double s, Paint p) {
    c.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Rect.fromLTRB(7 * s, 7 * s, 17 * s, 17 * s))
        ..addRect(Rect.fromLTRB(9 * s, 9 * s, 15 * s, 15 * s)),
      p,
    );
  }

  /// Gestrichelter Rahmen; [skip] lässt einzelne Stücke weg.
  void _dashedFrame(Canvas c, double s, Paint p,
      {bool Function(double x, double y)? skip}) {
    bool keep(double x, double y) => skip == null || !skip(x, y);
    for (final pt in const [
      [3.0, 3.0],
      [19.0, 3.0],
      [3.0, 19.0],
      [19.0, 19.0],
    ]) {
      if (keep(pt[0], pt[1])) _corner(c, s, p, pt[0], pt[1]);
    }
    for (final v in _dots) {
      for (final pt in [
        [v, 3.0],
        [v, 19.0],
        [3.0, v],
        [19.0, v],
      ]) {
        if (keep(pt[0], pt[1])) _dot(c, s, p, pt[0], pt[1]);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true;
    switch (kind) {
      case SelectionIconKind.advanced:
      case SelectionIconKind.all:
        _dashedFrame(canvas, s, fill);
        _innerFrame(canvas, s, fill);
        break;
      case SelectionIconKind.none:
        // v187: wie Musicolet – alle Punkte bleiben, nur die Ecken oben
        // links und unten rechts fehlen; Schrägstrich leicht unter der
        // Diagonalen, gerade abgeschnitten.
        _dashedFrame(canvas, s, fill,
            skip: (x, y) => (x == 3 && y == 3) || (x == 19 && y == 19));
        canvas.drawLine(
          Offset(2.1 * s, 3.5 * s),
          Offset(20.5 * s, 21.9 * s),
          Paint()
            ..color = color
            ..strokeWidth = 2 * s
            ..strokeCap = StrokeCap.butt,
        );
        break;
      case SelectionIconKind.range:
        // Oben und unten durchgehend, seitlich je ein Punkt in der Mitte.
        final r = Radius.circular(2 * s);
        canvas.drawRRect(
            RRect.fromRectAndCorners(
                Rect.fromLTRB(3 * s, 3 * s, 21 * s, 5 * s),
                topLeft: r,
                topRight: r),
            fill);
        canvas.drawRRect(
            RRect.fromRectAndCorners(
                Rect.fromLTRB(3 * s, 19 * s, 21 * s, 21 * s),
                bottomLeft: r,
                bottomRight: r),
            fill);
        for (final x in const [3.0, 19.0]) {
          canvas.drawRect(Rect.fromLTRB(x * s, 5 * s, (x + 2) * s, 9 * s), fill);
          canvas.drawRect(
              Rect.fromLTRB(x * s, 15 * s, (x + 2) * s, 19 * s), fill);
          _dot(canvas, s, fill, x, 11);
        }
        _innerFrame(canvas, s, fill);
        break;
      case SelectionIconKind.invert:
        // v187: wie Musicolet – außen oben/links gestrichelt, rechts/unten
        // durchgehend; innen oben links gefüllt (Dreieck mit vollen
        // Kanten), unten rechts gestrichelt.
        _dashedFrame(canvas, s, fill,
            skip: (x, y) => x == 19 || y == 19);
        final r = Radius.circular(2 * s);
        canvas.drawRRect(
            RRect.fromRectAndCorners(
                Rect.fromLTRB(19 * s, 3 * s, 21 * s, 21 * s),
                topRight: r,
                bottomRight: r),
            fill);
        canvas.drawRRect(
            RRect.fromRectAndCorners(
                Rect.fromLTRB(3 * s, 19 * s, 21 * s, 21 * s),
                bottomLeft: r,
                bottomRight: r),
            fill);
        canvas.drawPath(
            Path()
              ..moveTo(7 * s, 7 * s)
              ..lineTo(17 * s, 7 * s)
              ..lineTo(17 * s, 9 * s)
              ..lineTo(14.5 * s, 9 * s)
              ..lineTo(9 * s, 14.5 * s)
              ..lineTo(9 * s, 17 * s)
              ..lineTo(7 * s, 17 * s)
              ..close(),
            fill);
        _dot(canvas, s, fill, 15, 11);
        _dot(canvas, s, fill, 11, 15);
        // 1.23.5: Ecke unten rechts = Quadrat mit runder Außenecke (wie
        // Musicolet), kein Dreieck.
        _corner(canvas, s, fill, 15, 15);
        break;
    }
  }

  @override
  bool shouldRepaint(_SelectionIconPainter old) =>
      old.kind != kind || old.color != color;
}

// --------------------------------------------------------------------------
// Optionen für die ausgewählten Titel
// --------------------------------------------------------------------------

const _prefClearAfter = 'selection_clear_after_option';

class SelectionOptionsModal extends StatefulWidget {
  final List<Song> songs;

  /// Nur in Wiedergabelisten: "Aus dieser Wiedergabeliste entfernen".
  final VoidCallback? onRemoveFromPlaylist;

  /// "Erweitertes Mischen" (Fenster der Wiedergabeliste).
  final void Function(List<Song> songs)? onAdvancedShuffle;

  /// Nach einer ausgeführten Option; [clearSelection] laut Häkchen unten.
  final void Function(bool clearSelection) onDone;

  final String removeLabel;

  const SelectionOptionsModal({
    super.key,
    required this.songs,
    required this.onDone,
    this.onRemoveFromPlaylist,
    this.onAdvancedShuffle,
    this.removeLabel = 'Aus dieser Wiedergabeliste entfernen',
  });

  static Future<void> show(
    BuildContext context, {
    required List<Song> songs,
    required void Function(bool clearSelection) onDone,
    VoidCallback? onRemoveFromPlaylist,
    void Function(List<Song> songs)? onAdvancedShuffle,
    String removeLabel = 'Aus dieser Wiedergabeliste entfernen',
  }) {
    // Gleiche Maße wie das Song-Menü (SongOptionsModal).
    return showFloatingPanel(
      context,
      builder: (_) => SelectionOptionsModal(
        songs: songs,
        onDone: onDone,
        onRemoveFromPlaylist: onRemoveFromPlaylist,
        onAdvancedShuffle: onAdvancedShuffle,
        removeLabel: removeLabel,
      ),
    );
  }

  @override
  State<SelectionOptionsModal> createState() => _SelectionOptionsModalState();
}

class _SelectionOptionsModalState extends State<SelectionOptionsModal> {
  bool _clearAfter = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _clearAfter = p.getBool(_prefClearAfter) ?? true;
      });
    });
  }

  void _setPref(String key, bool v) =>
      SharedPreferences.getInstance().then((p) => p.setBool(key, v));

  List<Song> get _songs => widget.songs;

  /// v162: ab zwei Titeln gilt "Mischen und dann:" immer (nur Hinweis).
  List<Song> get _queueSongs {
    final list = List<Song>.from(_songs);
    if (list.length > 1) list.shuffle();
    return list;
  }

  /// Menü schließen, Aktion ausführen, danach ggf. Auswahl aufheben.
  void _run(VoidCallback action) {
    final clear = _clearAfter;
    Navigator.pop(context);
    action();
    widget.onDone(clear);
  }

  Future<void> _star(BuildContext ctx, bool star) async {
    final subsonic = Provider.of<SubsonicService>(ctx, listen: false);
    final library = Provider.of<LibraryProvider>(ctx, listen: false);
    final overlay = FloatingToast.overlayOf(ctx);
    var ok = 0;
    for (final s in _songs) {
      try {
        star ? await subsonic.star(id: s.id) : await subsonic.unstar(id: s.id);
        ok++;
      } catch (_) {}
    }
    try {
      await library.loadStarred();
    } catch (_) {}
    if (overlay != null) {
      FloatingToast.showOn(
          overlay,
          star
              ? '$ok Titel zu den Favoriten hinzugefügt'
              : '$ok Titel von den Favoriten entfernt');
    }
  }

  Future<void> _editTags(BuildContext ctx) async {
    final rootNav = Navigator.of(ctx, rootNavigator: true);
    if (_songs.length == 1) {
      rootNav.push(MaterialPageRoute(
          builder: (_) => TagEditorScreen(song: _songs.first)));
      return;
    }
    final ok = await showDialog<bool>(
      context: rootNav.context,
      builder: (dctx) => AlertDialog(
        title: const Text('Tags mehrerer Titel bearbeiten'),
        content: Text(
            'Die folgenden Änderungen wirken sich auf alle ${_songs.length} '
            'ausgewählten Titel aus. Felder, die du nicht änderst, bleiben '
            'bei jedem Titel unverändert.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('ABBRECHEN')),
          TextButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('FORTFAHREN')),
        ],
      ),
    );
    if (ok != true) return;
    rootNav.push(MaterialPageRoute(
      builder: (_) => TagEditorScreen(
          song: _songs.first, batchSongs: List.of(_songs)),
    ));
  }

  Future<void> _clearHistory(BuildContext ctx) async {
    final rec = Provider.of<RecommendationService>(ctx, listen: false);
    final rootNav = Navigator.of(ctx, rootNavigator: true);
    final overlay = FloatingToast.overlayOf(ctx);
    final ok = await showDialog<bool>(
      context: rootNav.context,
      builder: (dctx) => AlertDialog(
        title: const Text('Wiedergabeverlauf löschen'),
        content: Text(
            'Wiedergabezahl und „zuletzt gespielt“ für ${_songs.length} '
            'Titel in Musly zurücksetzen?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('ABBRECHEN')),
          TextButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('LÖSCHEN')),
        ],
      ),
    );
    if (ok != true) return;
    rec.clearHistoryFor(_songs.map((s) => s.id));
    if (overlay != null) {
      FloatingToast.showOn(overlay, 'Wiedergabeverlauf gelöscht');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final player = Provider.of<PlayerProvider>(context, listen: false);
    final n = _songs.length;
    final allServer = _songs.every((s) => !s.isLocal);
    final anyServer = _songs.any((s) => !s.isLocal);
    final titleWhite = theme.textTheme.titleMedium?.color ?? Colors.white;
    final divider = Container(height: 1, color: Colors.white24);
    final insetDivider = Container(
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: 20),
        color: Colors.white24);
    final ctx = context;

    return Material(
      color: _menuColor,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
              child: Text(
                'Optionen für $n ausgewählte Titel',
                style: TextStyle(
                  fontFamily: 'MiSans',
                  fontFamilyFallback: const [
                    'MiSans VF',
                    'mipro',
                    'miui',
                    'sans-serif'
                  ],
                  fontSize: 19,
                  fontWeight: FontWeight.w500,
                  color: titleWhite,
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.onRemoveFromPlaylist != null)
                      _Row(
                        icon: Icons.remove_circle_outline,
                        title: widget.removeLabel,
                        onTap: () {
                          // Eigene Rückfrage; Auswahl entfernt der Screen.
                          Navigator.pop(context);
                          widget.onRemoveFromPlaylist!();
                        },
                      ),
                    _Row(
                      icon: Icons.play_arrow_rounded,
                      title: 'Abspielen',
                      onTap: () => _run(() => player.playSong(_songs.first,
                          playlist: _songs, startIndex: 0)),
                    ),
                    _Row(
                      icon: Icons.shuffle_rounded,
                      title: 'Mischen und abspielen',
                      onTap: () => _run(() {
                        final list = List<Song>.from(_songs)..shuffle();
                        player.playSong(list.first,
                            playlist: list, startIndex: 0);
                      }),
                    ),
                    _Row(
                      icon: Icons.shuffle_on_outlined,
                      title: 'Erweitertes Mischen',
                      enabled: widget.onAdvancedShuffle != null,
                      onTap: () => _run(
                          () => widget.onAdvancedShuffle?.call(_songs)),
                    ),
                    divider,
                    if (n >= 2)
                      // Nur Hinweis: gilt für die folgenden Warteschlangen-
                      // Optionen, sobald mehrere Titel ausgewählt sind.
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                        child: Text('Mischen und dann:',
                            style: _selFont.copyWith(
                                fontSize: 14, color: Colors.white54)),
                      ),
                    _Row(
                      icon: Icons.skip_next, // 1.25.0
                      title: 'Nach dem aktuellen Titel spielen',
                      onTap: () => _run(() async {
                        for (final s in _queueSongs.reversed) {
                          await player.addToQueueNext(s);
                        }
                      }),
                    ),
                    _Row(
                      icon: Icons.queue_music,
                      leading: const QueueAppendIcon(),
                      title: 'Zur aktuellen Warteschlange hinzufügen',
                      onTap: () =>
                          _run(() => player.addAllToQueue(_queueSongs)),
                    ),
                    _Row(
                      icon: Icons.queue_music,
                      title: 'Zu Warteschlange hinzufügen',
                      onTap: () => _run(() =>
                          QueuePickerDialog.show(ctx, List.of(_queueSongs))),
                    ),
                    _Row(
                      icon: Icons.playlist_add,
                      title: 'Zu Wiedergabelisten hinzufügen',
                      onTap: () => _run(() => PlaylistPickerDialog.showMany(
                          ctx, List.of(_songs))),
                    ),
                    divider,
                    _Row(
                      icon: Icons.favorite_rounded,
                      title: 'Zu den Favoriten hinzufügen',
                      onTap: () => _run(() => _star(ctx, true)),
                    ),
                    _Row(
                      icon: Icons.favorite_border_rounded,
                      title: 'Von den Favoriten entfernen',
                      onTap: () => _run(() => _star(ctx, false)),
                    ),
                    insetDivider,
                    _Row(
                      icon: Icons.edit,
                      title: 'Tags bearbeiten',
                      onTap: () => _run(() => _editTags(ctx)),
                    ),
                    _Row(
                      icon: Icons.drive_file_move_rounded,
                      title: 'In Ordner verschieben',
                      enabled: anyServer,
                      onTap: () => _run(() => ServerFileActions
                          .transferToFolder(ctx, List.of(_songs))),
                    ),
                    _Row(
                      icon: Icons.drive_file_move_rounded,
                      leading: const CopyToFolderIcon(),
                      title: 'In Ordner kopieren',
                      enabled: anyServer,
                      onTap: () => _run(() => ServerFileActions
                          .transferToFolder(ctx, List.of(_songs),
                              copy: true)),
                    ),
                    _Row(
                      icon: Icons.speed_rounded,
                      title: 'Wiedergabegeschwindigkeit und Tonhöhe',
                      onTap: () => _run(() =>
                          SongMenuActions.showSpeedPitchDialog(ctx, player)),
                    ),
                    const _Row(
                      icon: Icons.share_rounded,
                      title: 'Teilen',
                      enabled: false,
                    ),
                    _Row(
                      icon: Icons.history_rounded,
                      title: 'Wiedergabeverlauf löschen',
                      onTap: () => _run(() => _clearHistory(ctx)),
                    ),
                    _Row(
                      icon: Icons.delete_rounded,
                      title: 'Dauerhaft löschen',
                      enabled: allServer || anyServer,
                      onTap: () => _run(() => ServerFileActions
                          .deleteManyPermanently(ctx, List.of(_songs))),
                    ),
                    const SizedBox(height: 4),
                  ],
                ),
              ),
            ),
            Container(height: 1, color: Colors.white12),
            // Immer sichtbar, unter dem scrollbaren Teil.
            InkWell(
              onTap: () {
                setState(() => _clearAfter = !_clearAfter);
                _setPref(_prefClearAfter, _clearAfter);
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 16, 2),
                child: Row(
                  children: [
                    Checkbox(
                      value: _clearAfter,
                      activeColor: context.accentColor,
                      onChanged: (v) {
                        setState(() => _clearAfter = v ?? true);
                        _setPref(_prefClearAfter, _clearAfter);
                      },
                    ),
                    const Expanded(
                      child: Text(
                          'Auswahl nach Ausführen einer Option aufheben',
                          style:
                              TextStyle(fontSize: 14, color: Colors.white70)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Zeile wie im Song-Menü (gleiche Höhe, Schrift, Farben).
class _Row extends StatelessWidget {
  final IconData icon;
  final Widget? leading;
  final String title;
  final VoidCallback? onTap;
  final bool enabled;
  const _Row({
    required this.icon,
    this.leading,
    required this.title,
    this.onTap,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textWhite =
        theme.textTheme.titleMedium?.color ?? theme.colorScheme.onSurface;
    final disabled = theme.disabledColor;
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: ListTile(
        minTileHeight: 49,
        leading: IconTheme.merge(
          data: IconThemeData(
              color: enabled ? theme.colorScheme.onSurface : disabled),
          child: leading ?? Icon(icon),
        ),
        title: Text(title,
            style: TextStyle(
                fontWeight: FontWeight.w400,
                fontFamily: 'MiSans',
                fontFamilyFallback: const [
                  'MiSans VF',
                  'mipro',
                  'miui',
                  'sans-serif'
                ],
                fontSize: 16,
                letterSpacing: 0,
                color: enabled ? textWhite : disabled)),
        onTap: enabled ? onTap : null,
      ),
    );
  }
}

/// "In Ordner kopieren": gleicher Ordner wie bei "In Ordner verschieben",
/// statt des Pfeils ein ausgestanztes Kopieren-Zeichen.
class CopyToFolderIcon extends StatelessWidget {
  final double size;
  final Color cutout;
  const CopyToFolderIcon({super.key, this.size = 24, this.cutout = _menuColor});

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? Colors.white;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.folder_rounded, size: size, color: color),
          Padding(
            padding: EdgeInsets.only(top: size * 0.09),
            child: Icon(Icons.content_copy_rounded,
                size: size * 0.5, color: cutout),
          ),
        ],
      ),
    );
  }
}
