import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:musly/services/headset_settings.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:musly/utils/context_extensions.dart';
import 'package:musly/widgets/settings/settings_icon_badge.dart';
import 'package:musly/widgets/settings/settings_section_card.dart';

import 'local_music/local_music_ui.dart';

/// 1.30.0: Kopfhörer, Bluetooth und Lautsprecher (Vorbild Musicolet). Die
/// früheren Inhalte dieses Tabs stehen im Tab "Audio".
class SettingsPlaybackTab extends StatelessWidget {
  const SettingsPlaybackTab({super.key});

  static const _blue = [Color(0xFF007AFF), Color(0xFF5AC8FA)];
  static const _green = [Color(0xFF34C759), Color(0xFF30D158)];
  static const _orange = [Color(0xFFFF9500), Color(0xFFFFCC00)];
  static const _red = [Color(0xFFFF2D55), Color(0xFFFF6B6B)];
  static const _purple = [Color(0xFF5856D6), Color(0xFFAF52DE)];

  @override
  Widget build(BuildContext context) {
    final s = HeadsetSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          SettingsSectionCard(
            title: 'Pause beim Trennen',
            children: [
              _SwitchTile(
                icon: CupertinoIcons.pause_fill,
                colors: _red,
                title: 'Pause beim Trennen',
                subtitle: 'Wird die Verbindung zu Kopfhörern, Lautsprecher '
                    'oder Bluetooth getrennt, pausiert die Wiedergabe sofort.',
                value: s.pauseOnDisconnect,
                onChanged: s.setPauseOnDisconnect,
              ),
            ],
          ),
          const SizedBox(height: 24),
          SettingsSectionCard(
            title: 'Wiedergabe fortsetzen, wenn verbunden',
            children: [
              _SwitchTile(
                icon: CupertinoIcons.bluetooth,
                colors: _blue,
                title: 'Bei Bluetooth-Verbindung fortsetzen',
                value: s.resumeOnBluetooth,
                onChanged: s.setResumeOnBluetooth,
              ),
              const SettingsDivider(),
              _SwitchTile(
                icon: CupertinoIcons.headphones,
                colors: _green,
                title: 'Bei Kabel oder USB fortsetzen',
                value: s.resumeOnWired,
                onChanged: s.setResumeOnWired,
              ),
              const SettingsDivider(),
              _SwitchTile(
                icon: CupertinoIcons.link,
                colors: _orange,
                title: 'Nur, wenn durch Trennung pausiert',
                subtitle: 'Hast du selbst pausiert, bleibt es beim Verbinden '
                    'still.',
                value: s.resumeOnlyIfDisconnected,
                onChanged: s.resumeOnBluetooth || s.resumeOnWired
                    ? s.setResumeOnlyIfDisconnected
                    : null,
              ),
              const _Note('Funktioniert, solange Musly offen oder in der '
                  'Benachrichtigungsleiste zu sehen ist.'),
            ],
          ),
          const SizedBox(height: 24),
          SettingsSectionCard(
            title: 'Ungewollte automatische Wiedergabe',
            children: [
              _SwitchTile(
                icon: CupertinoIcons.hand_raised_fill,
                colors: _purple,
                title: 'Ungewollte Wiedergabe verhindern',
                subtitle: 'Manche Bluetooth-Geräte, USB-Geräte und Autos '
                    'schicken beim Verbinden oder Trennen von selbst einen '
                    'Play-Befehl. Musly ignoriert Play-Befehle von außen dann '
                    'vier Sekunden lang.',
                value: s.preventAutoplay,
                onChanged: s.setPreventAutoplay,
              ),
              const SettingsDivider(),
              _SwitchTile(
                icon: CupertinoIcons.lock_fill,
                colors: _purple,
                title: 'Strenger',
                subtitle: 'Ist Musly geschlossen, wird jeder Play-Befehl '
                    'ignoriert. Per Kopfhörer lässt sich die Wiedergabe dann '
                    'erst starten, wenn Musly läuft.',
                value: s.preventStrict,
                onChanged: s.preventAutoplay ? s.setPreventStrict : null,
              ),
            ],
          ),
          const SizedBox(height: 24),
          SettingsSectionCard(
            title: 'Headset-Taste',
            children: [
              _ActionTile(
                title: 'Doppelklick auf Kopfhörertaste',
                value: s.doublePress,
                onChanged: s.setDoublePress,
              ),
              const SettingsDivider(),
              _ActionTile(
                title: 'Dreifachklick auf Kopfhörertaste',
                value: s.triplePress,
                onChanged: s.setTriplePress,
              ),
              const SettingsDivider(),
              const _InfoTile(
                icon: CupertinoIcons.forward_fill,
                title: 'Ab dem Vierfachklick wird vorgespult',
                subtitle: 'Jeder weitere Klick springt 10 Sekunden weiter.',
              ),
              const SettingsDivider(),
              _InfoTile(
                icon: CupertinoIcons.info,
                title: 'Erlaubte Pause zwischen zwei Klicks',
                onTap: () => _showInfo(
                  context,
                  'Erlaubte Pause zwischen zwei Klicks',
                  'Beim Doppel- und Dreifachklick dürfen zwischen zwei Klicks '
                      'höchstens 700 Millisekunden liegen.\n\n'
                      'Ab dem vierten Klick sind es 3 Sekunden, damit du '
                      'bequem weiter vorspulen kannst.\n\n'
                      'Das ist nur eine Information, die Zeiten lassen sich '
                      'nicht ändern.',
                ),
              ),
              const SettingsDivider(),
              _InfoTile(
                icon: CupertinoIcons.exclamationmark_triangle,
                title: 'Die Taste macht etwas anderes?',
                onTap: () => _showInfo(
                  context,
                  'Die Taste macht etwas anderes?',
                  'Viele Bluetooth-Kopfhörer zählen die Klicks selbst und '
                      'schicken nur das Ergebnis, zum Beispiel „nächster '
                      'Titel“. Auch manche Handyhersteller fangen die Taste '
                      'ab.\n\n'
                      'Musly erfährt dann nichts von den einzelnen Klicks, und '
                      'die Einstellungen hier haben keine Wirkung. Bei '
                      'manchen Kopfhörern lässt sich die Belegung in der App '
                      'des Herstellers ändern.',
                ),
              ),
            ],
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  static void _showInfo(BuildContext context, String title, String text) {
    showDialog<void>(
      context: context,
      builder: (context) => LocalDialog(
        title: title,
        actions: [
          LocalTextButton('OK', onPressed: () => Navigator.of(context).pop()),
        ],
        child: Text(text, style: LocalUi.of(context).style(15)),
      ),
    );
  }
}

TextStyle _subtitleStyle(BuildContext context) => TextStyle(
      fontSize: 13,
      color: context.isDark
          ? AppTheme.darkSecondaryText
          : AppTheme.lightSecondaryText,
    );

const _tilePadding = EdgeInsets.symmetric(horizontal: 16, vertical: 4);

class _SwitchTile extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final String title;
  final String? subtitle;
  final bool value;

  /// null = ausgegraut.
  final ValueChanged<bool>? onChanged;

  const _SwitchTile({
    required this.icon,
    required this.colors,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onChanged == null ? 0.4 : 1,
      child: ListTile(
        contentPadding: _tilePadding,
        leading: SettingsIconBadge(icon: icon, gradientColors: colors),
        title: Text(title, style: const TextStyle(fontSize: 16)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: _subtitleStyle(context)),
        trailing: CupertinoSwitch(
          value: value,
          activeTrackColor: Theme.of(context).colorScheme.primary,
          onChanged: onChanged,
        ),
        onTap: onChanged == null ? null : () => onChanged!(!value),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final String title;
  final HeadsetAction value;
  final ValueChanged<HeadsetAction> onChanged;

  const _ActionTile({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  Future<void> _choose(BuildContext context) async {
    final action = await showDialog<HeadsetAction>(
      context: context,
      builder: (context) => LocalDialog(
        title: title,
        actions: [
          LocalTextButton('Abbrechen',
              onPressed: () => Navigator.of(context).pop()),
        ],
        child: Column(
          children: [
            for (final action in HeadsetAction.values)
              LocalChoiceRow(
                label: action.label,
                selected: action == value,
                radio: true,
                onTap: () => Navigator.of(context).pop(action),
              ),
          ],
        ),
      ),
    );
    if (action != null) onChanged(action);
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: _tilePadding,
      leading: const SettingsIconBadge(
        icon: CupertinoIcons.headphones,
        gradientColors: SettingsPlaybackTab._blue,
      ),
      title: Text(title, style: const TextStyle(fontSize: 16)),
      subtitle: Text(value.label, style: _subtitleStyle(context)),
      trailing: const Icon(CupertinoIcons.chevron_right, size: 18),
      onTap: () => _choose(context),
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  const _InfoTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final style = _subtitleStyle(context);
    return ListTile(
      contentPadding: _tilePadding,
      leading: SizedBox(
        width: 32,
        child: Icon(icon, size: 20, color: style.color),
      ),
      title: Text(title, style: const TextStyle(fontSize: 15)),
      subtitle: subtitle == null ? null : Text(subtitle!, style: style),
      trailing: onTap == null
          ? null
          : const Icon(CupertinoIcons.chevron_right, size: 18),
      onTap: onTap,
    );
  }
}

class _Note extends StatelessWidget {
  final String text;
  const _Note(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(text, style: _subtitleStyle(context)),
        ),
      );
}
