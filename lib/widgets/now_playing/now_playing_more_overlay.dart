import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../screens/media/tag_editor_screen.dart';
import '../../screens/player/audio_cutter_screen.dart';
import '../../services/subsonic_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/song_menu_actions.dart';
import '../common/floating_panel.dart';
import '../common/musicolet_menu.dart';

/// Das "..."-Menü der Player-Ansicht.
/// v139: Aufbau und Optik wie die Einstellungen einer Wiedergabeliste.
class NowPlayingMoreOverlay extends StatelessWidget {
  static Future<void> show(
    BuildContext context,
    Song song, {
    required VoidCallback onShowLyrics,
  }) {
    return showFloatingPanel(
      context,
      alignment: Alignment.center,
      builder: (context) =>
          NowPlayingMoreOverlay(song: song, onShowLyrics: onShowLyrics),
    );
  }

  final Song song;
  final VoidCallback onShowLyrics;

  const NowPlayingMoreOverlay({
    super.key,
    required this.song,
    required this.onShowLyrics,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);
    // Lokale Songs: wie bisher löschen. Server-Songs: über den
    // Tag-Editor-Dienst (benötigt Pfad).
    final canDelete = SongMenuActions.canDeletePermanently(song) ||
        (!song.isLocal && (song.path?.isNotEmpty ?? true));

    void close() => Navigator.pop(context);

    return Container(
      color: isDark ? const Color(0xFF333333) : Colors.white,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MusicoletMenuRow(
              icon: Icons.subtitles_outlined,
              title: 'Songtext anzeigen',
              onTap: () {
                close();
                onShowLyrics();
              },
            ),
            MusicoletMenuRow(
              iconWidget: const AbRepeatIcon(),
              title: 'A-B Wiederholung',
              onTap: () {
                close();
                playerProvider.showAbRepeat();
              },
            ),
            // v143: wieder da.
            MusicoletMenuRow(
              icon: Icons.speed_rounded,
              title: 'Wiedergabegeschwindigkeit und Tonhöhe',
              onTap: () {
                close();
                SongMenuActions.showSpeedPitchDialog(context, playerProvider);
              },
            ),
            const MusicoletThinDivider(),
            MusicoletMenuRow(
              icon: Icons.queue_music_rounded,
              title: 'Zur Warteschlange hinzufügen',
              onTap: () {
                close();
                playerProvider.addToQueue(song);
              },
            ),
            MusicoletMenuRow(
              icon: Icons.playlist_add_rounded,
              title: 'Zu Wiedergabelisten hinzufügen',
              onTap: () {
                close();
                SongMenuActions.showPlaylistPicker(context, song);
              },
            ),
            const MusicoletThinDivider(),
            MusicoletMenuRow(
              icon: Icons.edit,
              title: 'Tags bearbeiten',
              onTap: () {
                close();
                Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute(builder: (_) => TagEditorScreen(song: song)),
                );
              },
            ),
            MusicoletMenuRow(
              icon: Icons.drive_file_move_outlined,
              title: 'In Ordner verschieben',
              enabled: !song.isLocal,
              onTap: () {
                close();
                ServerFileActions.moveToFolder(context, song);
              },
            ),
            MusicoletMenuRow(
              icon: Icons.content_cut_rounded,
              title: 'Audio-Cutter',
              enabled: !song.isLocal, // v145
              onTap: () {
                close();
                AudioCutterScreen.open(context, song);
              },
            ),
            const MusicoletMenuRow(
              icon: Icons.share_rounded,
              title: 'Titel teilen',
              enabled: false,
            ),
            MusicoletMenuRow(
              icon: Icons.delete_forever_outlined,
              title: 'Dauerhaft löschen',
              enabled: canDelete,
              onTap: () {
                close();
                if (song.isLocal) {
                  SongMenuActions.deleteLocalSongPermanently(context, song);
                } else {
                  ServerFileActions.deletePermanently(context, song);
                }
              },
            ),
            const MusicoletThinDivider(), // v143
            const MusicoletMenuRow(
              icon: Icons.tune_rounded,
              title: 'Anzeigen/verstecken/anpassen',
              enabled: false,
            ),
            const MusicoletMenuRow(
              icon: Icons.more_horiz_rounded,
              title: '"Schnellzugriff"-Kürzel',
              enabled: false,
            ),
          ],
        ),
      ),
    );
  }
}

/// v139: Datei-Aktionen auf dem Server (über den Tag-Editor-Dienst).
class ServerFileActions {
  static Future<String?> _path(SubsonicService subsonic, Song song) async {
    String? path = song.path;
    try {
      final fresh = await subsonic.fetchSongPath(song.id);
      if (fresh != null && fresh.isNotEmpty) path = fresh;
    } catch (_) {}
    return (path == null || path.isEmpty) ? null : path;
  }

  /// Nach Änderungen: Server neu einlesen und Bibliothek im Hintergrund
  /// aktualisieren.
  static void _rescan(SubsonicService subsonic, LibraryProvider library) {
    () async {
      try {
        final done = await subsonic.startScanAndWait();
        if (done) await library.reloadLibrary();
      } catch (_) {}
    }();
  }

  static void _snack(ScaffoldMessengerState m, String text) =>
      m.showSnackBar(SnackBar(content: Text(text)));

  static Future<void> moveToFolder(BuildContext context, Song song) async {
    final messenger = ScaffoldMessenger.of(context);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    // v141: Root-Navigator VOR dem await holen (Menü ist dann schon zu).
    final rootNav = Navigator.of(context, rootNavigator: true);
    String? path;
    try {
      path = await _path(subsonic, song);
    } catch (_) {}
    if (path == null) {
      _snack(messenger, 'Pfad des Titels unbekannt.');
      return;
    }
    if (!rootNav.mounted) return;
    final slash = path.lastIndexOf('/');
    final startDir = slash > 0 ? path.substring(0, slash) : '';
    final fileName = slash >= 0 ? path.substring(slash + 1) : path;
    // v142: Der Browser lädt jeden Ordner direkt vom Server (Ordner und
    // Dateien) und liefert den gewählten Zielordner (relativ).
    final result = await showDialog<_MoveTarget>(
      context: rootNav.context,
      builder: (_) => _FolderBrowserDialog(
        subsonic: subsonic,
        startDir: startDir,
        fileName: fileName,
      ),
    );
    if (result == null || result.dir == result.songDir) return;
    final target = result.dir;
    try {
      await subsonic.moveSongFile(relativePath: path, targetDir: target);
      _snack(messenger,
          '„${song.title}“ nach „${target.isEmpty ? 'Musik' : target}“ verschoben.');
      _rescan(subsonic, library);
    } catch (e) {
      _snack(messenger, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  static Future<void> deletePermanently(BuildContext context, Song song) async {
    final messenger = ScaffoldMessenger.of(context);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    final player = Provider.of<PlayerProvider>(context, listen: false);
    final rootNav = Navigator.of(context, rootNavigator: true); // v141
    final ok = await showDialog<bool>(
      context: rootNav.context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dauerhaft löschen'),
        content: Text('„${song.title}“ wird vom Server gelöscht. Das lässt '
            'sich nicht rückgängig machen.'),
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
    if (ok != true) return;
    final path = await _path(subsonic, song);
    if (path == null) {
      _snack(messenger, 'Pfad des Titels unbekannt.');
      return;
    }
    try {
      await subsonic.deleteSongFile(relativePath: path);
    } catch (e) {
      _snack(messenger, e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    // Aus der Warteschlange nehmen (läuft er gerade, vorher weiter).
    if (player.currentSong?.id == song.id && player.queue.length > 1) {
      await player.skipNext();
    }
    for (var i = player.queue.length - 1; i >= 0; i--) {
      if (player.queue[i].id == song.id && i != player.currentIndex) {
        player.removeFromQueue(i);
      }
    }
    _snack(messenger, '„${song.title}“ gelöscht.');
    _rescan(subsonic, library);
  }
}

class _MoveTarget {
  final String dir;
  final String songDir;
  const _MoveTarget(this.dir, this.songDir);
}

/// v141/v142: Ordner-Browser im Stil eines Dateimanagers. Startet im Ordner
/// der Datei und zeigt Unterordner UND Dateien (die eigene Datei rot).
/// Jeder Ordner wird beim Öffnen frisch vom Tag-Editor-Dienst (/list)
/// geladen. Antippen = hinein, Zurück/„..“ = eine Ebene hoch,
/// „HIERHER“ = Zielordner übernehmen.
class _FolderBrowserDialog extends StatefulWidget {
  final SubsonicService subsonic;
  final String startDir;
  final String fileName;
  const _FolderBrowserDialog({
    required this.subsonic,
    required this.startDir,
    required this.fileName,
  });

  @override
  State<_FolderBrowserDialog> createState() => _FolderBrowserDialogState();
}

class _FolderBrowserDialogState extends State<_FolderBrowserDialog> {
  String _dir = '';
  String? _songDir; // relativer Ordner der Datei (vom Server bestätigt)
  List<String> _folders = const [];
  List<String> _files = const [];
  bool _loading = true;
  String? _error;
  int _req = 0;

  @override
  void initState() {
    super.initState();
    _open(widget.startDir, first: true);
  }

  Future<void> _open(String dir, {bool first = false}) async {
    final req = ++_req;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.subsonic.tagEditorList(dir);
      if (!mounted || req != _req) return;
      setState(() {
        _dir = r.dir;
        if (first) _songDir = r.dir;
        _folders = r.folders;
        _files = r.files;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || req != _req) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  String _parent(String d) {
    final i = d.lastIndexOf('/');
    return i > 0 ? d.substring(0, i) : '';
  }

  String _join(String d, String name) => d.isEmpty ? name : '$d/$name';

  void _up() => _open(_parent(_dir));

  Future<void> _newFolder() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Neuer Ordner'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Name'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('ABBRECHEN')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('ANLEGEN')),
        ],
      ),
    );
    final clean = (name ?? '').trim().replaceAll(RegExp(r'[\\/]'), '_');
    if (clean.isEmpty || !mounted) return;
    // Noch leer; wird beim Verschieben auf dem Server angelegt.
    _req++;
    setState(() {
      _dir = _join(_dir, clean);
      _folders = const [];
      _files = const [];
      _loading = false;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final h = MediaQuery.sizeOf(context).height;
    final isSongDir = _songDir != null && _dir == _songDir;
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = Padding(
        padding: const EdgeInsets.all(20),
        child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
      );
    } else {
      body = ListView(
        children: [
          if (_dir.isNotEmpty)
            ListTile(
              dense: true,
              leading: const Icon(Icons.arrow_back_rounded),
              title: const Text('..'),
              onTap: _up,
            ),
          for (final f in _folders)
            ListTile(
              dense: true,
              leading: const Icon(Icons.folder_outlined),
              title: Text(f),
              onTap: () => _open(_join(_dir, f)),
            ),
          for (final f in _files)
            ListTile(
              dense: true,
              enabled: false,
              leading: Icon(
                Icons.insert_drive_file_outlined,
                color: (isSongDir && f == widget.fileName)
                    ? AppTheme.musicoletRed
                    : null,
              ),
              title: Text(
                f,
                style: (isSongDir && f == widget.fileName)
                    ? const TextStyle(
                        color: AppTheme.musicoletRed,
                        fontWeight: FontWeight.w500)
                    : null,
              ),
            ),
          if (_folders.isEmpty && _files.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text('Leerer Ordner',
                  style: TextStyle(color: theme.hintColor)),
            ),
        ],
      );
    }
    return PopScope(
      canPop: _dir.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _dir.isNotEmpty) _up();
      },
      child: AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
        title: const Text('In Ordner verschieben'),
        contentPadding: const EdgeInsets.only(top: 4),
        content: SizedBox(
          width: double.maxFinite,
          height: h * 0.6,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  _dir.isEmpty ? 'Musik' : 'Musik/$_dir',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: theme.hintColor),
                ),
              ),
              const Divider(height: 1),
              Expanded(child: body),
              const Divider(height: 1),
            ],
          ),
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          TextButton.icon(
            onPressed: _loading ? null : _newFolder,
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('NEU'),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('ABBRECHEN')),
              TextButton(
                onPressed: (_loading || _error != null || isSongDir)
                    ? null
                    : () => Navigator.pop(
                        context, _MoveTarget(_dir, _songDir ?? '')),
                child: const Text('HIERHER'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
