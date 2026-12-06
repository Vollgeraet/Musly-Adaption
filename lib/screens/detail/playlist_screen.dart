import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';
import 'package:musly/models/models.dart';
import 'package:musly/providers/providers.dart';
import 'package:musly/services/subsonic_service.dart';
import 'package:musly/services/offline_service.dart';
import 'package:musly/services/favorite_playlists_service.dart';
import 'package:musly/services/playlist_cover_service.dart';
import 'package:musly/providers/library_provider.dart';
import 'package:musly/services/recommendation_service.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:musly/widgets/widgets.dart';
import 'package:musly/widgets/common/song_list_header.dart';
import 'package:musly/widgets/common/floating_panel.dart';
import 'package:musly/utils/song_sorting.dart';
import 'package:musly/utils/song_menu_actions.dart';
import 'package:musly/screens/media/tag_editor_screen.dart';
import 'package:musly/widgets/modals/playlist_picker_dialog.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'package:musly/utils/screen_helper.dart';

class PlaylistScreen extends StatefulWidget {
  final String playlistId;
  final String? playlistName;

  const PlaylistScreen({
    super.key,
    required this.playlistId,
    this.playlistName,
  });

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  Playlist? _playlist;
  bool _isLoading = true;
  bool _isSelecting = false;
  bool _isReordering = false;
  String _searchQuery = '';
  SongSortOption _currentSort = SongSortOption.titleAsc;
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _selectedIndices = {};

  bool _allDownloaded = false;
  bool _isQueued = false;

  @override
  void initState() {
    super.initState();
    _loadPlaylist();
    OfflineService().downloadedPlaylistIds.addListener(_updateDownloadState);
    OfflineService().queuedPlaylistIds.addListener(_updateDownloadState);
  }

  @override
  void dispose() {
    OfflineService().downloadedPlaylistIds.removeListener(_updateDownloadState);
    OfflineService().queuedPlaylistIds.removeListener(_updateDownloadState);
    _searchController.dispose();
    super.dispose();
  }

  void _updateDownloadState() {
    if (!mounted) return;
    final offline = OfflineService();
    final allDown =
        offline.downloadedPlaylistIds.value.contains(widget.playlistId);
    final queued = offline.queuedPlaylistIds.value.contains(widget.playlistId);
    if (allDown != _allDownloaded || queued != _isQueued) {
      setState(() {
        _allDownloaded = allDown;
        _isQueued = queued;
      });
    }
  }

  Future<void> _loadPlaylist() async {
    final libraryProvider = Provider.of<LibraryProvider>(
      context,
      listen: false,
    );
    final subsonicService = Provider.of<SubsonicService>(
      context,
      listen: false,
    );

    try {
      final playlist = await libraryProvider.getPlaylist(widget.playlistId);
      if (mounted) {
        setState(() {
          _playlist = playlist;
          _isLoading = false;
        });
        _updateDownloadState();
      }
      if (playlist.songs != null && playlist.songs!.isNotEmpty) {
        PlaylistCoverService().checkAndGenerateCover(
          playlistId: widget.playlistId,
          songs: playlist.songs!,
          subsonicService: subsonicService,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _playAll({bool shuffle = false}) {
    if (_playlist?.songs == null || _playlist!.songs!.isEmpty) return;

    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);

    var songs = List.from(_playlist!.songs!);
    if (shuffle) {
      songs.shuffle();
    }

    playerProvider.playSong(songs.first, playlist: songs.cast(), startIndex: 0);
  }

  void _playRandomSong(List<Song> songs) {
    if (songs.isEmpty) return;
    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);
    final index = DateTime.now().millisecondsSinceEpoch % songs.length;
    final song = songs[index];
    playerProvider.playSong(song, playlist: songs, startIndex: index);
  }

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value.trim().toLowerCase());
  }

  // ---------------------------------------------------------------------
  // v131: Einstellungen einer Wiedergabeliste als Popup (ca. 80 % hoch).
  // ---------------------------------------------------------------------

  // v134: Symbole im Einstellungs-Popup weiß statt rot.
  // v135: genau die Farbe des Menütexts (ListTile-Titel = onSurface).
  Color get _menuIconColor => Theme.of(context).colorScheme.onSurface;

  Color _menuColor(bool isDark) =>
      isDark ? const Color(0xFF333333) : Colors.white;

  /// Durchgehende 1,5 px Linie – gleiches Grau wie die Linie über der
  /// Suchleiste.
  // v136: 2 px dick, links/rechts 5 px Platz.
  Widget _menuThickDivider(bool isDark) => Container(
        height: 2.0,
        margin: const EdgeInsets.fromLTRB(5, 6, 5, 6),
        color: isDark ? Colors.white24 : Colors.black26,
      );

  /// Dünne 0,4 px Linie, beginnt dort, wo die Symbole der Optionen beginnen.
  // v136: 1,2 px dick (3×), rechts so viel Platz wie links.
  Widget _menuThinDivider(bool isDark) => Container(
        height: 1.2,
        margin: const EdgeInsets.fromLTRB(
            _PlMenuRow.sidePadding, 6, _PlMenuRow.sidePadding, 6),
        color: isDark ? Colors.white24 : Colors.black26,
      );

  void _showPlaylistMoreMenu(BuildContext context, List<Song> displaySongs) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);
    final songs = displaySongs;
    final hasSongs = songs.isNotEmpty;
    final isOffline = Provider.of<AuthProvider>(context, listen: false).state ==
        AuthState.offlineMode;

    // v136: oben und unten je 10 px weniger als 90 %.
    final screenH = MediaQuery.sizeOf(context).height;
    final edge = 0.05 + 10 / screenH;
    final name = _playlist?.name ?? widget.playlistName ?? '';
    showFloatingPanel(
      context,
      alignment: Alignment.center,
      topMargin: edge,
      bottomMargin: edge,
      builder: (sheetContext) {
        final h = MediaQuery.sizeOf(sheetContext).height;
        void close() => Navigator.pop(sheetContext);
        return Container(
          height: h * (1 - 2 * edge),
          color: _menuColor(isDark),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // v136: Name der Wiedergabeliste; Abstand zur ersten
                // Option = Zeilenabstand der Optionen.
                Padding(
                  padding: const EdgeInsets.fromLTRB(_PlMenuRow.sidePadding,
                      _PlMenuRow.vPad, _PlMenuRow.sidePadding, _PlMenuRow.vPad),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _PlMenuRow.textStyle.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                      color: _menuIconColor,
                    ),
                  ),
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.file_download_outlined,
                  title: 'Exportieren als M3U-Datei',
                  enabled: hasSongs,
                  onTap: () {
                    close();
                    _exportM3u(context, songs);
                  },
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.drive_file_rename_outline_rounded,
                  title: 'Wiedergabeliste umbenennen',
                  onTap: () {
                    close();
                    _renamePlaylist(context);
                  },
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.delete_outline_rounded,
                  title: 'Wiedergabeliste löschen',
                  onTap: () {
                    close();
                    _deletePlaylist(context);
                  },
                ),
                // v137: Download der Wiedergabeliste (vorher Wolke oben).
                if (!isOffline)
                  _PlMenuRow(
                    iconColor: _menuIconColor,
                    icon: _allDownloaded
                        ? Icons.cloud_done_outlined
                        : _isQueued
                            ? Icons.cloud_off_outlined
                            : Icons.cloud_download_outlined,
                    title: _allDownloaded
                        ? 'Downloads entfernen'
                        : _isQueued
                            ? 'Download abbrechen'
                            : 'Wiedergabeliste herunterladen',
                    enabled: hasSongs,
                    onTap: () {
                      close();
                      if (_allDownloaded) {
                        _removeDownloads();
                      } else if (_isQueued) {
                        _cancelDownload();
                      } else {
                        _downloadPlaylist();
                      }
                    },
                  ),
                _menuThickDivider(isDark),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.shuffle_on_rounded,
                  title: 'Erweitertes Mischen',
                  enabled: hasSongs,
                  onTap: () {
                    // Einstellungen schließen, dann das Misch-Fenster. Zurück
                    // führt so direkt zur Wiedergabeliste.
                    close();
                    _showAdvancedShuffle(context, songs);
                  },
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.play_arrow_rounded,
                  title: 'Abspielen',
                  enabled: hasSongs,
                  onTap: () {
                    close();
                    _playAll(shuffle: false);
                  },
                ),
                _menuThinDivider(isDark),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.skip_next_sharp, // v136: wie „Nächster“ im Player
                  title: 'Nach dem aktuellen Titel spielen',
                  enabled: hasSongs,
                  onTap: () async {
                    close();
                    for (final s in songs.reversed) {
                      await playerProvider.addToQueueNext(s);
                    }
                  },
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.queue_music_rounded,
                  title: 'Zur Warteschlange hinzufügen',
                  enabled: hasSongs,
                  onTap: () {
                    close();
                    playerProvider.addAllToQueue(songs);
                  },
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.playlist_add_rounded, // v136: Listen + Plus
                  title: 'Zu Wiedergabelisten hinzufügen',
                  enabled: hasSongs,
                  onTap: () {
                    close();
                    // v132: gleiche Ansicht wie im Player (hinzufügen /
                    // entfernen), aber für alle Titel dieser Liste.
                    PlaylistPickerDialog.showMany(
                      context,
                      songs,
                      title: '${_playlist?.name ?? widget.playlistName ?? ''}'
                          ' (${songs.length} Titel)',
                      excludePlaylistId: widget.playlistId,
                    );
                  },
                ),
                _menuThinDivider(isDark),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.edit, // v135: Stift
                  title: 'Tags bearbeiten',
                  enabled: hasSongs,
                  onTap: () {
                    close();
                    _editTagsOfAll(context, songs);
                  },
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.speed_rounded,
                  title: 'Wiedergabegeschwindigkeit und Tonhöhe',
                  onTap: () {
                    close();
                    SongMenuActions.showSpeedPitchDialog(
                        context, playerProvider);
                  },
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  icon: Icons.share_rounded,
                  title: 'Teilen',
                  enabled: false,
                ),
                _PlMenuRow(
                  iconColor: _menuIconColor,
                  iconWidget: _SelectMultipleIcon(color: _menuIconColor),
                  title: 'Wählen Sie mehrere aus',
                  enabled: hasSongs,
                  onTap: () {
                    close();
                    _toggleSelectMode();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Erweitertes Mischen: Gruppen (Alben, Interpreten, …) in zufälliger
  /// Reihenfolge, innerhalb einer Gruppe in Listenreihenfolge.
  void _showAdvancedShuffle(BuildContext context, List<Song> songs) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    String folderOf(Song s) {
      final p = s.path ?? '';
      final i = p.lastIndexOf('/');
      return i > 0 ? p.substring(0, i) : '';
    }

    showFloatingPanel(
      context,
      alignment: Alignment.center,
      builder: (panelContext) {
        // v135: nur Text, keine Symbole.
        Widget option(IconData icon, String title,
            String? Function(Song)? key) {
          final enabled = key != null;
          return _PlMenuRow(
            iconColor: _menuIconColor,
            title: title,
            enabled: enabled,
            onTap: !enabled
                ? null
                : () {
                    Navigator.pop(panelContext);
                    _playGroupedShuffle(songs, key);
                  },
          );
        }

        return Container(
          color: _menuColor(isDark),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              option(Icons.album_outlined, 'Alben mischen', (s) => s.album),
              option(Icons.person_outline_rounded, 'Künstler mischen',
                  (s) => s.artist),
              // Album-Künstler und Komponist liefert der Server Musly
              // derzeit nicht – daher ausgegraut.
              option(Icons.people_outline_rounded, 'Alben-Künstler mischen',
                  null),
              option(Icons.piano_outlined, 'Komponisten mischen', null),
              option(Icons.category_outlined, 'Genres mischen',
                  (s) => s.genre),
              option(Icons.folder_outlined, 'Ordner mischen', folderOf),
            ],
          ),
        );
      },
    );
  }

  void _playGroupedShuffle(List<Song> songs, String? Function(Song) key) {
    if (songs.isEmpty) return;
    final groups = <String, List<Song>>{};
    for (final s in songs) {
      groups.putIfAbsent((key(s) ?? '').toLowerCase(), () => []).add(s);
    }
    final order = groups.keys.toList()..shuffle();
    final result = [for (final k in order) ...groups[k]!];
    Provider.of<PlayerProvider>(context, listen: false)
        .playSong(result.first, playlist: result, startIndex: 0);
  }

  Future<void> _exportM3u(BuildContext context, List<Song> songs) async {
    final messenger = ScaffoldMessenger.of(context);
    final name = _playlist?.name ?? widget.playlistName ?? 'Wiedergabeliste';
    final dir = await FilePicker.getDirectoryPath(
        dialogTitle: 'Speicherort für die M3U-Datei');
    if (dir == null) return;
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final buf = StringBuffer('#EXTM3U\n');
    for (final s in songs) {
      final who = (s.artist ?? '').isNotEmpty ? '${s.artist} - ' : '';
      buf.writeln('#EXTINF:${s.duration ?? -1},$who${s.title}');
      buf.writeln((s.path ?? '').isNotEmpty ? s.path : s.title);
    }
    try {
      final file = File('$dir${Platform.pathSeparator}$safe.m3u');
      await file.writeAsString(buf.toString());
      messenger.showSnackBar(
          SnackBar(content: Text('Gespeichert: ${file.path}')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Export fehlgeschlagen: '
              '${e.toString().replaceFirst('Exception: ', '')}')));
    }
  }

  Future<void> _renamePlaylist(BuildContext context) async {
    final current = _playlist?.name ?? widget.playlistName ?? '';
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => _RenamePlaylistDialog(initial: current),
    );
    if (newName == null || newName.trim().isEmpty || newName == current) {
      return;
    }
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    try {
      await subsonic.updatePlaylist(
          playlistId: widget.playlistId, name: newName.trim());
      await library.loadPlaylists();
      await _loadPlaylist();
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Umbenennen fehlgeschlagen: $e')));
    }
  }

  Future<void> _deletePlaylist(BuildContext context) async {
    final name = _playlist?.name ?? widget.playlistName ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Wiedergabeliste löschen'),
        content: Text('„$name“ wirklich löschen? Die Songs selbst bleiben '
            'erhalten.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('ABBRECHEN')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('LÖSCHEN')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    try {
      await library.deletePlaylist(widget.playlistId);
      navigator.pop();
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Löschen fehlgeschlagen: $e')));
    }
  }

  /// Tags aller Songs bearbeiten – vorher warnen.
  Future<void> _editTagsOfAll(BuildContext context, List<Song> songs) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tags aller Titel bearbeiten'),
        content: Text(
            'Die folgenden Änderungen wirken sich auf alle ${songs.length} '
            'Titel dieser Wiedergabeliste aus. Felder, die du nicht '
            'änderst, bleiben bei jedem Titel unverändert.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('ABBRECHEN')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('FORTFAHREN')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) =>
            TagEditorScreen(song: songs.first, batchSongs: List.of(songs)),
      ),
    );
  }

  Future<void> _removeSongFromPlaylist(int index) async {
    final subsonicService = Provider.of<SubsonicService>(
      context,
      listen: false,
    );
    try {
      final updatedSongs = List<Song>.from(_playlist!.songs!)..removeAt(index);
      await subsonicService.updatePlaylist(
        playlistId: widget.playlistId,
        songIndexesToRemove: [index],
      );
      setState(() {
        _playlist = _playlist!.copyWith(
          songCount: updatedSongs.length,
          songs: updatedSongs,
        );
      });
      PlaylistCoverService().checkAndGenerateCover(
        playlistId: widget.playlistId,
        songs: updatedSongs,
        subsonicService: subsonicService,
      );
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.songRemovedFromPlaylist),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.errorRemovingSong(e.toString())),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  void _toggleSelectMode() {
    setState(() {
      _isSelecting = !_isSelecting;
      _isReordering = false;
      _selectedIndices.clear();
    });
  }

  void _toggleReorderMode() {
    setState(() {
      _isReordering = !_isReordering;
      _isSelecting = false;
      _selectedIndices.clear();
    });
  }

  Future<void> _onSongReorderedItem(int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex) return;

    final subsonicService = Provider.of<SubsonicService>(
      context,
      listen: false,
    );

    final updatedSongs = List<Song>.from(_playlist!.songs!);
    final song = updatedSongs.removeAt(oldIndex);
    updatedSongs.insert(newIndex, song);

    setState(() {
      _playlist = _playlist!.copyWith(songs: updatedSongs);
    });

    PlaylistCoverService().checkAndGenerateCover(
      playlistId: widget.playlistId,
      songs: updatedSongs,
      subsonicService: subsonicService,
    );

    try {
      await subsonicService.updatePlaylist(
        playlistId: widget.playlistId,
        songIndexesToRemove: [oldIndex],
        songIdsToAdd: [
          _playlist!.songs![newIndex].id,
        ],
      );
    } catch (e) {
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.errorReorderingSong(e.toString())),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      _loadPlaylist();
    }
  }

  void _toggleSelection(int index) {
    setState(() {
      if (_selectedIndices.contains(index)) {
        _selectedIndices.remove(index);
      } else {
        _selectedIndices.add(index);
      }
    });
  }

  void _toggleSelectAll() {
    final songCount = _playlist?.songs?.length ?? 0;
    setState(() {
      if (_selectedIndices.length == songCount) {
        _selectedIndices.clear();
      } else {
        _selectedIndices.addAll(List.generate(songCount, (i) => i));
      }
    });
  }

  Future<void> _removeSelected() async {
    if (_selectedIndices.isEmpty) return;
    final count = _selectedIndices.length;
    final l10n = AppLocalizations.of(context)!;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.removeSongsTitle),
        content: Text(
          l10n.removePlaylistSongsConfirm(count, _playlist!.name),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.remove, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final sortedIndices = List<int>.from(_selectedIndices)
      ..sort((a, b) => b.compareTo(a));

    final subsonicService = Provider.of<SubsonicService>(
      context,
      listen: false,
    );
    final updatedSongs = List<Song>.from(_playlist!.songs!);
    for (final index in sortedIndices) {
      if (index < updatedSongs.length) {
        updatedSongs.removeAt(index);
      }
    }

    try {
      await subsonicService.updatePlaylist(
        playlistId: widget.playlistId,
        songIndexesToRemove: sortedIndices,
      );

      setState(() {
        _playlist = _playlist!.copyWith(
          songs: updatedSongs,
        );
        _selectedIndices.clear();
        _isSelecting = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n.removedSongsFromPlaylist(count),
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.errorRemovingSong(e.toString())),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _toggleFavorite() async {
    if (_playlist == null) return;
    await FavoritePlaylistsService().toggleFavorite(widget.playlistId);
    if (mounted) {
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            FavoritePlaylistsService().isFavorite(widget.playlistId)
                ? l10n.addedToFavorites
                : l10n.removedFromFavorites,
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _downloadPlaylist() async {
    final songs = _playlist?.songs;
    if (songs == null || songs.isEmpty) return;
    final offlineService = OfflineService();
    final subsonicService =
        Provider.of<SubsonicService>(context, listen: false);
    await offlineService.initialize();
    offlineService.queuePlaylistDownload(
        widget.playlistId, songs, subsonicService);
    if (mounted) {
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.queuedSongsForDownload(songs.length)),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _cancelDownload() async {
    await OfflineService().cancelPlaylistDownload(widget.playlistId);
  }

  Future<void> _removeDownloads() async {
    final songs = _playlist?.songs ?? [];
    if (songs.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.removeDownloadsTitle),
        content: Text(
            l10n.removePlaylistDownloadsConfirm(songs.length, _playlist!.name)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel)),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.remove, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await OfflineService().cancelPlaylistDownload(widget.playlistId);
      await OfflineService().deletePlaylistDownloads(songs);
    }
  }

  Widget _buildDownloadButton(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (_allDownloaded) {
      return IconButton(
        tooltip: l10n.downloadedTapToRemove,
        onPressed: _removeDownloads,
        icon: const Icon(Icons.cloud_done, color: Colors.green),
      );
    }
    if (_isQueued) {
      return IconButton(
        tooltip: l10n.downloadingTapToCancel,
        onPressed: _cancelDownload,
        icon: const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return IconButton(
      tooltip: l10n.downloadPlaylist,
      onPressed: _downloadPlaylist,
      icon: const Icon(CupertinoIcons.cloud_download),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (_isLoading) {
      return Scaffold(
        // v109: Suche läuft im Popup – die Liste muss bei der Tastatur
        // nicht bei jedem Frame neu gelayoutet werden.
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title:
              widget.playlistName != null ? Text(widget.playlistName!) : null,
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_playlist == null) {
      return Scaffold(
        // v109: Suche läuft im Popup – die Liste muss bei der Tastatur
        // nicht bei jedem Frame neu gelayoutet werden.
        resizeToAvoidBottomInset: false,
        appBar: AppBar(),
        body:
            Center(child: Text(AppLocalizations.of(context)!.playlistNotFound)),
      );
    }

    final isOffline = Provider.of<AuthProvider>(context, listen: false).state ==
        AuthState.offlineMode;

    if (_isReordering) {
      return Scaffold(
        // v109: Suche läuft im Popup – die Liste muss bei der Tastatur
        // nicht bei jedem Frame neu gelayoutet werden.
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title: Text(AppLocalizations.of(context)!.reorderSongs),
          leading: IconButton(
            icon: const Icon(CupertinoIcons.xmark),
            onPressed: _toggleReorderMode,
          ),
          actions: [
            IconButton(
              tooltip: AppLocalizations.of(context)!.doneReordering,
              icon: const Icon(CupertinoIcons.checkmark),
              onPressed: _toggleReorderMode,
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  ValueListenableBuilder<Set<String>>(
                    valueListenable: OfflineService().downloadedPlaylistIds,
                    builder: (context, downloaded, _) {
                      final allDownloaded =
                          downloaded.contains(widget.playlistId);
                      return Stack(
                        children: [
                          PlaylistArtwork(
                            playlist: _playlist,
                            songs: _playlist?.songs,
                            size: 150,
                            borderRadius: 12,
                          ),
                          if (allDownloaded)
                            Positioned(
                              bottom: 6,
                              right: 6,
                              child: Container(
                                decoration: const BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.check_circle,
                                  color: Colors.green,
                                  size: 24,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _playlist!.name,
                    style: theme.textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_playlist!.songs?.length ?? 0} songs • ${_playlist!.formattedDuration}',
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _PlayButton(
                          icon: CupertinoIcons.play_fill,
                          label: AppLocalizations.of(context)!.play,
                          onTap: () => _playAll(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _PlayButton(
                          icon: CupertinoIcons.shuffle,
                          label: AppLocalizations.of(context)!.shuffle,
                          onTap: () => _playAll(shuffle: true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ReorderableListView.builder(
                padding: const EdgeInsets.only(bottom: 150),
                itemCount: _playlist!.songs!.length,
                buildDefaultDragHandles: false,
                onReorder: _onSongReorderedItem,
                itemBuilder: (context, index) {
                  final song = _playlist!.songs![index];
                  return ListTile(
                    key: ValueKey('reorder_${song.id}_$index'),
                    leading: ReorderableDragStartListener(
                      index: index,
                      child: Icon(
                        CupertinoIcons.line_horizontal_3,
                        color: isDark
                            ? AppTheme.darkSecondaryText
                            : AppTheme.lightSecondaryText,
                      ),
                    ),
                    title: Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      song.artist ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    final recProfiles =
        Provider.of<RecommendationService>(context, listen: false).profiles;
    context.select<LibraryProvider, int>((l) => l.songsRevision);
    final baseSongs = Provider.of<LibraryProvider>(context, listen: false)
        .withEdits(_playlist!.songs ?? []);
    final searchedSongs = _searchQuery.isEmpty
        ? baseSongs
        : baseSongs
            .where((s) =>
                s.title.toLowerCase().contains(_searchQuery) ||
                (s.artist?.toLowerCase().contains(_searchQuery) ?? false))
            .toList();
    final displaySongs = sortSongs(searchedSongs, _currentSort, recProfiles);
    final totalDuration = Duration(
      seconds: baseSongs.fold<int>(0, (sum, s) => sum + (s.duration ?? 0)),
    );

    return Scaffold(

      // v109: Suche läuft im Popup – die Liste muss bei der Tastatur

      // nicht bei jedem Frame neu gelayoutet werden.

      resizeToAvoidBottomInset: false,
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadPlaylist,
              child: CustomScrollView(
                physics: const ClampingScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: SongListHeader(
                      title: _playlist!.name,
                      songCount: baseSongs.length,
                      totalDuration: totalDuration,
                      onRandom: () => _playRandomSong(displaySongs),
                      onSort: () => showSongSortPanel(
                        context,
                        current: _currentSort,
                        onSelected: (opt) =>
                            setState(() => _currentSort = opt),
                      ),
                      onMore: () =>
                          _showPlaylistMoreMenu(context, displaySongs),
                      extraActions: [
                        // v130: Herz (Favoriten-Playlist) entfernt.
                        // v137: Download ins Einstellungs-Popup verschoben.
                        // v138: "Bearbeiten" (Titel anordnen) neben Zufall.
                        _EditPlaylistButton(
                          onTap: baseSongs.length > 1
                              ? _toggleReorderMode
                              : null,
                        ),
                      ],
                      replacementActionBar: _isSelecting
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                IconButton(
                                  tooltip: _selectedIndices.length ==
                                          baseSongs.length
                                      ? 'Deselect all'
                                      : 'Select all',
                                  icon: Icon(
                                    _selectedIndices.length ==
                                            baseSongs.length
                                        ? CupertinoIcons.checkmark_square
                                        : CupertinoIcons.square,
                                  ),
                                  onPressed: _toggleSelectAll,
                                ),
                                IconButton(
                                  tooltip: AppLocalizations.of(context)!
                                      .removeSelected,
                                  icon: const Icon(CupertinoIcons.trash),
                                  color: _selectedIndices.isNotEmpty
                                      ? Colors.red
                                      : null,
                                  onPressed: _selectedIndices.isNotEmpty
                                      ? _removeSelected
                                      : null,
                                ),
                                TextButton(
                                  onPressed: _toggleSelectMode,
                                  child: Text(
                                      AppLocalizations.of(context)!.done),
                                ),
                              ],
                            )
                          : null,
                    ),
                  ),
                  if (baseSongs.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 60),
                        child: Center(
                          child: Text(
                            'No songs in this playlist',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: AppTheme.lightSecondaryText,
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (_isSelecting)
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final song = baseSongs[index];
                          final isSelected =
                              _selectedIndices.contains(index);
                          return CheckboxListTile(
                            key: ValueKey('sel_${song.id}_$index'),
                            value: isSelected,
                            onChanged: (_) => _toggleSelection(index),
                            activeColor:
                                Theme.of(context).colorScheme.primary,
                            controlAffinity:
                                ListTileControlAffinity.leading,
                            contentPadding:
                                const EdgeInsets.only(left: 4, right: 16),
                            title: Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              song.artist ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            secondary: IconButton(
                              icon:
                                  const Icon(CupertinoIcons.trash, size: 20),
                              color: Colors.red,
                              tooltip: AppLocalizations.of(context)!
                                  .removeFromPlaylist,
                              onPressed: () async {
                                setState(
                                    () => _selectedIndices.remove(index));
                                await _removeSongFromPlaylist(index);
                              },
                            ),
                          );
                        },
                        childCount: baseSongs.length,
                      ),
                    )
                  else
                    SliverFixedExtentList(
                      itemExtent: 68.0,
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final song = displaySongs[index];
                          final tile = SongTile(
                            song: song,
                            playlist: displaySongs,
                            index: index,
                            showArtist: true,
                          );
                          return Dismissible(
                            key: ValueKey('${song.id}_$index'),
                            direction: DismissDirection.endToStart,
                            background: Container(
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 20),
                              color: Colors.red,
                              child: const Icon(
                                CupertinoIcons.trash,
                                color: Colors.white,
                              ),
                            ),
                            onDismissed: (_) {
                              final originalIndex = _playlist!.songs!
                                  .indexWhere((s) => s.id == song.id);
                              if (originalIndex != -1) {
                                _removeSongFromPlaylist(originalIndex);
                              }
                            },
                            child: tile,
                          );
                        },
                        childCount: displaySongs.length,
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 120)),
                ],
              ),
            ),
          ),
          if (!_isSelecting)
            SongListSearchBar(
              controller: _searchController,
              onChanged: _onSearchChanged,
              suggestions: (q) => songSearchSuggestions(
                  context,
                  Provider.of<LibraryProvider>(context, listen: false)
                      .withEdits(_playlist?.songs ?? []),
                  q),
            ),
        ],
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _PlayButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = Theme.of(context).colorScheme.primary;

    return Material(
      color: accent.withValues(alpha: isDark ? 0.15 : 0.1),
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: accent, size: 20),
              const SizedBox(width: 6),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: TextStyle(
                      color: accent,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// v131: Namenseingabe zum Umbenennen/Anlegen einer Wiedergabeliste. Eigenes
/// StatefulWidget, damit der Controller erst nach dem Schließen entsorgt wird.
class _RenamePlaylistDialog extends StatefulWidget {
  final String initial;
  final bool create;
  const _RenamePlaylistDialog({required this.initial, this.create = false});

  @override
  State<_RenamePlaylistDialog> createState() => _RenamePlaylistDialogState();
}

class _RenamePlaylistDialogState extends State<_RenamePlaylistDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.create
          ? 'Neue Wiedergabeliste'
          : 'Wiedergabeliste umbenennen'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'Name'),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('ABBRECHEN')),
        TextButton(
            onPressed: () => Navigator.pop(context, _ctrl.text),
            child: Text(widget.create ? 'ERSTELLEN' : 'UMBENENNEN')),
      ],
    );
  }
}

/// v136: Zeile im Einstellungs-Popup einer Wiedergabeliste – Maße und Schrift
/// wie in Musicolet (Text 16, normal, System-Schrift, 12 oben/unten,
/// Symbol 24, 20 Abstand zum Text).
class _PlMenuRow extends StatelessWidget {
  static const double sidePadding = 16;
  static const double vPad = 12;
  static const TextStyle textStyle = TextStyle(
    fontFamily: 'MiSans',
    fontFamilyFallback: ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
    fontSize: 16,
    fontWeight: FontWeight.w400,
    letterSpacing: 0,
  );

  final IconData? icon;
  final Widget? iconWidget;
  final String title;
  final VoidCallback? onTap;
  final bool enabled;
  final Color? iconColor;

  const _PlMenuRow({
    this.icon,
    this.iconWidget,
    required this.title,
    this.onTap,
    this.enabled = true,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = enabled
        ? (iconColor ?? theme.colorScheme.onSurface)
        : theme.disabledColor;
    final hasIcon = icon != null || iconWidget != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              sidePadding, vPad, sidePadding, vPad),
          child: Row(
            children: [
              if (hasIcon) ...[
                SizedBox(
                  width: 24,
                  height: 24,
                  child: IconTheme(
                    data: IconThemeData(color: color, size: 24),
                    child: iconWidget ?? Icon(icon, color: color, size: 24),
                  ),
                ),
                const SizedBox(width: 20),
              ],
              Expanded(
                child: Text(
                  title,
                  style: textStyle.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// v136: "Wählen Sie mehrere aus": Quadrat in der Mitte, rundherum je drei
/// quadratische Punkte pro Seite und ein runder Punkt in jeder Ecke.
class _SelectMultipleIcon extends StatelessWidget {
  final Color color;
  const _SelectMultipleIcon({required this.color});

  @override
  Widget build(BuildContext context) {
    final c = IconTheme.of(context).color ?? color;
    return CustomPaint(
      size: const Size(24, 24),
      painter: _SelectMultiplePainter(c),
    );
  }
}

class _SelectMultiplePainter extends CustomPainter {
  final Color color;
  _SelectMultiplePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()..color = color;
    // Runde Eckpunkte.
    for (final p in const [
      Offset(4, 4),
      Offset(20, 4),
      Offset(4, 20),
      Offset(20, 20),
    ]) {
      canvas.drawCircle(p * s, 1.3 * s, paint);
    }
    // Je drei quadratische Punkte pro Seite.
    const d = 2.4;
    for (final v in const [8.0, 12.0, 16.0]) {
      for (final c in [
        Offset(v, 4),
        Offset(v, 20),
        Offset(4, v),
        Offset(20, v),
      ]) {
        canvas.drawRect(
            Rect.fromCenter(center: c * s, width: d * s, height: d * s),
            paint);
      }
    }
    // Quadrat in der Mitte.
    canvas.drawRect(Rect.fromLTRB(8.5 * s, 8.5 * s, 15.5 * s, 15.5 * s), paint);
  }

  @override
  bool shouldRepaint(_SelectMultiplePainter old) => old.color != color;
}

/// v138: Knopf "Bearbeiten" im Listenkopf (Symbol + Text in einer Zeile).
class _EditPlaylistButton extends StatelessWidget {
  final VoidCallback? onTap;
  const _EditPlaylistButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = isDark ? Colors.white : Colors.black87;
    final textColor =
        isDark ? const Color(0xFFBFBFBF) : const Color(0xFF555555);
    return Opacity(
      opacity: onTap == null ? 0.4 : 1.0,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.edit_note, size: 24, color: iconColor),
              const SizedBox(width: 6),
              Text(
                'Bearbeiten',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontFamily: 'MiSans',
                  fontFamilyFallback: const [
                    'MiSans VF',
                    'mipro',
                    'miui',
                    'sans-serif'
                  ],
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                  letterSpacing: 0,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
