import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/song.dart';
import '../../providers/player_provider.dart';
import '../../utils/formatters.dart';
import '../../theme/app_theme.dart';
import 'album_artwork.dart';
import 'song_more_icon.dart';
import 'song_selection.dart' show kSelectedRowColor, SongSelectionController;
import 'animated_equalizer.dart';
import 'queue_source_name.dart';
import '../modals/song_options_modal.dart';

import 'swipeable_song_tile.dart';
import 'package:flutter/cupertino.dart';

const _miSansFallback = ['MiSans VF', 'mipro', 'miui', 'sans-serif'];

class SongTile extends StatelessWidget {
  final Song song;
  final List<Song>? playlist;
  final int? index;
  final bool showArtwork;
  final bool showArtist;
  final bool showAlbum;
  final bool showDuration;
  final bool showTrackNumber;
  final bool enableSwipeToQueue;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  /// v159: Mehrfachauswahl – null = keine Auswahl aktiv, sonst ob dieser
  /// Titel ausgewählt ist (Zeile rot hinterlegt, Haken auf dem Cover).
  final bool? selected;

  const SongTile({
    super.key,
    required this.song,
    this.playlist,
    this.index,
    this.showArtwork = true,
    this.showArtist = true,
    this.showAlbum = true, // v173: Titel, Interpret, Album
    this.showDuration = false,
    this.showTrackNumber = false,
    this.enableSwipeToQueue = true,
    this.onTap,
    this.onLongPress,
    this.trailing,
    this.selected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final sel = SongSelectionController.instance;
    return AnimatedBuilder(
      animation: sel,
      builder: (context, _) => Consumer<PlayerProvider>(
      builder: (context, playerProvider, child) {
        final isPlaying = playerProvider.currentSong?.id == song.id;
        // v160: globale Mehrfachauswahl (gedrückt halten).
        final selMode = selected != null || sel.active;
        final isSel = selected ?? sel.isSelected(song.id);
        final tile = ListTile(
          tileColor: isSel ? kSelectedRowColor : null,
          dense: true,
          // 1.23.10: nur 2 px Abstand zwischen den Songzeilen (je 1 px oben
          // und unten); keine Mindesthöhe und kein Mindest-Innenabstand
          // mehr, die Zeile ist so hoch wie Cover bzw. Text.
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 1),
          minVerticalPadding: 0,
          minTileHeight: 0,
          // v178: 10 px zwischen Cover und Text.
          horizontalTitleGap: showArtwork ? 10 : null,
          leading: isSel
              ? _buildSelectedLeading()
              : _buildLeading(context, isPlaying),
          title: Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // v177: Hausschrift, eine Stufe dünner (w500 → w400, fett → w600).
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: 'MiSans',
              fontFamilyFallback: _miSansFallback,
              letterSpacing: 0,
              fontWeight: isPlaying ? FontWeight.w600 : FontWeight.w400,
              // v131: gleiches Rot wie Tab-Markierung/Überschriften.
              color: isPlaying
                  ? AppTheme.musicoletRed
                  : (isDark ? Colors.white : Colors.black87),
            ),
          ),
          subtitle: _buildSubtitle(context),
          // v173: Interpret und Album in eigenen Zeilen.
          isThreeLine: _hasArtist && _hasAlbum,
          titleAlignment: ListTileTitleAlignment.center,
          trailing: trailing ?? _buildTrailing(context),
          onTap: onTap ??
              (sel.active ? () => sel.toggle(song) : () => _playSong(context)),
          onLongPress: onLongPress ?? () => sel.startOrToggle(song),
        );

        if (!enableSwipeToQueue || selMode) return tile;

        return SwipeableSongTile(
          onSwipeToQueue: () {
            playerProvider.addToQueue(song);
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Row(
                  children: [
                    const Icon(CupertinoIcons.text_badge_plus,
                        color: Colors.white, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '"${song.title}" added to queue',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                duration: const Duration(seconds: 2),
                behavior: SnackBarBehavior.floating,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6)),
              ),
            );
          },
          child: tile,
        );
      },
      ),
    );
  }

  /// v159: Cover abgedunkelt mit weißem Haken.
  Widget _buildSelectedLeading() {
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showArtwork)
            AlbumArtwork(coverArt: song.coverArt, size: 44, borderRadius: 0),
          const ColoredBox(color: Colors.black54),
          const Center(
            child: Icon(Icons.check_box_rounded, color: Colors.white, size: 28),
          ),
        ],
      ),
    );
  }

  Widget? _buildLeading(BuildContext context, bool isPlaying) {
    if (isPlaying) {
      return SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: AnimatedEqualizer(
            color: AppTheme.musicoletRed, // v131
            isPlaying: true,
          ),
        ),
      );
    }

    if (showTrackNumber && song.track != null) {
      return SizedBox(
        width: 32,
        height: 44,
        child: Center(
          child: Text(
            '${song.track}',
            style: const TextStyle(color: Colors.grey, fontSize: 14),
          ),
        ),
      );
    }

    if (showArtwork) {
      return AlbumArtwork(
        coverArt: song.coverArt,
        size: 44,
        borderRadius: 6,
      );
    }

    return null;
  }

  bool get _hasArtist =>
      showArtist && song.artist != null && song.artist!.isNotEmpty;
  bool get _hasAlbum =>
      showAlbum && song.album != null && song.album!.isNotEmpty;

  /// v173: Interpret und darunter das Album (je eine Zeile).
  Widget? _buildSubtitle(BuildContext context) {
    // v177: Hausschrift, eine Stufe dünner (w400 → w300).
    const style = TextStyle(
      fontFamily: 'MiSans',
      fontFamilyFallback: _miSansFallback,
      fontWeight: FontWeight.w300,
      letterSpacing: 0,
      fontSize: 12,
      color: Colors.grey,
    );
    final lines = <String>[
      if (_hasArtist) song.artist!,
      if (_hasAlbum) song.album!,
    ];
    if (lines.isEmpty) return null;
    if (lines.length == 1) {
      return Text(lines.first,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in lines)
          Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
      ],
    );
  }

  Widget _buildTrailing(BuildContext context) {
    if (showDuration && song.duration != null && song.duration! > 0) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            FormatUtils.formatSeconds(song.duration),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const SongMoreIcon(size: 24), // v135
            onPressed: () => _showOptions(context),
          ),
        ],
      );
    }

    return IconButton(
      icon: const SongMoreIcon(size: 24), // v135
      onPressed: () => _showOptions(context),
    );
  }

  void _playSong(BuildContext context) {
    HapticFeedback.selectionClick();
    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);
    playerProvider.playSong(song,
        playlist: playlist,
        startIndex: index,
        queueName: QueueSourceName.read(context)); // v182
  }

  void _showOptions(BuildContext context) {
    SongOptionsModal.show(context, song);
  }
}
