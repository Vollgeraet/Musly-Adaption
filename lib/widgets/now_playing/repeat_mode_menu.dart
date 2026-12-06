import 'package:flutter/material.dart' hide RepeatMode;
import '../../providers/player_provider.dart';
import '../../theme/app_theme.dart';
import '../common/floating_panel.dart';
import 'end_action_glyph.dart';

/// Das Wiederholungs-Menü aus der Now-Playing-Ansicht (links vom
/// Zufallswiedergabe-Umschalter). "Einfach" bildet 1:1 unseren
/// bestehenden RepeatMode ab (off/all/one) und ist voll funktional.
/// "Erweitert" zeigt Musicolets granularere Aufteilung; die Punkte,
/// die über unser einfaches RepeatMode-Modell hinausgehen, sind
/// ausgegraut (siehe Kommentare unten).
class RepeatModeMenu extends StatefulWidget {
  final PlayerProvider player;

  const RepeatModeMenu({super.key, required this.player});

  static Future<void> show(BuildContext context, PlayerProvider player) {
    return showFloatingPanel(
      context,
      alignment: Alignment.center,
      fadeIn: const Duration(milliseconds: 320), // v96: ausgeprägteres Einblenden
      builder: (ctx) => RepeatModeMenu(player: player),
    );
  }

  @override
  State<RepeatModeMenu> createState() => _RepeatModeMenuState();
}

enum _Tab { einfach, erweitert }

class _RepeatModeMenuState extends State<RepeatModeMenu> {
  // v90: Der Reiter bestimmt, welche Ansicht gilt: "Einfach" = ein Symbol,
  // "Erweitert" = zwei Symbole. Beim Öffnen den aktuell gültigen Reiter zeigen.
  late _Tab _tab =
      widget.player.simpleChoice != null ? _Tab.einfach : _Tab.erweitert;

  Color _red(BuildContext context) => Theme.of(context).colorScheme.primary;

  /// Textfarbe wie bei den ListTile-Titeln (z. B. "Die Warteschlange neu
  /// mischen ..."), also nicht reinweiß.
  Color _fg(BuildContext context) => Theme.of(context).colorScheme.onSurface;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final dividerColor = isDark ? AppTheme.darkDivider : AppTheme.lightDivider;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkElevated : Colors.white,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
                // v92: Fenstergröße ändert sich fließend.
                child: AnimatedSize(
                  duration: _revealDuration,
                  reverseDuration: _revealDuration,
                  curve: _revealCurve,
                  alignment: Alignment.topCenter,
                  child: _tab == _Tab.einfach
                      ? _buildEinfach(context)
                      : _buildErweitert(context, dividerColor),
                ),
              ),
            ),
          ),
          Divider(height: 1, color: dividerColor),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 8),
            child: Row(
              children: [
                _TabSwitch(
                  einfachActive: _tab == _Tab.einfach,
                  onEinfach: () => setState(() {
                    if (_tab != _Tab.einfach) {
                      widget.player.enterSimpleFromAdvanced();
                    }
                    _tab = _Tab.einfach;
                  }),
                  onErweitert: () => setState(() {
                    widget.player.leaveSimpleMode();
                    _tab = _Tab.erweitert;
                  }),
                ),
                const Spacer(),
                // v92: nur in "Erweitert" und nur solange "Die nächste
                // Warteschlange abspielen" nicht gewählt ist; Tippen wählt
                // diese Option und zeigt damit ihre Zusatzoptionen.
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: (_tab == _Tab.erweitert &&
                          !(widget.player.advancedRepeatMode != RepeatMode.all &&
                              widget.player.queueEndAction ==
                                  QueueEndAction.nextQueue &&
                              !(widget.player.advancedRepeatMode ==
                                      RepeatMode.one &&
                                  widget.player.queueRepeat)))
                      ? IconButton(
                          key: const ValueKey('more'),
                          tooltip: 'Weitere Einstellungen',
                          icon: CustomPaint(
                            size: const Size(24, 24),
                            painter: _RestoreDotPainter(_fg(context)),
                          ),
                          onPressed: () => setState(() => widget.player
                              .setQueueEndAction(QueueEndAction.nextQueue)),
                        )
                      : const SizedBox.shrink(key: ValueKey('none')),
                ),
                IconButton(
                  tooltip: 'Fertig',
                  icon: Icon(Icons.check_rounded, color: _red(context)),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _g(String char, EndGlyphKind kind) => SizedBox(
        width: 44,
        child: Align(
          alignment: Alignment.center,
          child: EndActionGlyph(
              char: char, kind: kind, size: 24, color: _fg(context)),
        ),
      );

  Widget _row(BuildContext context,
      {required bool selected,
      required Widget glyph,
      required String title,
      required VoidCallback onTap,
      bool checkbox = false}) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Row(
          children: [
            Icon(
              checkbox
                  ? (selected
                      ? Icons.check_box
                      : Icons.check_box_outline_blank)
                  : (selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked),
              size: 22,
              color: selected ? _red(context) : _fg(context),
            ),
            const SizedBox(width: 10),
            glyph,
            const SizedBox(width: 6),
            Expanded(
                child: Text(title,
                    style: TextStyle(fontSize: 15, color: _fg(context)))),
          ],
        ),
      ),
    );
  }

  /// v89: "Einfach" = Entweder-oder. Genau eine Option ist gültig; sie
  /// überdeckt die Erweitert-Einstellungen, ohne sie zu löschen.
  Widget _buildEinfach(BuildContext context) {
    final p = widget.player;
    final choice = p.simpleChoice;
    Widget opt(int i, Widget glyph, String title) => _row(context,
        selected: choice == i,
        glyph: glyph,
        title: title,
        onTap: () => setState(() => p.setSimpleChoice(i)));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        opt(0, _g('1', EndGlyphKind.charArrow), 'Nächsten Titel spielen'),
        opt(1, _g('Q', EndGlyphKind.repeat), 'Warteschlange wiederholen'),
        opt(2, _g('1', EndGlyphKind.repeat), 'Titel wiederholen'),
      ],
    );
  }

  /// v96: Zusatzoptionen gleiten mit derselben "Gummiband"-Bewegung wie
  /// das Fenster: schnell los, lange sanft auslaufend; dazu leicht von oben
  /// hereingleitend und eingeblendet.
  Widget _reveal(bool show, Widget child) => _Reveal(show: show, child: child);

  /// Kästchen-Zeile im Stil von "Die Warteschlange neu mischen".
  Widget _check(BuildContext context,
      {required bool value,
      required String title,
      required ValueChanged<bool> onChanged,
      double indent = 0}) {
    return CheckboxListTile(
      value: value,
      activeColor: _red(context),
      dense: true,
      visualDensity: VisualDensity.compact,
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.only(left: 6 + indent, right: 12),
      title: Text(title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 12.5, height: 1.25, color: _fg(context))),
      onChanged: (v) => setState(() => onChanged(v ?? false)),
    );
  }

  Widget _buildErweitert(BuildContext context, Color dividerColor) {
    // v89: zeigt die gespeicherten Erweitert-Werte, auch wenn gerade die
    // einfache Wahl gilt.
    final mode = widget.player.advancedRepeatMode;
    final sea = widget.player.songEndAction;
    final songEndValue = mode == RepeatMode.one
        ? 'repeatSong'
        : (sea == SongEndAction.stop
            ? 'stop'
            : (sea == SongEndAction.loadPause ? 'loadPause' : 'next'));
    final queueEndValue = (mode == RepeatMode.all ||
            (mode == RepeatMode.one && widget.player.queueRepeat))
        ? 'repeatQueue'
        : (widget.player.queueEndAction == QueueEndAction.nextQueue
            ? 'nextQueue'
            : 'stopQueue');

    void songEnd(SongEndAction a) =>
        setState(() => widget.player.setSongEndAction(a));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Text('Wenn ein Titel endet...',
              style: TextStyle(
                  color: _red(context),
                  fontSize: 17,
                  fontWeight: FontWeight.w500)),
        ),
        _row(context,
            selected: songEndValue == 'stop',
            glyph: _g('1', EndGlyphKind.char),
            title: 'Wiedergabe beenden',
            onTap: () => songEnd(SongEndAction.stop)),
        _row(context,
            selected: songEndValue == 'loadPause',
            glyph: _g('1', EndGlyphKind.charBarArrow),
            title: 'Laden Sie das nächste Lied und Pause',
            onTap: () => songEnd(SongEndAction.loadPause)),
        _row(context,
            selected: songEndValue == 'next',
            glyph: _g('1', EndGlyphKind.charArrow),
            title: 'Nächsten Titel spielen',
            onTap: () => songEnd(SongEndAction.next)),
        _row(context,
            selected: songEndValue == 'repeatSong',
            glyph: _g('1', EndGlyphKind.repeat),
            title: 'Titel wiederholen',
            onTap: () =>
                setState(() => widget.player.setRepeatMode(RepeatMode.one))),
        Divider(height: 14, color: dividerColor),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Text('Wenn die aktuelle Warteschlange endet...',
              style: TextStyle(
                  color: _red(context),
                  fontSize: 17,
                  fontWeight: FontWeight.w500)),
        ),
        CheckboxListTile(
          value: widget.player.reshuffleOnLoop,
          activeColor: _red(context),
          dense: true,
          visualDensity: VisualDensity.compact,
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: const EdgeInsets.only(left: 6, right: 12),
          title: const Text(
              'Die Warteschlange neu mischen (wenn Zufallswiedergabe aktiviert ist)',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, height: 1.25)),
          onChanged: (v) =>
              setState(() => widget.player.setReshuffleOnLoop(v ?? true)),
        ),
        // v91: nur bei "Wiedergabe beenden" und "Nächste Warteschlange".
        _reveal(
          queueEndValue != 'repeatQueue',
          _check(context,
              value: widget.player.endSetFirstSong,
              title: 'Aktuellen Song einstellen = Erster Song',
              onChanged: (v) => widget.player.setEndSetFirstSong(v)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Text('Und dann...',
              style: TextStyle(fontSize: 14, color: _fg(context))),
        ),
        _row(context,
            selected: queueEndValue == 'stopQueue',
            glyph: _g('Q', EndGlyphKind.char),
            title: 'Wiedergabe beenden',
            onTap: () => setState(
                () => widget.player.setQueueEndAction(QueueEndAction.stop))),
        _row(context,
            selected: queueEndValue == 'nextQueue',
            glyph: _g('Q', EndGlyphKind.charArrow),
            title: 'Die nächste Warteschlange abspielen',
            onTap: () => setState(() =>
                widget.player.setQueueEndAction(QueueEndAction.nextQueue))),
        _reveal(
          queueEndValue == 'nextQueue',
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _check(context,
                  indent: 28,
                  value: widget.player.nextQueueResume,
                  title:
                      'Setzen Sie die nächste Warteschlange von ihrer letzten Position fort',
                  onChanged: (v) => widget.player.setNextQueueResume(v)),
              _check(context,
                  indent: 28,
                  value: widget.player.nextQueueWrap,
                  title:
                      'Wenn die letzte Warteschlange endet, die erste Warteschlange abspielen und umgekehrt',
                  onChanged: (v) => widget.player.setNextQueueWrap(v)),
            ],
          ),
        ),
        _row(context,
            selected: queueEndValue == 'repeatQueue',
            glyph: _g('Q', EndGlyphKind.repeat),
            title: 'Warteschlange wiederholen',
            onTap: () => setState(() => widget.player.setQueueRepeat())),
      ],
    );
  }
}

/// Zwei Reiter in einem gemeinsamen Rahmen: eine gerade Trennwand in der
/// Mitte, nur die vier äußeren Ecken sind abgerundet. Der aktive Reiter
/// bekommt einen roten Rand (keine Füllung).
class _TabSwitch extends StatelessWidget {
  final bool einfachActive;
  final VoidCallback onEinfach;
  final VoidCallback onErweitert;

  const _TabSwitch({
    required this.einfachActive,
    required this.onEinfach,
    required this.onErweitert,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.primary;
    final border = scheme.onSurface.withValues(alpha: 0.25);

    Widget half(String label, bool active, VoidCallback onTap) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14, // wie die Albumzeile im Player
                color: active ? accent : scheme.onSurface,
              ),
            ),
          ),
        ),
      );
    }

    return CustomPaint(
      foregroundPainter: _TabSwitchPainter(
        leftActive: einfachActive,
        border: border,
        accent: accent,
      ),
      child: IntrinsicWidth(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            half('Einfach', einfachActive, onEinfach),
            half('Erweitert', !einfachActive, onErweitert),
          ],
        ),
      ),
    );
  }
}

class _TabSwitchPainter extends CustomPainter {
  final bool leftActive;
  final Color border;
  final Color accent;

  _TabSwitchPainter({
    required this.leftActive,
    required this.border,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const r = Radius.circular(6);
    const w = 1.0;
    final grey = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = border;
    final red = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = accent;
    final l = w / 2, t = w / 2, rt = size.width - w / 2, b = size.height - w / 2;
    final mid = size.width / 2;

    // Grauer Gesamtrahmen + Trennwand.
    canvas.drawRRect(RRect.fromLTRBR(l, t, rt, b, r), grey);
    canvas.drawLine(Offset(mid, t), Offset(mid, b), grey);

    // Roter Rand um den aktiven Reiter (Trennwand gerade).
    final active = leftActive
        ? RRect.fromLTRBAndCorners(l, t, mid, b, topLeft: r, bottomLeft: r)
        : RRect.fromLTRBAndCorners(mid, t, rt, b, topRight: r, bottomRight: r);
    canvas.drawRRect(active, red);
  }

  @override
  bool shouldRepaint(covariant _TabSwitchPainter old) =>
      old.leftActive != leftActive ||
      old.border != border ||
      old.accent != accent;
}

/// v92: Punkt mit Kreispfeil (wie Material "settings_backup_restore"),
/// Pfeilkopf links, zeigt senkrecht nach unten.
class _RestoreDotPainter extends CustomPainter {
  final Color color;
  _RestoreDotPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 24;
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * u
      ..isAntiAlias = true;
    final c = Offset(12 * u, 12 * u);
    // Kreisbogen: beginnt links (Pfeilseite), läuft über oben/rechts/unten
    // bis kurz vor links unten.
    canvas.drawArc(Rect.fromCircle(center: c, radius: 7 * u), 3.14159265,
        5.2, false, stroke);
    // Pfeilkopf am linken Ende, Spitze senkrecht nach unten.
    canvas.drawPath(
      Path()
        ..moveTo(1.5 * u, 12 * u)
        ..lineTo(8.5 * u, 12 * u)
        ..lineTo(5 * u, 15.5 * u)
        ..close(),
      fill,
    );
    // Punkt in der Mitte.
    canvas.drawCircle(c, 2 * u, fill);
  }

  @override
  bool shouldRepaint(covariant _RestoreDotPainter old) => old.color != color;
}

class _Reveal extends StatefulWidget {
  final bool show;
  final Widget child;
  const _Reveal({required this.show, required this.child});

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: _revealDuration,
    reverseDuration: _revealDuration,
    value: widget.show ? 1 : 0,
  );

  @override
  void didUpdateWidget(covariant _Reveal old) {
    super.didUpdateWidget(old);
    if (old.show != widget.show) {
      widget.show ? _c.forward() : _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = CurvedAnimation(
        parent: _c, curve: _revealCurve, reverseCurve: _revealCurve.flipped);
    final fade = CurvedAnimation(
        parent: _c,
        curve: const Interval(0.0, 0.45, curve: Curves.easeOut),
        reverseCurve: const Interval(0.0, 0.45, curve: Curves.easeIn));
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        if (_c.value == 0) return const SizedBox(width: double.infinity);
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: size.value,
            child: Opacity(
              opacity: fade.value,
              child: Transform.translate(
                offset: Offset(0, -10 * (1 - size.value)),
                child: child,
              ),
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// v96: gemeinsame Bewegung für Zusatzoptionen und Fenstergröße.
const Duration _revealDuration = Duration(milliseconds: 240); // v98: 0,24 s
const Curve _revealCurve = Curves.easeOutQuart;
