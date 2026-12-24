import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/services/home_widget_service.dart';
import 'package:musly/widgets/common/floating_toast.dart';
import 'package:musly/widgets/settings/settings_icon_badge.dart';
import 'package:musly/widgets/settings/settings_section_card.dart';
import 'package:musly/widgets/settings/settings_switch_tile.dart';
import 'package:provider/provider.dart';

import 'local_music/local_music_ui.dart';

/// 1.33.0: Einstellungen der Homescreen-Widgets (Vorbild Musicolet).
class HomeWidgetsPage extends StatefulWidget {
  const HomeWidgetsPage({super.key});

  @override
  State<HomeWidgetsPage> createState() => _HomeWidgetsPageState();
}

class _HomeWidgetsPageState extends State<HomeWidgetsPage> {
  final _service = HomeWidgetService.instance;
  WidgetKind _kind = WidgetKind.simple;
  late int _transparency = _service.transparency;
  Color _cover = const Color(0xFF1E1E1E);
  Color _wallpaper = const Color(0xFF1E1E1E);

  @override
  void initState() {
    super.initState();
    _service.colors().then((c) {
      if (c == null || !mounted) return;
      setState(() {
        _cover = c.cover;
        _wallpaper = c.wallpaper;
      });
    });
  }

  Color _background(BuildContext context) {
    const dark = Color(0xFF1E1E1E);
    switch (_service.theme) {
      case WidgetTheme.light:
        return Colors.white;
      case WidgetTheme.dark:
        return dark;
      case WidgetTheme.system:
        final system = MediaQuery.platformBrightnessOf(context);
        return system == Brightness.dark ? dark : Colors.white;
      case WidgetTheme.cover:
        return _cover;
      case WidgetTheme.wallpaper:
        return _wallpaper;
    }
  }

  Future<void> _add() async {
    final ok = await _service.pin(_kind);
    if (ok || !mounted) return;
    FloatingToast.show(
      context,
      'Dein Startbildschirm lässt das nicht zu. Halte ihn lange gedrückt '
      'und wähle „Widgets“.',
    );
  }

  static IconData _icon(WidgetPart part) {
    switch (part) {
      case WidgetPart.art:
        return CupertinoIcons.photo_fill;
      case WidgetPart.favorite:
        return CupertinoIcons.heart_fill;
      case WidgetPart.playlist:
        return CupertinoIcons.text_badge_plus;
      case WidgetPart.seek:
        return CupertinoIcons.forward_fill;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return LocalPage(
      title: 'Homescreen-Widgets',
      body: ListenableBuilder(
        listenable: _service,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: CupertinoSlidingSegmentedControl<WidgetKind>(
                groupValue: _kind,
                children: {
                  for (final kind in WidgetKind.values)
                    kind: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        kind == WidgetKind.queue ? 'Warteschlange' : kind.label,
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                },
                onValueChanged: (kind) {
                  if (kind != null) setState(() => _kind = kind);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: _Preview(
                kind: _kind,
                background: _background(context),
                opacity: 1 - _transparency / 100,
                shows: (part) => _service.shows(_kind, part),
              ),
            ),
            Center(
              child: TextButton.icon(
                onPressed: _add,
                icon: const Icon(CupertinoIcons.add),
                label: const Text('Zum Startbildschirm hinzufügen'),
              ),
            ),
            const SizedBox(height: 12),
            SettingsSectionCard(
              title: 'Anzeigen in „${_kind.label}“',
              children: [
                for (final part in WidgetPart.values)
                  if (HomeWidgetService.hasPart(_kind, part)) ...[
                    if (part != WidgetPart.art) const SettingsDivider(),
                    SettingsSwitchTile(
                      icon: _icon(part),
                      colors: const [Color(0xFF007AFF), Color(0xFF5AC8FA)],
                      title: part.label,
                      value: _service.shows(_kind, part),
                      onChanged: (v) => _service.setShows(_kind, part, v),
                    ),
                  ],
              ],
            ),
            const SizedBox(height: 24),
            SettingsSectionCard(
              title: 'Farbe aller Widgets',
              children: [
                for (final theme in WidgetTheme.values)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    leading: Icon(
                      theme == _service.theme
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: theme == _service.theme
                          ? accent
                          : settingsSubtitleStyle(context).color,
                    ),
                    title: Text(
                      theme.label,
                      style: const TextStyle(fontSize: 16),
                    ),
                    onTap: () => _service.setTheme(theme),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            SettingsSectionCard(
              title: 'Hintergrund aller Widgets',
              children: [
                ListTile(
                  contentPadding: settingsTilePadding,
                  leading: const SettingsIconBadge(
                    icon: CupertinoIcons.circle_lefthalf_fill,
                    gradientColors: [Color(0xFF5856D6), Color(0xFFAF52DE)],
                  ),
                  title: Text(
                    'Transparenz: $_transparency %',
                    style: const TextStyle(fontSize: 16),
                  ),
                  subtitle: Slider(
                    value: _transparency.toDouble(),
                    max: 100,
                    divisions: 20,
                    activeColor: accent,
                    onChanged: (v) => setState(() => _transparency = v.round()),
                    onChangeEnd: (v) => _service.setTransparency(v.round()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }
}

/// Nachgezeichnetes Widget. Das echte zeichnet Android.
class _Preview extends StatelessWidget {
  final WidgetKind kind;
  final Color background;
  final double opacity;
  final bool Function(WidgetPart part) shows;

  const _Preview({
    required this.kind,
    required this.background,
    required this.opacity,
    required this.shows,
  });

  Color get _text =>
      background.computeLuminance() > 0.4 ? Colors.black : Colors.white;

  Widget _box({required double? height, required Widget child}) => Container(
    height: height,
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: background.withValues(alpha: opacity),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );

  Widget _art(double size, {Widget? child}) => Container(
    width: size,
    height: size,
    margin: const EdgeInsets.only(right: 10),
    decoration: BoxDecoration(
      color: shows(WidgetPart.art) ? Colors.grey : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
    ),
    child: child ?? const Icon(Icons.music_note, color: Colors.white70),
  );

  Widget _line(
    String text,
    double size, {
    bool bold = false,
    bool center = false,
  }) => SizedBox(
    width: double.infinity,
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: TextStyle(
        fontSize: size,
        height: 1.25,
        fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        color: bold ? _text : _text.withValues(alpha: 0.75),
      ),
    ),
  );

  Widget _buttons(double size) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceAround,
    children: [
      if (shows(WidgetPart.favorite))
        Icon(Icons.favorite_border, size: size * 0.75, color: _text),
      Icon(Icons.skip_previous, size: size, color: _text),
      if (shows(WidgetPart.seek))
        Icon(Icons.fast_rewind, size: size * 0.85, color: _text),
      Icon(Icons.play_arrow, size: size, color: _text),
      if (shows(WidgetPart.seek))
        Icon(Icons.fast_forward, size: size * 0.85, color: _text),
      Icon(Icons.skip_next, size: size, color: _text),
      if (shows(WidgetPart.playlist))
        Icon(Icons.playlist_add, size: size * 0.75, color: _text),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final song = player.currentSong;
    final title = song?.title ?? 'Titel';
    final artist = song?.artist ?? 'Interpret';

    switch (kind) {
      case WidgetKind.simple:
        return _box(
          height: 72,
          child: Row(
            children: [
              Icon(Icons.skip_previous, size: 30, color: _text),
              const SizedBox(width: 6),
              _art(50, child: Icon(Icons.play_arrow, size: 32, color: _text)),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [_line(title, 15, bold: true), _line(artist, 12)],
                ),
              ),
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (shows(WidgetPart.favorite))
                    Icon(Icons.favorite_border, size: 21, color: _text),
                  if (shows(WidgetPart.playlist))
                    Icon(Icons.playlist_add, size: 21, color: _text),
                ],
              ),
              const SizedBox(width: 6),
              Icon(Icons.skip_next, size: 30, color: _text),
            ],
          ),
        );
      case WidgetKind.advanced:
        return _box(
          height: 72,
          child: Row(
            children: [
              if (shows(WidgetPart.art)) _art(52),
              Expanded(
                child: Column(
                  children: [
                    _line('$title – $artist', 12.5, bold: true, center: true),
                    Expanded(child: _buttons(30)),
                  ],
                ),
              ),
            ],
          ),
        );
      case WidgetKind.queue:
        final queue = player.queue;
        final first = player.currentIndex < 0 ? 0 : player.currentIndex;
        return Column(
          children: [
            _box(
              height: 100,
              child: Row(
                children: [
                  if (shows(WidgetPart.art)) _art(72),
                  Expanded(
                    child: Column(
                      children: [
                        _line(title, 17, bold: true, center: true),
                        _line(artist, 13, center: true),
                        Expanded(child: _buttons(32)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            _box(
              height: null,
              child: Column(
                children: [
                  _line(
                    queue.isEmpty
                        ? 'Aktuelle Warteschlange'
                        : 'Aktuelle Warteschlange '
                              '(${first + 1}/${queue.length})',
                    13,
                    center: true,
                  ),
                  const SizedBox(height: 4),
                  for (final s in queue.skip(first).take(3))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: _line('${s.title} · ${s.artist ?? ''}', 13.5),
                    ),
                ],
              ),
            ),
          ],
        );
    }
  }
}
