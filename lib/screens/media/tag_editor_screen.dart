import 'dart:async';
import 'package:flutter/material.dart';
import '../../widgets/common/floating_toast.dart';
import 'package:provider/provider.dart';
import '../../models/song.dart';
import '../../providers/auth_provider.dart';
import '../../providers/library_provider.dart';
import '../../services/subsonic_service.dart';
import '../../theme/app_theme.dart';
import 'package:musly/services/advanced_settings.dart';

/// Vollbild-Tag-Editor (Musicolet-Vorbild).
///
/// Server-Songs (Navidrome): Navidrome selbst kann keine Tags schreiben.
/// Gespeichert wird deshalb über den eigenen Tag-Editor-Dienst auf dem
/// Server (api_server.py): Musly schickt nur die geänderten Felder als
/// JSON, der Dienst ändert die Datei direkt auf dem Server - die
/// Audiodatei wird nie übertragen.
///
/// Nach dem Speichern sind die neuen Werte sofort in allen Listen sichtbar
/// (lokal vorgemerkt); im Hintergrund wird Navidrome gescannt und die
/// echten Serverdaten werden anschließend übernommen.
///
/// Lokale Dateien: Hierfür fehlt noch ein Tag-Schreib-Paket in
/// pubspec.yaml, daher wird dort ehrlich nichts gespeichert.
class TagEditorScreen extends StatefulWidget {
  final Song song;

  /// v131: Wenn gesetzt, werden die Änderungen auf ALLE diese Songs
  /// angewendet (z. B. alle Titel einer Wiedergabeliste). Titel und
  /// Titel-Nummer sind dann ausgeblendet; vorbelegt sind nur Werte, die bei
  /// allen Songs gleich sind.
  final List<Song>? batchSongs;

  const TagEditorScreen({super.key, required this.song, this.batchSongs});

  @override
  State<TagEditorScreen> createState() => _TagEditorScreenState();
}

class _TagEditorScreenState extends State<TagEditorScreen> {
  late final TextEditingController _title;
  late final TextEditingController _album;
  late final TextEditingController _artist;
  late final TextEditingController _albumArtist;
  late final TextEditingController _composer;
  late final TextEditingController _genre;
  late final TextEditingController _lyricist;
  late final TextEditingController _track;
  late final TextEditingController _discNumber;
  late final TextEditingController _year;
  late final TextEditingController _comment;

  /// Ausgangswerte beim Öffnen, je Schlüssel des Tag-Dienstes. Nur Felder,
  /// die sich dagegen geändert haben, werden gesendet - sonst würden leere
  /// Felder (z. B. Album-Künstler, die Musly nicht kennt) vorhandene Tags
  /// in der Datei löschen.
  late final Map<String, String> _initial;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = widget.song;
    final batch = widget.batchSongs;
    // Im Sammelmodus nur Werte vorbelegen, die bei allen Songs gleich sind.
    String common(String? Function(Song) f) {
      if (batch == null || batch.isEmpty) return f(s) ?? '';
      final first = f(batch.first) ?? '';
      for (final x in batch) {
        if ((f(x) ?? '') != first) return '';
      }
      return first;
    }

    _title = TextEditingController(text: s.tagTitle);
    _album = TextEditingController(text: common((x) => x.album));
    _artist = TextEditingController(text: common((x) => x.artist));
    _albumArtist = TextEditingController();
    _composer = TextEditingController();
    _genre = TextEditingController(text: common((x) => x.genre));
    _lyricist = TextEditingController();
    _track = TextEditingController(text: (s.track ?? 0).toString());
    _discNumber = TextEditingController();
    _year = TextEditingController(text: common((x) => x.year?.toString()));
    _comment = TextEditingController();
    _initial = _currentValues();
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _album,
      _artist,
      _albumArtist,
      _composer,
      _genre,
      _lyricist,
      _track,
      _discNumber,
      _year,
      _comment,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Rohwerte der Felder - bewusst OHNE trim() bei Textfeldern, damit auch
  /// das Löschen von Leerzeichen am Anfang/Ende als Änderung erkannt wird.
  /// Nur die Zahlenfelder werden getrimmt, dort sind Leerzeichen sinnlos.
  Map<String, String> _currentValues() => {
        'title': _title.text,
        'album': _album.text,
        'artist': _artist.text,
        'albumartist': _albumArtist.text,
        'composer': _composer.text,
        'genre': _genre.text,
        'tracknumber': _track.text.trim(),
        'discnumber': _discNumber.text.trim(),
        'date': _year.text.trim(),
      };

  /// Verglichen wird roh (inkl. Leerzeichen). Gesendet wird der Rohwert;
  /// ein Feld, das nur noch aus Leerzeichen besteht, gilt als geleert.
  Map<String, String> _changedTags() {
    final current = _currentValues();
    final changed = <String, String>{};
    current.forEach((key, value) {
      if (value != (_initial[key] ?? '')) {
        changed[key] = value.trim().isEmpty ? '' : value;
      }
    });
    return changed;
  }

  Future<void> _showInfo(String title, String message) {
    return showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Verstanden'),
          ),
        ],
      ),
    );
  }

  /// Fragt URL und API-Key des Tag-Editor-Dienstes ab und speichert sie
  /// für den aktuellen Server. Gibt true zurück, wenn gespeichert wurde.
  Future<bool> _askForTagEditorSettings() async {
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => const _TagEditorSettingsDialog(),
    );
    if (result == null || !mounted) return false;

    await Provider.of<AuthProvider>(context, listen: false)
        .updateTagEditorSettings(url: result[0], apiKey: result[1]);
    return true;
  }

  Song _buildEditedSong(Song song, Map<String, String> changed) {
    String? nonEmpty(String? v) => (v == null || v.isEmpty) ? null : v;
    int? leadingInt(String? v, String separator) {
      if (v == null || v.isEmpty) return null;
      return int.tryParse(v.split(separator).first.trim());
    }

    return song.copyWith(
      title: nonEmpty(changed['title']),
      artist: nonEmpty(changed['artist']),
      album: nonEmpty(changed['album']),
      genre: nonEmpty(changed['genre']),
      year: leadingInt(changed['date'], '-'),
      track: leadingInt(changed['tracknumber'], '/'),
      clearArtistParticipants: changed.containsKey('artist'),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    if (widget.batchSongs != null) return _saveBatch(widget.batchSongs!);
    final song = widget.song;

    if (song.isLocal) {
      await _showInfo(
        'Nicht gespeichert',
        'Für lokale Dateien fehlt noch ein Paket zum Schreiben von Tags '
            '(z. B. audiotags) in diesem Projekt. Ohne dieses Paket kann '
            'Musly die Datei nicht verändern.',
      );
      return;
    }

    final changed = _changedTags();
    if (changed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keine Änderungen vorgenommen.')),
      );
      return;
    }

    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    if (subsonic.config?.hasTagEditor != true) {
      final configured = await _askForTagEditorSettings();
      if (!configured || !mounted) return;
    }

    // Pfad frisch vom Server holen statt aus dem Cache: so greift eine
    // Änderung der Navidrome-Einstellung "Report Real Path" sofort.
    String? path = song.path;
    try {
      final fresh = await subsonic.fetchSongPath(song.id);
      if (fresh != null && fresh.isNotEmpty) path = fresh;
    } catch (_) {}
    if (!mounted) return;
    if (path == null || path.isEmpty) {
      await _showInfo(
        'Dateipfad unbekannt',
        'Der Server hat für diesen Song keinen Dateipfad geliefert, daher '
            'weiß der Tag-Editor nicht, welche Datei er ändern soll.',
      );
      return;
    }

    final navigator = Navigator.of(context);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    // v140: Erfolgsmeldung wie beim Herunterladen (schwebende Meldung).
    final overlay = FloatingToast.overlayOf(context);

    setState(() => _saving = true);
    try {
      await subsonic.editTags(relativePath: path, tags: changed);

      // 1) Sofort in allen Listen sichtbar machen.
      await library.registerSongEdit(_buildEditedSong(song, changed));

      if (overlay != null) {
        FloatingToast.showOn(overlay, '"${song.title}": Tags gespeichert');
      }
      navigator.pop();

      // 2) Im Hintergrund: Navidrome die Datei neu einlesen lassen und die
      //    echten Serverdaten übernehmen.
      unawaited(_syncEditedSongWithServer(subsonic, library, song.id));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        await _showInfo(
          'Speichern fehlgeschlagen',
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  /// v131: Speichert die geänderten Felder für alle Songs der Liste.
  Future<void> _saveBatch(List<Song> songs) async {
    final changed = _changedTags();
    if (changed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keine Änderungen vorgenommen.')),
      );
      return;
    }
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    if (subsonic.config?.hasTagEditor != true) {
      final configured = await _askForTagEditorSettings();
      if (!configured || !mounted) return;
    }
    final navigator = Navigator.of(context);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    final overlay = FloatingToast.overlayOf(context); // v140

    setState(() => _saving = true);
    var ok = 0;
    var failed = 0;
    final done = <String>[];
    for (final song in songs) {
      if (song.isLocal) {
        failed++;
        continue;
      }
      try {
        String? path = song.path;
        try {
          final fresh = await subsonic.fetchSongPath(song.id);
          if (fresh != null && fresh.isNotEmpty) path = fresh;
        } catch (_) {}
        if (path == null || path.isEmpty) {
          failed++;
          continue;
        }
        await subsonic.editTags(relativePath: path, tags: changed);
        await library.registerSongEdit(_buildEditedSong(song, changed));
        done.add(song.id);
        ok++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    if (overlay != null) {
      FloatingToast.showOn(
          overlay,
          failed == 0
              ? 'Tags für $ok Titel gespeichert'
              : 'Tags für $ok Titel gespeichert, $failed fehlgeschlagen');
    }
    navigator.pop();
    if (done.isNotEmpty) {
      unawaited(_syncBatchWithServer(subsonic, library, done));
    }
  }

  Widget _field(String label, TextEditingController controller,
      {String? helper}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          hintText: label,
          helperText: helper,
          border: const UnderlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final coverUrl = widget.song.coverArt != null &&
            AdvancedSettings.instance.loadCovers
        ? subsonic.getCoverArtUrl(widget.song.coverArt, size: 300)
        : null;

    return Scaffold(
      backgroundColor:
          isDark ? AppTheme.darkBackground : AppTheme.lightBackground,
      appBar: AppBar(
        title: Text(widget.batchSongs != null
            ? 'Tag-Editor (${widget.batchSongs!.length} Titel)'
            : 'Tag-Editor'),
        actions: [
          if (_saving)
            const Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: Icon(Icons.check,
                  color: Theme.of(context).colorScheme.primary),
              onPressed: _save,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: coverUrl != null
                      ? Image.network(coverUrl,
                          width: 180, height: 180, fit: BoxFit.cover)
                      : Container(
                          width: 180,
                          height: 180,
                          color: Colors.grey.withValues(alpha: 0.3),
                        ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircleAvatar(
                      backgroundColor: Colors.black54,
                      child: IconButton(
                        icon: const Icon(Icons.edit,
                            color: Colors.white, size: 18),
                        onPressed: null,
                        tooltip: 'Noch nicht verfügbar',
                      ),
                    ),
                    const SizedBox(width: 12),
                    CircleAvatar(
                      backgroundColor: Colors.black54,
                      child: IconButton(
                        icon: const Icon(Icons.delete,
                            color: Colors.white, size: 18),
                        onPressed: null,
                        tooltip: 'Noch nicht verfügbar',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: TextButton(
              onPressed: null,
              child: Text(
                'EINGEBETTETEN SONGTEXT BEARBEITEN',
                style: TextStyle(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.5),
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (widget.batchSongs == null) _field('Titel', _title),
          _field('Album', _album),
          _field('Interpret', _artist),
          _field('Album-Künstler', _albumArtist),
          _field('Komponist', _composer),
          _field('Genre', _genre),
          _field('Songtexter', _lyricist,
              helper: 'Wird vom Tag-Dienst noch nicht gespeichert'),
          if (widget.batchSongs == null) _field('Titel-Nummer', _track),
          _field('CD-Nummer', _discNumber),
          _field('Jahr', _year),
          _field('Kommentar', _comment,
              helper: 'Wird vom Tag-Dienst noch nicht gespeichert'),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

/// Lässt Navidrome die geänderte Datei einlesen und übernimmt danach die
/// echten Serverdaten des Songs. Läuft bewusst ohne BuildContext, weil der
/// Editor zu diesem Zeitpunkt bereits geschlossen ist. Schlägt der Scan
/// fehl (z. B. keine Admin-Rechte), bleibt die lokal vorgemerkte Änderung
/// bestehen.
Future<void> _syncEditedSongWithServer(
  SubsonicService subsonic,
  LibraryProvider library,
  String songId,
) async {
  try {
    final finished = await subsonic.startScanAndWait();
    if (!finished) return;
    final fresh = await subsonic.fetchSong(songId);
    if (fresh != null) {
      await library.registerSongEdit(fresh);
    }
  } catch (_) {}
}

/// v131: Wie [_syncEditedSongWithServer], aber für mehrere Songs mit nur
/// einem Scan.
Future<void> _syncBatchWithServer(
  SubsonicService subsonic,
  LibraryProvider library,
  List<String> songIds,
) async {
  try {
    final finished = await subsonic.startScanAndWait();
    if (!finished) return;
    for (final id in songIds) {
      final fresh = await subsonic.fetchSong(id);
      if (fresh != null) await library.registerSongEdit(fresh);
    }
  } catch (_) {}
}

/// Eingabedialog für URL und API-Key des Tag-Editor-Dienstes. Eigenes
/// StatefulWidget, damit die Controller erst entsorgt werden, wenn der
/// Dialog vollständig verschwunden ist (sonst Fehler beim Schließen).
class _TagEditorSettingsDialog extends StatefulWidget {
  const _TagEditorSettingsDialog();

  @override
  State<_TagEditorSettingsDialog> createState() =>
      _TagEditorSettingsDialogState();
}

class _TagEditorSettingsDialogState extends State<_TagEditorSettingsDialog> {
  final TextEditingController _url = TextEditingController(text: 'https://');
  final TextEditingController _key = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tag-Editor einrichten'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Für diesen Server ist noch kein Tag-Editor-Dienst hinterlegt.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Tag-Editor-URL',
                hintText: 'https://tag-api.internal',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _key,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'API-Key'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        TextButton(
          onPressed: () {
            final url = _url.text.trim();
            final key = _key.text.trim();
            if (url.length <= 8 || key.isEmpty) return;
            Navigator.pop(context, [url, key]);
          },
          child: const Text('Speichern'),
        ),
      ],
    );
  }
}
