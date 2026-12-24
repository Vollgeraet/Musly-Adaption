import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../l10n/app_localizations.dart';
import '../models/song.dart';
import '../providers/player_provider.dart';
import '../providers/library_provider.dart';
import '../services/subsonic_service.dart';
import '../services/local_music_service.dart';
import '../services/offline_service.dart';
import '../widgets/common/floating_toast.dart';
import '../widgets/modals/playlist_picker_dialog.dart';
import '../services/usb_dac_service.dart';

/// Aktionen, die sowohl aus dem Song-Optionsmenü (drei Punkte bei einem
/// Titel) als auch aus dem "..."-Menü der Now-Playing-Ansicht heraus
/// aufgerufen werden können, gebündelt an einer Stelle statt dupliziert.
class SongMenuActions {
  SongMenuActions._();

  static void showSpeedPitchDialog(
      BuildContext context, PlayerProvider playerProvider) {
    if (UsbDacService.instance.direct) {
      FloatingToast.show(
        context,
        'Bei bitgenauer Wiedergabe über den USB-DAC sind Geschwindigkeit und '
        'Tonhöhe nicht verfügbar.',
        duration: const Duration(seconds: 3),
      );
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: const Text('Wiedergabegeschwindigkeit und Tonhöhe'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                    'Geschwindigkeit: ${playerProvider.playbackSpeed.toStringAsFixed(2)}x'),
                Slider(
                  min: 0.25,
                  max: 2.0,
                  divisions: 35,
                  value: playerProvider.playbackSpeed.clamp(0.25, 2.0),
                  onChanged: (val) {
                    playerProvider.setPlaybackSpeed(val);
                    setDialogState(() {});
                  },
                ),
                const SizedBox(height: 8),
                Text('Tonhöhe: ${playerProvider.pitch.toStringAsFixed(2)}x'),
                Slider(
                  min: 0.5,
                  max: 2.0,
                  divisions: 30,
                  value: playerProvider.pitch.clamp(0.5, 2.0),
                  onChanged: playerProvider.pitchCorrection
                      ? null
                      : (val) {
                          playerProvider.setPitch(val);
                          setDialogState(() {});
                        },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tonhöhe an Geschwindigkeit koppeln'),
                  value: playerProvider.pitchCorrection,
                  onChanged: (_) {
                    playerProvider.togglePitchCorrection();
                    setDialogState(() {});
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Fertig'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Nur Server-Songs lassen sich herunterladen (lokale liegen schon auf dem Gerät).
  static bool canDownload(Song song) => !song.isLocal;

  static bool isDownloaded(Song song) =>
      OfflineService().isSongExported(song);

  /// Lädt die Originaldatei des Songs (Name und Format wie auf dem Server,
  /// z. B. .flac bleibt .flac) in den Download-Ordner des Geräts. Auch bei
  /// bereits vorhandenem Download erlaubt ("Nochmals herunterladen").
  static Future<void> downloadSong(BuildContext context, Song song) async {
    // Alles Kontextabhängige VOR dem ersten await holen (das Menü ist beim
    // Start schon im Schließen).
    final overlay = FloatingToast.overlayOf(context);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final offline = OfflineService();

    void toast(String text, {int seconds = 2}) {
      if (overlay != null) {
        FloatingToast.showOn(overlay, text,
            duration: Duration(seconds: seconds));
      }
    }

    final again = offline.isSongExported(song);
    toast(again
        ? '"${song.title}" wird erneut heruntergeladen ...'
        : '"${song.title}" wird heruntergeladen ...');

    final savedName = await offline.exportSongOriginal(song, subsonic);

    toast(
      savedName != null
          ? 'Gespeichert als "$savedName"'
          : 'Download von "${song.title}" fehlgeschlagen',
      seconds: 4,
    );
  }

  static bool canDeletePermanently(Song song) =>
      song.isLocal && (song.path?.isNotEmpty ?? false);

  static Future<void> deleteLocalSongPermanently(
    BuildContext context,
    Song song, {
    VoidCallback? onDeleted,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final localMusicService =
        Provider.of<LocalMusicService>(context, listen: false);

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dauerhaft löschen'),
        content: Text(
          '"${song.title}" wird unwiderruflich von diesem Gerät gelöscht. Fortfahren?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final path = song.path;
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      }
      await localMusicService.removeSongById(song.id);
      onDeleted?.call();

      if (context.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('"${song.title}" wurde gelöscht'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Löschen fehlgeschlagen: $e'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Zentral schwebender Dialog: Wiedergabelisten wählen (hinzufügen) oder
  /// nur die Listen, die den Song enthalten (entfernen).
  static void showPlaylistPicker(BuildContext context, Song song) {
    PlaylistPickerDialog.show(context, song);
  }
}
