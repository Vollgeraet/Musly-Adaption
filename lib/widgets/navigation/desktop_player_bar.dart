import 'package:flutter/material.dart' hide RepeatMode;
import 'package:provider/provider.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'package:musly/models/song.dart';
import 'package:musly/models/radio_station.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/widgets/common/album_artwork.dart';
import 'package:musly/widgets/common/multi_artist_widget.dart';
import 'package:musly/utils/navigation_helper.dart';
import 'package:musly/utils/song_menu_actions.dart';
import 'package:musly/screens/connect/connect_devices_modal.dart';
import 'package:musly/widgets/common/song_more_icon.dart';
import 'package:musly/widgets/modals/song_info_modal.dart';
import 'package:musly/widgets/now_playing/ab_repeat_bar.dart';
import 'package:musly/widgets/now_playing/now_playing_more_overlay.dart';
import 'package:musly/widgets/now_playing/repeat_mode_menu.dart';

class DesktopPlayerBar extends StatefulWidget {
  final GlobalKey<NavigatorState>? navigatorKey;

  const DesktopPlayerBar({super.key, this.navigatorKey});

  @override
  State<DesktopPlayerBar> createState() => _DesktopPlayerBarState();
}

class _DesktopPlayerBarState extends State<DesktopPlayerBar> {
  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, (Song?, RadioStation?, bool)>(
      selector: (_, p) =>
          (p.currentSong, p.currentRadioStation, p.isPlayingRadio),
      builder: (context, data, _) {
        final (currentSong, radioStation, isPlayingRadio) = data;

        if (isPlayingRadio && radioStation != null) {
          return _buildRadioBar(context, radioStation);
        }

        if (currentSong == null) return const SizedBox.shrink();

        // 1.40.1: A-B-Wiederholung wie im Player am Handy.
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Selector<PlayerProvider, (bool, Duration?, Duration?)>(
              selector: (_, p) => (p.abVisible, p.abA, p.abB),
              builder: (context, ab, _) => ab.$1
                  ? AbRepeatBar(provider: context.read<PlayerProvider>())
                  : const SizedBox.shrink(),
            ),
            _buildSongBar(context, currentSong),
          ],
        );
      },
    );
  }

  Widget _buildRadioBar(BuildContext context, RadioStation station) {
    return Container(
      height: 90,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        color: Color(0xFF181818),
        border: Border(top: BorderSide(color: Color(0xFF282828), width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF1565C0), Color(0xFF42A5F5)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: const Icon(
                    Icons.radio_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        station.name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFA243C),
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFFA243C)
                                      .withValues(alpha: 0.5),
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'LIVE',
                            style: TextStyle(
                              color: Color(0xFFB3B3B3),
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: Selector<PlayerProvider, bool>(
              selector: (_, p) => p.isPlaying,
              builder: (context, isPlaying, _) {
                final provider = context.read<PlayerProvider>();
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _PlayPauseCircle(
                      isPlaying: isPlaying,
                      onTap: provider.togglePlayPause,
                    ),
                    const SizedBox(width: 16),
                    IconButton(
                      icon: const Icon(
                        Icons.stop_rounded,
                        size: 22,
                        color: Color(0xFFB3B3B3),
                      ),
                      onPressed: provider.stop,
                      tooltip: 'Stop',
                    ),
                  ],
                );
              },
            ),
          ),
          Expanded(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: const [_VolumeControl()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSongBar(BuildContext context, Song currentSong) {
    return Container(
      height: 90,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        color: Color(0xFF181818),
        border: Border(top: BorderSide(color: Color(0xFF282828), width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Row(
              children: [
                AlbumArtwork(
                  coverArt: currentSong.coverArt,
                  size: 56,
                  borderRadius: 8,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        currentSong.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      if (currentSong.artist != null ||
                          currentSong.artistParticipants != null)
                        MultiArtistWidget(
                          artists: currentSong.artistParticipants,
                          artistFallback: currentSong.artist,
                          artistIdFallback: currentSong.artistId,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFB3B3B3),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Selector<PlayerProvider, bool>(
                  selector: (_, p) => p.currentSong?.starred == true,
                  builder: (context, isStarred, _) {
                    final l10n = AppLocalizations.of(context)!;
                    return _BarButton(
                      icon: isStarred
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      active: isStarred,
                      tooltip: isStarred
                          ? l10n.removeFromFavorites
                          : l10n.addToFavorites,
                      onTap: context.read<PlayerProvider>().toggleFavorite,
                    );
                  },
                ),
                _BarButton(
                  icon: Icons.playlist_add_rounded,
                  tooltip: 'Zu Wiedergabelisten hinzufügen',
                  onTap: () =>
                      SongMenuActions.showPlaylistPicker(context, currentSong),
                ),
                _BarButton(
                  iconWidget: const SongMoreIcon(
                    size: 18,
                    color: _BarButton.grey,
                  ),
                  tooltip: 'Mehr',
                  onTap: () => NowPlayingMoreOverlay.show(
                    context,
                    currentSong,
                    onShowLyrics: () {
                      if (!NavigationHelper.isDesktopLyricsOpen.value) {
                        NavigationHelper.toggleDesktopLyrics();
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 5,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                _PlayerControls(),
                SizedBox(height: 6),
                _ProgressBar(),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  _BarButton(
                    icon: Icons.info_outline_rounded,
                    tooltip: 'Titelinfo',
                    onTap: () => SongInfoModal.show(context, currentSong),
                  ),
                  const SizedBox(width: 4),
                  ValueListenableBuilder<bool>(
                    valueListenable: NavigationHelper.isDesktopLyricsOpen,
                    builder: (context, isOpen, _) => _BarButton(
                      icon: Icons.mic_rounded,
                      active: isOpen,
                      tooltip: AppLocalizations.of(context)!.lyrics,
                      onTap: NavigationHelper.toggleDesktopLyrics,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ValueListenableBuilder<bool>(
                    valueListenable: NavigationHelper.isDesktopQueueOpen,
                    builder: (context, isOpen, _) => _BarButton(
                      icon: Icons.queue_music_rounded,
                      active: isOpen,
                      tooltip: AppLocalizations.of(context)!.queue,
                      onTap: NavigationHelper.toggleDesktopQueue,
                    ),
                  ),
                  const SizedBox(width: 4),
                  _BarButton(
                    icon: Icons.devices_other_rounded,
                    tooltip: AppLocalizations.of(context)!.connectToDevice,
                    onTap: () => ConnectDevicesModal.show(context),
                  ),
                  const SizedBox(width: 8),
                  const _VolumeControl(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Kleiner Symbolknopf in der Player-Leiste.
class _BarButton extends StatelessWidget {
  static const grey = Color(0xFF9CA3AF);

  final IconData? icon;
  final Widget? iconWidget;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;

  const _BarButton({
    this.icon,
    this.iconWidget,
    this.active = false,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon:
          iconWidget ??
          Icon(icon, size: 18, color: active ? const Color(0xFFFA243C) : grey),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(),
      hoverColor: Colors.white.withValues(alpha: 0.1),
      onPressed: onTap,
    );
  }
}

class _PlayPauseCircle extends StatefulWidget {
  final bool isPlaying;
  final VoidCallback onTap;

  const _PlayPauseCircle({required this.isPlaying, required this.onTap});

  @override
  State<_PlayPauseCircle> createState() => _PlayPauseCircleState();
}

class _PlayPauseCircleState extends State<_PlayPauseCircle> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _isHovered ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 150),
          child: Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Icon(
              widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 20,
              color: Colors.black,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerControls extends StatelessWidget {
  const _PlayerControls();

  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, (bool, bool, bool, bool, RepeatMode)>(
      selector: (_, p) => (
        p.isPlaying,
        p.shuffleEnabled,
        p.hasPrevious,
        p.hasNext,
        p.repeatMode,
      ),
      builder: (context, data, _) {
        final (isPlaying, shuffleEnabled, hasPrevious, hasNext, repeatMode) =
            data;
        final provider = context.read<PlayerProvider>();

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              icon: Icon(
                Icons.shuffle_rounded,
                size: 18,
                color: shuffleEnabled
                    ? const Color(0xFFFA243C)
                    : const Color(0xFFB3B3B3),
              ),
              onPressed: provider.toggleShuffle,
              tooltip: AppLocalizations.of(context)!.enableShuffle,
              hoverColor: Colors.white.withValues(alpha: 0.1),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(
                Icons.skip_previous_rounded,
                size: 22,
                color: hasPrevious
                    ? Colors.white.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.2),
              ),
              onPressed: hasPrevious ? provider.skipPrevious : null,
              hoverColor: Colors.white.withValues(alpha: 0.1),
            ),
            const SizedBox(width: 12),
            _PlayPauseCircle(
              isPlaying: isPlaying,
              onTap: provider.togglePlayPause,
            ),
            const SizedBox(width: 12),
            IconButton(
              icon: Icon(
                Icons.skip_next_rounded,
                size: 22,
                color: hasNext
                    ? Colors.white.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.2),
              ),
              onPressed: hasNext ? provider.skipNext : null,
              hoverColor: Colors.white.withValues(alpha: 0.1),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              // 1.40.1: das ausführliche Wiederholungs-Menü vom Handy
              onSecondaryTap: () => RepeatModeMenu.show(context, provider),
              child: IconButton(
                icon: Icon(
                  repeatMode == RepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  size: 18,
                  color: repeatMode != RepeatMode.off
                      ? const Color(0xFFFA243C)
                      : const Color(0xFFB3B3B3),
                ),
                onPressed: provider.toggleRepeat,
                tooltip:
                    '${AppLocalizations.of(context)!.enableRepeat}\n'
                    'Rechtsklick: mehr Optionen',
                hoverColor: Colors.white.withValues(alpha: 0.1),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProgressBar extends StatefulWidget {
  const _ProgressBar();

  @override
  State<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends State<_ProgressBar> {
  /// Stelle in ms, solange am Regler gezogen wird.
  double? _drag;

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    return '${duration.inMinutes}:$twoDigitSeconds';
  }

  @override
  Widget build(BuildContext context) {
    const timeStyle = TextStyle(
      fontSize: 11,
      color: Color(0xFFB3B3B3),
      fontFamily: 'Inter',
    );

    final provider = context.read<PlayerProvider>();
    final stream = provider.positionStream;

    // 1.40.1: Der Provider meldet nicht jede Sekunde eine Änderung, deshalb
    // blieb die Leiste stehen. Die Position kommt aus ihrem eigenen Stream.
    return Selector<PlayerProvider, (Duration, Duration)>(
      selector: (_, p) => (p.position, p.duration),
      builder: (context, data, _) => StreamBuilder<Duration>(
        stream: stream,
        builder: (context, _) {
          final duration = provider.duration;
          final max = duration.inMilliseconds.toDouble();
          final value = (_drag ?? provider.position.inMilliseconds.toDouble())
              .clamp(0.0, max);
          final position = Duration(milliseconds: value.round());

          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Row(
              children: [
                SizedBox(
                  width: 36,
                  child: Text(
                    _formatDuration(position),
                    style: timeStyle,
                    textAlign: TextAlign.right,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 16,
                    child: SliderTheme(
                      data: SliderThemeData(
                        trackHeight: 3.5,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 12,
                        ),
                        activeTrackColor: Colors.white,
                        inactiveTrackColor: const Color(0xFF4A4A4A),
                        thumbColor: Colors.white,
                        overlayColor: Colors.white.withValues(alpha: 0.15),
                      ),
                      child: Slider(
                        value: value,
                        min: 0.0,
                        max: max,
                        onChanged: (v) => setState(() => _drag = v),
                        // Erst beim Loslassen springen
                        onChangeEnd: (v) {
                          provider.seek(Duration(milliseconds: v.round()));
                          setState(() => _drag = null);
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 36,
                  child: Text(
                    _formatDuration(duration),
                    style: timeStyle,
                    textAlign: TextAlign.left,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _VolumeControl extends StatelessWidget {
  const _VolumeControl();

  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, double>(
      selector: (_, p) => p.volume,
      builder: (context, volume, _) {
        final isMuted = volume == 0;
        final provider = context.read<PlayerProvider>();

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                isMuted
                    ? Icons.volume_off_rounded
                    : volume < 0.5
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded,
                size: 18,
                color: const Color(0xFF6B7280),
              ),
              onPressed: provider.toggleMute,
              tooltip: isMuted ? 'Unmute' : 'Mute',
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(),
              hoverColor: Colors.white.withValues(alpha: 0.1),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 100,
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3.5,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 4.5,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 10,
                  ),
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: const Color(0xFF4A4A4A),
                  thumbColor: Colors.white,
                  overlayColor: Colors.white.withValues(alpha: 0.15),
                ),
                child: Slider(
                  value: volume,
                  onChanged: (value) => provider.setVolume(value),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
