import 'package:flutter/material.dart';

import '../../services/player_ui_settings_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/now_playing/lyrics_tools.dart';

/// v146: Einstellungen "Aktuelle Wiedergabe" (Musicolet-Vorbild), geöffnet
/// über "Anzeigen/verstecken/anpassen" im Player-Menü.
class NowPlayingSettingsScreen extends StatelessWidget {
  const NowPlayingSettingsScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => const NowPlayingSettingsScreen()),
    );
  }

  static const coverTapOptions = [
    ('none', 'Nichts ausführen'),
    ('lyrics', 'Songtext anzeigen'),
    ('cover', 'Album-Cover anzeigen'),
    ('playpause', 'Wiedergabe oder Pause'),
  ];

  static const fastSeekOptions = [
    ('off', 'aus'),
    ('long', 'Beim Abspielen von Hörbüchern, Podcasts oder langen Audiodateien'),
    ('always', 'Immer'),
  ];

  @override
  Widget build(BuildContext context) {
    final s = PlayerUiSettingsService();
    final listenables = Listenable.merge([
      s.npRemainingTime,
      s.npSwipeSkip,
      s.npBlurLevel,
      s.npKeepOnPlayer,
      s.npKeepOnLyrics,
      s.npCoverTap,
      s.npShowArtist,
      s.npShowAlbum,
      s.npInfoIcons,
      s.npCenterInfo,
      s.npMarquee,
      s.npFastSeek,
    ]);
    return Scaffold(
      appBar: AppBar(
        // v147: Schriftgröße/-dicke wie im Musicolet-Screenshot.
        title: const Text('Aktuelle Wiedergabe',
            style: TextStyle(
                fontSize: 21, fontWeight: FontWeight.w400, letterSpacing: 0)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: AnimatedBuilder(
        animation: listenables,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _SwitchRow(
              text: 'Wenn aktiviert, wird die verbleibende statt der '
                  'gespielten Zeit des aktuellen Titels anzeigen.',
              muted: true,
              value: s.npRemainingTime.value,
              onChanged: (v) => s.setNp(s.npRemainingTime, v),
            ),
            _SwitchRow(
              text: 'Hoch- für den nächsten, herunterwischen für den '
                  'vorherigen Titel',
              muted: true,
              value: s.npSwipeSkip.value,
              onChanged: (v) => s.setNp(s.npSwipeSkip, v),
            ),
            _BlurRow(
              value: s.npBlurLevel.value,
              onChanged: (v) => s.setNp(s.npBlurLevel, v),
            ),
            _TapRow(
              title: 'Songtext-Auftritt',
              onTap: () => showLyricsAppearanceDialog(context, () {}),
            ),
            _SwitchRow(
              text: 'Display nicht abschalten, wenn der Wiedergabe-Tab '
                  'angezeigt wird',
              muted: true,
              value: s.npKeepOnPlayer.value,
              onChanged: (v) => s.setNp(s.npKeepOnPlayer, v),
            ),
            _SwitchRow(
              text: 'Display nicht abschalten, wenn Songtexte angezeigt '
                  'werden',
              muted: true,
              value: s.npKeepOnLyrics.value,
              onChanged: (v) => s.setNp(s.npKeepOnLyrics, v),
            ),
            _TapRow(
              title: 'Wenn ich auf Albumcover tippe…',
              subtitle: coverTapOptions
                  .firstWhere((o) => o.$1 == s.npCoverTap.value,
                      orElse: () => coverTapOptions[1])
                  .$2,
              onTap: () => _choose(
                context,
                title: 'Wenn ich auf Albumcover tippe…',
                options: coverTapOptions,
                notifier: s.npCoverTap,
                withReset: true,
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            const Padding(
              padding: EdgeInsets.fromLTRB(72, 22, 24, 6),
              child: Text('Anzeigen/verstecken/anpassen',
                  style:
                      TextStyle(color: AppTheme.musicoletRed, fontSize: 15)),
            ),
            _SwitchRow(
              text: 'Künstlername',
              value: s.npShowArtist.value,
              onChanged: (v) => s.setNp(s.npShowArtist, v),
            ),
            _SwitchRow(
              text: 'Albumname',
              value: s.npShowAlbum.value,
              onChanged: (v) => s.setNp(s.npShowAlbum, v),
            ),
            _SwitchRow(
              text: 'Symbole vor Album- und Künstlername',
              value: s.npInfoIcons.value,
              onChanged: (v) => s.setNp(s.npInfoIcons, v),
            ),
            _SwitchRow(
              text: 'Titelinformation zentrieren',
              value: s.npCenterInfo.value,
              onChanged: (v) => s.setNp(s.npCenterInfo, v),
            ),
            _SwitchRow(
              text: 'Lauftext',
              value: s.npMarquee.value,
              onChanged: (v) => s.setNp(s.npMarquee, v),
            ),
            _TapRow(
              title: 'Tasten für schnellen Vor-/Rücklauf',
              subtitle: 'Tipp: Ohne diese Tasten können Sie dennoch durch '
                  'langes Drücken auf die Titelsprungtasten schnell vor- und '
                  'zurückspulen.',
              onTap: () => _choose(
                context,
                title: 'Tasten für schnellen Vor-/Rücklauf',
                options: fastSeekOptions,
                notifier: s.npFastSeek,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Future<void> _choose(
    BuildContext context, {
    required String title,
    required List<(String, String)> options,
    required ValueNotifier<String> notifier,
    bool withReset = false,
  }) {
    final s = PlayerUiSettingsService();
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final o in options)
              RadioListTile<String>(
                value: o.$1,
                groupValue: notifier.value,
                activeColor: AppTheme.musicoletRed,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                title: Text(o.$2),
                onChanged: (v) {
                  if (v != null) s.setNp(notifier, v);
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
        actionsAlignment: withReset
            ? MainAxisAlignment.spaceBetween
            : MainAxisAlignment.end,
        actions: [
          if (withReset)
            TextButton(
              onPressed: () {
                s.resetNp(notifier);
                Navigator.pop(ctx);
              },
              child: const Text('ZURÜCKSETZEN',
                  style: TextStyle(color: AppTheme.musicoletRed)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('ABBRECHEN',
                style: TextStyle(color: AppTheme.musicoletRed)),
          ),
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String text;
  final bool value;
  final bool muted;
  final ValueChanged<bool> onChanged;
  const _SwitchRow({
    required this.text,
    required this.value,
    required this.onChanged,
    this.muted = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        // v149: Einrückung wie Musicolet (Text ab 72, Schalter 14 vom Rand).
        padding: const EdgeInsets.fromLTRB(72, 12, 14, 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: muted ? 15 : 17,
                  color: muted ? Colors.white70 : Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 16),
            _MusicoletSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _TapRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  const _TapRow({required this.title, this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(72, 16, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(fontSize: 17, color: Colors.white)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!,
                  style: const TextStyle(fontSize: 15, color: Colors.white70)),
            ],
          ],
        ),
      ),
    );
  }
}

class _BlurRow extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const _BlurRow({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    // v149: Maße aus dem Musicolet-Screenshot: Leiste ab 81 dp, 172 dp lang,
    // 1,5 dp dick; Wert "3x" bei 320 dp.
    return Padding(
      padding: const EdgeInsets.fromLTRB(72, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Unscharfer Hintergrund',
              style: TextStyle(fontSize: 17, color: Colors.white)),
          const SizedBox(height: 4),
          Row(
            children: [
              const SizedBox(width: 9),
              _StepSlider(value: value, steps: 4, onChanged: onChanged),
              const SizedBox(width: 62),
              Text('${value}x',
                  style: const TextStyle(fontSize: 15, color: Colors.white70)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Schlanker Stufen-Regler (0..steps-1): dünne Linie, runder Knopf.
class _StepSlider extends StatelessWidget {
  final int value;
  final int steps;
  final ValueChanged<int> onChanged;
  static const double width = 185; // v150: +5
  const _StepSlider(
      {required this.value, required this.steps, required this.onChanged});

  void _set(double dx) {
    final f = (dx / width).clamp(0.0, 1.0);
    final v = (f * (steps - 1)).round();
    if (v != value) onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) => _set(d.localPosition.dx),
      onHorizontalDragUpdate: (d) => _set(d.localPosition.dx),
      child: SizedBox(
        width: width,
        height: 30,
        child: CustomPaint(
          painter: _StepSliderPainter(value / (steps - 1)),
        ),
      ),
    );
  }
}

class _StepSliderPainter extends CustomPainter {
  final double f;
  _StepSliderPainter(this.f);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final x = f * size.width;
    const thick = 2;
    canvas.drawRect(Rect.fromLTRB(0, y - thick / 2, size.width, y + thick / 2),
        Paint()..color = Colors.white24);
    canvas.drawRect(Rect.fromLTRB(0, y - thick / 2, x, y + thick / 2),
        Paint()..color = AppTheme.musicoletRed);
    canvas.drawCircle(Offset(x, y), 6, Paint()..color = AppTheme.musicoletRed);
  }

  @override
  bool shouldRepaint(_StepSliderPainter old) => old.f != f;
}

/// v147: Schalter wie in Musicolet (AppCompat-Stil): schmale Spur 34×14,
/// runder Knopf 20, aus = grau, an = rot mit gedämpft roter Spur.
class _MusicoletSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const _MusicoletSwitch({required this.value, required this.onChanged});

  // v148: kräftigere Farben.
  static const _thumbOff = Color(0xFFD0D0D0);
  static const _trackOff = Color(0xFF6E6E6E);
  static const _thumbOn = Color(0xFFE5141B); // v149: röter
  static const _trackOn = Color(0xFF931217);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: SizedBox(
        width: 48,
        height: 32,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 30, // v148: Spur kürzer (vorher 34)
              height: 14,
              decoration: BoxDecoration(
                color: value ? _trackOn : _trackOff,
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            AnimatedAlign(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: value ? _thumbOn : _thumbOff,
                    shape: BoxShape.circle,
                    boxShadow: const [
                      BoxShadow(
                          color: Colors.black45,
                          blurRadius: 2,
                          offset: Offset(0, 1)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
