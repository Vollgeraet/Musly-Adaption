import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/song.dart';
import '../../providers/player_provider.dart';
import '../../utils/song_menu_actions.dart';
import '../common/floating_toast.dart';
import '../modals/song_info_modal.dart';
import 'now_playing_more_overlay.dart';
import 'repeat_mode_menu.dart';
import 'end_action_glyph.dart';

/// Reihe unterhalb von Titel/Interpret: links geclustert Herz, Info,
/// Playlist+, "..."; rechts Wiederholung (öffnet Musicolet-artiges
/// Wiederholungs-Menü) und Zufallswiedergabe-Umschalter.
class NowPlayingBottomActions extends StatelessWidget {
  final Song? song;
  final VoidCallback onShowLyrics;

  const NowPlayingBottomActions({
    super.key,
    required this.song,
    required this.onShowLyrics,
  });

  @override
  Widget build(BuildContext context) {
    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);
    final isStarred = song?.starred ?? false;

    return Padding(
      // 5 + 12 (Innenabstand der Symbolknöpfe) = 17 bis zum Bildschirmrand,
      // bündig mit der Fortschrittsleiste.
      padding: const EdgeInsets.symmetric(horizontal: 5.0, vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ActionButton(
                icon: isStarred
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: isStarred
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white70,
                onTap:
                    song == null ? null : () => playerProvider.toggleFavorite(),
              ),
              _ActionButton(
                icon: Icons.info_outline_rounded,
                onTap: song == null
                    ? null
                    : () => SongInfoModal.show(context, song!),
              ),
              _ActionButton(
                icon: Icons.playlist_add_rounded,
                onTap: song == null
                    ? null
                    : () => SongMenuActions.showPlaylistPicker(context, song!),
              ),
              _ActionButton(
                icon: Icons.more_horiz_rounded,
                onTap: song == null
                    ? null
                    : () => NowPlayingMoreOverlay.show(
                          context,
                          song!,
                          onShowLyrics: onShowLyrics,
                        ),
              ),
            ],
          ),
          Consumer<PlayerProvider>(
            builder: (context, provider, _) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Zeigt beide Einstellungen, z. B. "1 | Q".
                  InkResponse(
                    radius: 28,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      RepeatModeMenu.show(context, provider);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 13),
                      child: EndActionSummaryIcon(
                        player: provider,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                  _ActionButton(
                    icon: Icons.shuffle_rounded,
                    // Aus: zwei gerade, parallele Pfeile statt überkreuzter.
                    iconWidget: provider.shuffleEnabled
                        ? null
                        : const _StraightArrowsIcon(color: Colors.white70),
                    color: provider.shuffleEnabled
                        ? Theme.of(context).colorScheme.primary
                        : Colors.white70,
                    onTap: () {
                      final willBeOn = !provider.shuffleEnabled;
                      provider.toggleShuffle();
                      FloatingToast.show(
                        context,
                        willBeOn
                            ? 'Zufallswiedergabe an'
                            : 'Zufallswiedergabe aus',
                      );
                    },
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final Widget? iconWidget;
  final VoidCallback? onTap;
  final Color color;

  const _ActionButton({
    required this.icon,
    this.iconWidget,
    this.onTap,
    this.color = Colors.white70,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: iconWidget ??
          Icon(icon, color: onTap == null ? Colors.white24 : color, size: 24),
      onPressed: onTap == null
          ? null
          : () {
              HapticFeedback.lightImpact();
              onTap!();
            },
    );
  }
}

/// Zwei gerade, parallele Pfeile (Zufallswiedergabe aus).
class _StraightArrowsIcon extends StatelessWidget {
  final Color color;
  const _StraightArrowsIcon({required this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(24, 24),
      painter: _StraightArrowsPainter(color),
    );
  }
}

class _StraightArrowsPainter extends CustomPainter {
  final Color color;
  _StraightArrowsPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Beide Pfeile in EINEM Pfad zeichnen und nur einmal streichen: Bei
    // halbtransparenter Farbe würden sich einzeln gezeichnete Striche an
    // Spitzen und Übergängen doppelt überlagern (heller wirken).
    final path = Path();
    // Abstand der Pfeile = 2 x Flügelhöhe, damit der untere Flügel des oberen
    // und der obere Flügel des unteren Pfeils sich in einem Punkt treffen.
    final cy = size.height / 2;
    for (final y in [cy - 4.5, cy + 4.5]) {
      final left = size.width * 0.12;
      final right = size.width * 0.88;
      path
        ..moveTo(left, y)
        ..lineTo(right, y)
        ..moveTo(right - 4.5, y - 4.5)
        ..lineTo(right, y)
        ..lineTo(right - 4.5, y + 4.5);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_StraightArrowsPainter old) => old.color != color;
}
