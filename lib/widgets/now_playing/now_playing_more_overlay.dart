import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../screens/media/tag_editor_screen.dart';
import '../../screens/player/audio_cutter_screen.dart';
import '../../screens/player/now_playing_settings_screen.dart';
import '../../services/subsonic_service.dart';
import '../../utils/navigation_helper.dart';
import '../../utils/song_menu_actions.dart';
import '../common/floating_panel.dart';
import '../common/musicolet_menu.dart';
import '../common/menu_icons.dart';
import '../modals/queue_picker_dialog.dart';
import 'usb_dac_dialog.dart';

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
      color: isDark ? const Color(0xFF323232) : Colors.white, // v158: wie Song-Menü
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
              iconWidget: const QueueAppendIcon(), // 1.25.0
              title: 'Zur aktuellen Warteschlange hinzufügen',
              onTap: () {
                close();
                playerProvider.addAllToQueue([song]);
              },
            ),
            MusicoletMenuRow(
              icon: Icons.queue_music,
              title: 'Zu Warteschlange hinzufügen',
              onTap: () {
                close();
                QueuePickerDialog.show(context, [song]);
              },
            ),
            MusicoletMenuRow(
              icon: Icons.playlist_add,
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
              iconWidget: const AudioCutterIcon(),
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
            MusicoletMenuRow(
              icon: Icons.usb_rounded, // 1.26.0
              title: 'Bitgenaue Audiowiedergabe über USB-DAC',
              enabled: !NavigationHelper.isDesktop, // 1.40.1: nur Android
              onTap: () {
                close();
                UsbDacDialog.show(context);
              },
            ),
            // Gilt nur für die Vollbild-Ansicht, die es am PC nicht gibt.
            if (!NavigationHelper.isDesktop)
              MusicoletMenuRow(
                icon: Icons.tune_rounded,
                title: 'Anzeigen/verstecken/anpassen',
                onTap: () {
                  close();
                  NowPlayingSettingsScreen.open(context); // v146
                },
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

  static Future<void> moveToFolder(BuildContext context, Song song) =>
      transferToFolder(context, [song]);

  static Future<void> deletePermanently(BuildContext context, Song song) =>
      deleteManyPermanently(context, [song]);

  /// v159: Einen oder mehrere Titel in einen Ordner verschieben bzw.
  /// kopieren ([copy]). Ein Ordner-Browser für alle.
  static Future<void> transferToFolder(BuildContext context, List<Song> songs,
      {bool copy = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    // Root-Navigator VOR dem await holen (das Menü ist dann schon zu).
    final rootNav = Navigator.of(context, rootNavigator: true);
    final paths = <MapEntry<Song, String>>[];
    for (final s in songs) {
      if (s.isLocal) continue;
      try {
        final p = await _path(subsonic, s);
        if (p != null) paths.add(MapEntry(s, p));
      } catch (_) {}
    }
    if (paths.isEmpty) {
      _snack(messenger, 'Pfad des Titels unbekannt.');
      return;
    }
    if (!rootNav.mounted) return;
    final first = paths.first.value;
    final slash = first.lastIndexOf('/');
    final startDir = slash > 0 ? first.substring(0, slash) : '';
    final fileName = paths.length == 1
        ? (slash >= 0 ? first.substring(slash + 1) : first)
        : '';
    final result = await showDialog<_MoveTarget>(
      context: rootNav.context,
      builder: (_) => _FolderBrowserDialog(
        subsonic: subsonic,
        startDir: startDir,
        fileName: fileName,
        title: copy ? 'In Ordner kopieren' : 'In Ordner verschieben',
        allowSongDir: copy || paths.length > 1,
      ),
    );
    if (result == null) return;
    if (!copy && paths.length == 1 && result.dir == result.songDir) return;
    final target = result.dir;
    var ok = 0;
    var failed = 0;
    String? lastError;
    for (final e in paths) {
      try {
        if (copy) {
          await subsonic.copySongFile(relativePath: e.value, targetDir: target);
        } else {
          await subsonic.moveSongFile(relativePath: e.value, targetDir: target);
        }
        ok++;
      } catch (err) {
        failed++;
        lastError = err.toString().replaceFirst('Exception: ', '');
      }
    }
    final where = target.isEmpty ? 'Musik' : target;
    final verb = copy ? 'kopiert' : 'verschoben';
    if (failed == 0) {
      _snack(
          messenger,
          paths.length == 1
              ? '„${paths.first.key.title}“ nach „$where“ $verb.'
              : '$ok Titel nach „$where“ $verb.');
    } else {
      _snack(messenger,
          '$ok Titel $verb, $failed fehlgeschlagen${lastError != null ? ': $lastError' : ''}');
    }
    if (ok > 0) _rescan(subsonic, library);
  }

  /// v159: Einen oder mehrere Titel dauerhaft löschen (eine Rückfrage).
  static Future<void> deleteManyPermanently(
      BuildContext context, List<Song> songs) async {
    final messenger = ScaffoldMessenger.of(context);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    final player = Provider.of<PlayerProvider>(context, listen: false);
    final rootNav = Navigator.of(context, rootNavigator: true);
    final server = songs.where((s) => !s.isLocal).toList();
    if (server.isEmpty) return;
    final ok = await showDialog<bool>(
      context: rootNav.context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dauerhaft löschen'),
        content: Text(server.length == 1
            ? '„${server.first.title}“ wird vom Server gelöscht. Das lässt '
                'sich nicht rückgängig machen.'
            : '${server.length} Titel werden vom Server gelöscht. Das lässt '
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
    var done = 0;
    var failed = 0;
    String? lastError;
    for (final song in server) {
      final path = await _path(subsonic, song);
      if (path == null) {
        failed++;
        continue;
      }
      try {
        await subsonic.deleteSongFile(relativePath: path);
      } catch (e) {
        failed++;
        lastError = e.toString().replaceFirst('Exception: ', '');
        continue;
      }
      done++;
      // Aus der Warteschlange nehmen (läuft er gerade, vorher weiter).
      if (player.currentSong?.id == song.id && player.queue.length > 1) {
        await player.skipNext();
      }
      for (var i = player.queue.length - 1; i >= 0; i--) {
        if (player.queue[i].id == song.id && i != player.currentIndex) {
          player.removeFromQueue(i);
        }
      }
    }
    if (failed == 0) {
      _snack(
          messenger,
          server.length == 1
              ? '„${server.first.title}“ gelöscht.'
              : '$done Titel gelöscht.');
    } else {
      _snack(messenger,
          '$done Titel gelöscht, $failed fehlgeschlagen${lastError != null ? ': $lastError' : ''}');
    }
    if (done > 0) _rescan(subsonic, library);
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
  final String title;
  /// Auch der Ordner der Datei darf gewählt werden (Kopieren/mehrere).
  final bool allowSongDir;
  const _FolderBrowserDialog({
    required this.subsonic,
    required this.startDir,
    required this.fileName,
    this.title = 'In Ordner verschieben',
    this.allowSongDir = false,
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
    final blockHere = isSongDir && !widget.allowSongDir;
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
                    ? theme.colorScheme.primary
                    : null,
              ),
              title: Text(
                f,
                style: (isSongDir && f == widget.fileName)
                    ? TextStyle(
                        color: theme.colorScheme.primary,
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
        title: Text(widget.title),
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
                onPressed: (_loading || _error != null || blockHere)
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
