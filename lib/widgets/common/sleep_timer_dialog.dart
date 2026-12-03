import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/player_provider.dart';

/// Schlummerfunktion (Sleep-Timer): Wiedergabe nach einer gewählten Zeit oder
/// am Ende des aktuellen Songs stoppen. Nutzt den vorhandenen Timer des
/// [PlayerProvider] (gleiche Logik wie im "Mehr"-Menü des Players).
Future<void> showSleepTimerDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      return Consumer<PlayerProvider>(
        builder: (ctx, player, _) {
          void choose({int minutes = 0, bool endOfSong = false}) {
            if (endOfSong) {
              player.setSleepTimer(Duration.zero, endCurrentSong: true);
            } else if (minutes == 0) {
              player.setSleepTimer(Duration.zero, endCurrentSong: false);
            } else {
              player.setSleepTimer(Duration(minutes: minutes));
            }
            Navigator.of(ctx).pop();
          }

          String status = 'Aus';
          if (player.sleepTimerEndCurrentSong) {
            status = 'Stoppt am Ende des Songs';
          } else {
            final remaining = player.sleepTimerRemaining;
            if (remaining != null) {
              final s = (remaining.inSeconds % 60).toString().padLeft(2, '0');
              status = 'Stoppt in ${remaining.inMinutes}:$s';
            }
          }

          return SimpleDialog(
            title: const Text('Schlummerfunktion'),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  status,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.primary),
                ),
              ),
              SimpleDialogOption(
                onPressed: () => choose(),
                child: const Text('Aus'),
              ),
              for (final m in const [5, 10, 15, 30, 45, 60])
                SimpleDialogOption(
                  onPressed: () => choose(minutes: m),
                  child: Text('$m Minuten'),
                ),
              SimpleDialogOption(
                onPressed: () => choose(endOfSong: true),
                child: const Text('Ende des Songs'),
              ),
            ],
          );
        },
      );
    },
  );
}
