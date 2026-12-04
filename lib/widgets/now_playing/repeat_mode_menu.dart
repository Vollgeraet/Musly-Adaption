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
      builder: (ctx) => RepeatModeMenu(player: player),
    );
  }

  @override
  State<RepeatModeMenu> createState() => _RepeatModeMenuState();
}

enum _Tab { einfach, erweitert }

class _RepeatModeMenuState extends State<RepeatModeMenu> {
  _Tab _tab = _Tab.einfach;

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
                child: _tab == _Tab.einfach
                    ? _buildEinfach(context)
                    : _buildErweitert(context, dividerColor),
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
                  onEinfach: () => setState(() => _tab = _Tab.einfach),
                  onErweitert: () => setState(() => _tab = _Tab.erweitert),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Zurücksetzen',
                  icon: const Icon(Icons.restore_rounded),
                  onPressed: () {
                    widget.player.setRepeatMode(RepeatMode.off);
                    widget.player.setSongEndAction(SongEndAction.next);
                    widget.player.setQueueEndAction(QueueEndAction.stop);
                    widget.player.setReshuffleOnLoop(true);
                    setState(() {});
                  },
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
      required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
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

  Widget _buildEinfach(BuildContext context) {
    final mode = widget.player.repeatMode;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _row(context,
            selected: mode == RepeatMode.off,
            glyph: _g('1', EndGlyphKind.charArrow),
            title: 'Nächsten Titel spielen',
            onTap: () => setState(() => widget.player.setRepeatMode(RepeatMode.off))),
        _row(context,
            selected: mode == RepeatMode.all,
            glyph: _g('Q', EndGlyphKind.repeat),
            title: 'Warteschlange wiederholen',
            onTap: () => setState(() => widget.player.setRepeatMode(RepeatMode.all))),
        _row(context,
            selected: mode == RepeatMode.one,
            glyph: _g('1', EndGlyphKind.repeat),
            title: 'Titel wiederholen',
            onTap: () => setState(() => widget.player.setRepeatMode(RepeatMode.one))),
      ],
    );
  }

  Widget _buildErweitert(BuildContext context, Color dividerColor) {
    final mode = widget.player.repeatMode;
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
