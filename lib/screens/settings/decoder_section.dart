import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/services/decoder_service.dart';
import 'package:musly/widgets/settings/settings_icon_badge.dart';
import 'package:musly/widgets/settings/settings_section_card.dart';
import 'package:musly/widgets/settings/settings_switch_tile.dart';
import 'package:provider/provider.dart';

import 'local_music/local_music_ui.dart';

/// Tab "Audio": Auswahl des Decoders (1.32.0, Vorbild Musicolet).
class DecoderSection extends StatelessWidget {
  const DecoderSection({super.key});

  static const _muslyName = 'Musly-Decoder';
  static const _systemName = 'System-Decoder';

  Future<void> _choose(BuildContext context) async {
    final decoder = DecoderService.instance;
    final player = context.read<PlayerProvider>();
    final musly = await showDialog<bool>(
      context: context,
      builder: (context) {
        final ui = LocalUi.of(context);
        Widget option(bool value, String name, String description) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LocalChoiceRow(
                  label: name,
                  selected: decoder.musly == value,
                  radio: true,
                  onTap: () => Navigator.of(context).pop(value),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 44, bottom: 10),
                  child: Text(description,
                      style: ui.style(14, color: ui.muted)),
                ),
              ],
            );
        return LocalDialog(
          title: 'Decoder',
          actions: [
            LocalTextButton('Abbrechen',
                onPressed: () => Navigator.of(context).pop()),
          ],
          child: Column(
            children: [
              option(true, _muslyName,
                  'In Musly eingebaut. Kann viel mehr Formate, zum Beispiel '
                  'WMA, APE und DSD.'),
              option(false, _systemName,
                  'Der Decoder von Android. Reicht für MP3, FLAC, AAC, Ogg '
                  'und Opus.'),
            ],
          ),
        );
      },
    );
    if (musly == null || musly == decoder.musly) return;
    await decoder.setMusly(musly);
    // Der laufende Titel geht an derselben Stelle weiter.
    await player.reloadQueueSources();
  }

  void _showFormats(BuildContext context) {
    final decoder = DecoderService.instance;
    showDialog<void>(
      context: context,
      builder: (context) {
        final ui = LocalUi.of(context);
        List<Widget> block(String name, List<String> formats) => [
              Text(name, style: ui.style(16, weight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text((List.of(formats)..sort()).join(', '),
                  style: ui.style(15, color: ui.muted)),
            ];
        return LocalDialog(
          title: 'Unterstützte Dateitypen',
          actions: [
            LocalTextButton('OK', onPressed: () => Navigator.of(context).pop()),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...block(_muslyName, DecoderService.muslyFormats),
              const SizedBox(height: 18),
              ...block('$_systemName (dieses Gerät)', decoder.systemFormats),
              const SizedBox(height: 18),
              Text(
                'Ist Transcoding an, wandelt der Server die Titel vorher um. '
                'Dann kommt hier immer das Format aus den '
                'Transcoding-Einstellungen an.',
                style: ui.style(13.5, color: ui.muted),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final decoder = DecoderService.instance;
    return ListenableBuilder(
      listenable: decoder,
      builder: (context, _) => Opacity(
        opacity: decoder.available ? 1 : 0.4,
        child: IgnorePointer(
          ignoring: !decoder.available,
          child: SettingsSectionCard(
            title: 'Decoder',
            children: [
              ListTile(
                contentPadding: settingsTilePadding,
                leading: const SettingsIconBadge(
                  icon: CupertinoIcons.waveform_path,
                  gradientColors: [Color(0xFF5856D6), Color(0xFFAF52DE)],
                ),
                title: const Text('Decoder', style: TextStyle(fontSize: 16)),
                subtitle: Text(decoder.musly ? _muslyName : _systemName,
                    style: settingsSubtitleStyle(context)),
                trailing: const Icon(CupertinoIcons.chevron_right, size: 18),
                onTap: () => _choose(context),
              ),
              const SettingsDivider(),
              ListTile(
                contentPadding: settingsTilePadding,
                leading: SizedBox(
                  width: 32,
                  child: Icon(CupertinoIcons.info,
                      size: 20, color: settingsSubtitleStyle(context).color),
                ),
                title: const Text('Unterstützte Dateitypen',
                    style: TextStyle(fontSize: 15)),
                trailing: const Icon(CupertinoIcons.chevron_right, size: 18),
                onTap: () => _showFormats(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
