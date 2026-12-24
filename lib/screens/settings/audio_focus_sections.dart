import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:musly/services/audio_focus_settings.dart';
import 'package:musly/widgets/settings/settings_icon_badge.dart';
import 'package:musly/widgets/settings/settings_section_card.dart';
import 'package:musly/widgets/settings/settings_switch_tile.dart';

import 'local_music/local_music_ui.dart';

/// Beides gibt es nur unter Android.
bool get _supported => !kIsWeb && Platform.isAndroid;

/// Tab "Audio": Audiofokus.
class AudioFocusSection extends StatelessWidget {
  const AudioFocusSection({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AudioFocusSettings.instance;
    return SettingsSectionCard(
      title: 'Audiofokus',
      children: [
        ListenableBuilder(
          listenable: s,
          builder: (context, _) => Opacity(
            opacity: _supported ? 1 : 0.4,
            child: ListTile(
              contentPadding: settingsTilePadding,
              leading: const SettingsIconBadge(
                icon: CupertinoIcons.speaker_2_fill,
                gradientColors: [Color(0xFF007AFF), Color(0xFF5AC8FA)],
              ),
              title: const Text('Audiofokus', style: TextStyle(fontSize: 16)),
              subtitle: Text('Stufe ${s.level.index}: ${s.level.title}',
                  style: settingsSubtitleStyle(context)),
              trailing: const Icon(CupertinoIcons.chevron_right, size: 18),
              onTap: _supported
                  ? () => showDialog<void>(
                        context: context,
                        builder: (_) => const _AudioFocusDialog(),
                      )
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _AudioFocusDialog extends StatefulWidget {
  const _AudioFocusDialog();

  @override
  State<_AudioFocusDialog> createState() => _AudioFocusDialogState();
}

class _AudioFocusDialogState extends State<_AudioFocusDialog> {
  final _settings = AudioFocusSettings.instance;
  late int _level = _settings.level.index;
  late bool _resume = _settings.resumeAfterCall;

  Widget _rule(LocalUi ui, String text, bool active) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(active ? Icons.check_rounded : Icons.remove_rounded,
                size: 20, color: active ? ui.accent : ui.muted),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text,
                  style: ui.style(15, color: active ? ui.text : ui.muted)),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    final level = FocusLevel.values[_level];
    return LocalDialog(
      title: 'Audiofokus',
      actions: [
        LocalTextButton('OK', onPressed: () => Navigator.of(context).pop()),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Wie soll Musly reagieren, wenn andere Apps Ton abspielen?',
              style: ui.style(15, color: ui.muted)),
          const SizedBox(height: 14),
          Text('Stufe $_level: ${level.title}',
              style: ui.style(16, weight: FontWeight.w600)),
          Slider(
            value: _level.toDouble(),
            max: (FocusLevel.values.length - 1).toDouble(),
            divisions: FocusLevel.values.length - 1,
            activeColor: ui.accent,
            onChanged: (v) => setState(() => _level = v.round()),
            onChangeEnd: (v) =>
                _settings.setLevel(FocusLevel.values[v.round()]),
          ),
          if (level == FocusLevel.off)
            _rule(
                ui,
                '${FocusLevel.off.description} Andere Apps laufen dann '
                'gleichzeitig mit.',
                true),
          _rule(ui, FocusLevel.calls.description, _level >= 1),
          _rule(ui, FocusLevel.longSounds.description, _level >= 2),
          if (level == FocusLevel.pauseAlways)
            _rule(ui, FocusLevel.pauseAlways.description, true)
          else
            _rule(ui, FocusLevel.duck.description, _level >= 3),
          if (_level >= 1) ...[
            const SizedBox(height: 8),
            LocalChoiceRow(
              label: 'Nach dem Anruf fortsetzen',
              selected: _resume,
              onTap: () {
                setState(() => _resume = !_resume);
                _settings.setResumeAfterCall(_resume);
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// Tab "Audio": Verhalten bei Lautstärke 0.
class MutedSection extends StatelessWidget {
  const MutedSection({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AudioFocusSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => SettingsSectionCard(
        title: 'Stummschaltung',
        children: [
          SettingsSwitchTile(
            icon: CupertinoIcons.speaker_slash_fill,
            colors: const [Color(0xFFFF9500), Color(0xFFFFCC00)],
            title: 'Pause, wenn stummgeschaltet',
            subtitle: 'Stellst du die Lautstärke auf 0, pausiert die '
                'Wiedergabe.',
            value: s.pauseWhenMuted,
            onChanged: _supported ? s.setPauseWhenMuted : null,
          ),
          const SettingsDivider(),
          SettingsSwitchTile(
            icon: CupertinoIcons.nosign,
            colors: const [Color(0xFF5856D6), Color(0xFFAF52DE)],
            title: 'Keine Wiedergabe bei Lautstärke 0',
            subtitle: 'Musly startet erst, wenn die Lautstärke über 0 ist.',
            value: s.blockWhenMuted,
            onChanged: _supported ? s.setBlockWhenMuted : null,
          ),
        ],
      ),
    );
  }
}
