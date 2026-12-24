import 'dart:io';

import 'package:flutter/material.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/services/local_music_service.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'local_music_dialogs.dart';
import 'local_music_ui.dart';

final _service = LocalMusicService();

/// "Erweitert"
class LocalAdvancedScreen extends StatelessWidget {
  const LocalAdvancedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return LocalPage(
      title: 'Erweitert',
      body: ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          final star = _service.hasFullAccess ? '' : ' *';
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              // Der Scanner des Systems bräuchte eigenen Android-Code.
              Opacity(
                opacity: 0.4,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Bevorzugter Scanner', style: ui.style(16.5)),
                      Text('Scanner von Musly',
                          style: ui.style(14, color: ui.muted)),
                    ],
                  ),
                ),
              ),
              LocalCheckRow(
                description: 'Wenn das AlbumArtist-Tag nicht vorhanden ist, '
                    'das Artist-Tag verwenden.',
                value: _service.useArtistAsAlbumArtist,
                onChanged: _service.setUseArtistAsAlbumArtist,
              ),
              LocalCheckRow(
                title: 'Versteckte Ordner scannen$star',
                description:
                    'Ordner scannen, deren Namen mit einem Punkt (.) beginnen',
                value: _service.scanHiddenFolders,
                onChanged: _service.setScanHiddenFolders,
              ),
              LocalCheckRow(
                title: '„nomedia“-Ordner scannen$star',
                description:
                    'Ordner scannen, die eine „.nomedia“-Datei enthalten',
                value: _service.scanNomediaFolders,
                onChanged: _service.setScanNomediaFolders,
              ),
              LocalCheckRow(
                title: 'Videodateien scannen$star',
                description: 'Sie werden als Audiodateien abgespielt. Es werden '
                    'nicht alle Formate unterstützt.',
                value: _service.scanVideos,
                onChanged: _service.setScanVideos,
              ),
              if (!_service.hasFullAccess)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                  child: LocalLink('* Eingeschränkter Zugang (Mehr wissen)',
                      onTap: () => showLimitedAccessDialog(context)),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// "Extra-Infos in den Tags verstecken"
class HideTagExtrasScreen extends StatelessWidget {
  const HideTagExtrasScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return LocalPage(
      title: 'Extra-Infos in den Tags verstecken',
      body: ListenableBuilder(
        listenable: _service,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            LocalCheckRow(
              description: 'Webseiten-URLs und andere Dinge des Tags des '
                  'aktuellen Titels verstecken. Dies betrifft den '
                  'Wiedergabe-Tab, Benachrichtigungen und den Sperrbildschirm.',
              value: _service.hideExtrasCurrent,
              onChanged: (v) async {
                final player = context.read<PlayerProvider>();
                await _service.setHideExtrasCurrent(v);
                player.tagDisplayChanged();
              },
            ),
            LocalCheckRow(
              description: 'Webseiten-URLs und andere Dinge der Tags aller '
                  'lokalen Titel verstecken. Diese Einstellung greift überall.',
              value: _service.hideExtrasAll,
              onChanged: _service.setHideExtrasAll,
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(Icons.help_outline, color: ui.muted),
              title: Text('Was bedeutet diese Funktion?',
                  style: ui.style(15, color: ui.muted)),
              onTap: () => _showHelp(context),
            ),
          ],
        ),
      ),
    );
  }

  void _showHelp(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => LocalDialog(
        title: 'Was bedeutet diese Funktion?',
        actions: [
          LocalTextButton('Verstanden',
              onPressed: () => Navigator.of(context).pop()),
        ],
        child: Text(
          'Heruntergeladene Titel tragen oft Werbung in den Tags, zum '
          'Beispiel:\n\n'
          'Beispieltitel - 320kbps | meinemusikseite.com\n\n'
          'Musly zeigt dann nur noch „Beispieltitel“. Entfernt werden '
          'Webseiten und Angaben zur Bitrate. Die Dateien selbst bleiben '
          'unverändert.\n\n'
          'Enthält ein echter Titel etwas, das wie eine Webseite aussieht, '
          'verschwindet das ebenfalls aus der Anzeige.',
          style: LocalUi.of(context).style(15),
        ),
      ),
    );
  }
}

/// "Ausgeschlossen oder fehlend"
class SkippedTracksScreen extends StatelessWidget {
  const SkippedTracksScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final entries = _service.skipped.entries.toList()
          ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
        return LocalPage(
          title: 'Ausgeschlossen oder fehlend',
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Text('Kein Titel ausgeschlossen oder fehlend',
                            style: ui.style(15, color: ui.muted)))
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (_, i) {
                          final MapEntry(key: path, value: reason) = entries[i];
                          return ListTile(
                            title: Text(p.basename(path), style: ui.style(15)),
                            subtitle: Text(
                                '${folderLabel(File(path).parent.path)}\n'
                                '${reason.label}',
                                style: ui.style(12.5, color: ui.muted)),
                          );
                        },
                      ),
              ),
              if (entries.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Center(
                    child: LocalTextButton('Aus dieser Liste entfernen',
                        onPressed: _service.isScanning
                            ? null
                            : _service.forgetSkipped),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
