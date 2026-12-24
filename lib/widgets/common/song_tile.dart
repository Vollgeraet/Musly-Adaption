import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/song.dart';
import '../../providers/player_provider.dart';
import '../../utils/formatters.dart';
import 'album_artwork.dart';
import 'quick_long_press.dart';
import 'row_ripple.dart';
import 'selection_cover.dart';
import 'song_more_icon.dart';
import 'song_row.dart';
import 'song_selection.dart' show SongSelectionController, selectedRowColor;
import 'animated_equalizer.dart';
import 'queue_source_name.dart';
import '../modals/song_options_modal.dart';

import 'swipeable_song_tile.dart';
import 'package:flutter/cupertino.dart';
import 'package:musly/utils/context_extensions.dart';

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
        final tile = QuickLongPress(
          onLongPress: onLongPress ?? () => sel.startOrToggle(song),
          child: showArtwork
              ? _buildRow(context, sel, isPlaying, selMode, isSel, isDark)
              : Theme(
          data: RowRipple.themeOf(context),
          child: ListTile(
          tileColor: isSel ? selectedRowColor(context) : null,
          dense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          // 1.37.0: Während der Auswahl zeigt jede Zeile ein Kästchen.
          leading: selMode
              ? SelectionCover(
                  coverArt: song.coverArt,
                  selected: isSel,
                  showArtwork: showArtwork)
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
              color: isPlaying
                  ? context.accentColor
                  : (isDark ? Colors.white : Colors.black87),
            ),
          ),
          subtitle: _buildSubtitle(context, isPlaying, isDark),
          // v173: Interpret und Album in eigenen Zeilen.
          isThreeLine: _hasArtist && _hasAlbum,
          titleAlignment: ListTileTitleAlignment.center,
          trailing: trailing ?? _buildTrailing(context),
          onTap: onTap ??
              (sel.active ? () => sel.toggle(song) : () => _playSong(context)),
          ),
          ),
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

  /// 1.37.7: Zeile mit Cover, in der Höhe von [SongRow]. Ohne Cover (im Album)
  /// bleibt es beim ListTile.
  Widget _buildRow(BuildContext context, SongSelectionController sel,
      bool isPlaying, bool selMode, bool isSel, bool isDark) {
    return InkWell(
      splashFactory: RowRipple.factory,
      splashColor: RowRipple.colorOf(context),
      highlightColor: Colors.transparent,
      onTap: onTap ??
          (sel.active ? () => sel.toggle(song) : () => _playSong(context)),
      child: Ink(
        color: isSel ? selectedRowColor(context) : null,
        child: SafeArea(
          top: false,
          bottom: false,
          minimum: const EdgeInsets.only(left: 12, right: 16),
          child: SongRow(
            song: song,
            color: isPlaying
                ? context.accentColor
                : (isDark ? Colors.white : Colors.black87),
            durationColor: isPlaying ? context.accentColor : Colors.grey,
            titleWeight: isPlaying ? FontWeight.w600 : FontWeight.w400,
            // 1.37.0: Während der Auswahl zeigt jede Zeile ein Kästchen.
            cover: (size) => selMode
                ? SelectionCover(
                    coverArt: song.coverArt, selected: isSel, size: size)
                : _buildLeading(context, isPlaying, size: size) ??
                    const SizedBox.shrink(),
            trailing: trailing ??
                IconButton(
                  icon: const SongMoreIcon(size: 24), // v135
                  onPressed: () => _showOptions(context),
                ),
          ),
        ),
      ),
    );
  }

  Widget? _buildLeading(BuildContext context, bool isPlaying,
      {double size = 44}) {
    if (isPlaying) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: AnimatedEqualizer(
            color: context.accentColor,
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
        size: size,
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
  Widget? _buildSubtitle(BuildContext context, bool isPlaying, bool isDark) {
    // v177: Hausschrift, eine Stufe dünner (w400 → w300).
    final style = TextStyle(
      fontFamily: 'MiSans',
      fontFamilyFallback: _miSansFallback,
      fontWeight: FontWeight.w300,
      letterSpacing: 0,
      fontSize: 12,
      // 1.23.15: gleiche Farbe wie der Titel (weiß, laufender Titel im Akzent).
      color: isPlaying
          ? context.accentColor
          : (isDark ? Colors.white : Colors.black87),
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
