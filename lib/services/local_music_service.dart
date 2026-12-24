import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/song.dart';
import '../models/album.dart';
import '../models/artist.dart';
import 'library_database_service.dart';
import 'decoder_service.dart';
import 'local_scan_worker.dart';

/// Warum ein bekannter Titel gerade nicht in der Bibliothek ist.
enum LocalSkipReason {
  missing('Datei fehlt oder ist nicht lesbar'),
  excludedFolder('Liegt in einem ausgeschlossenen Ordner'),
  notInFolders('Liegt in keinem der zu scannenden Ordner'),
  hidden('Liegt in einem versteckten oder „nomedia“-Ordner'),
  video('Videodatei'),
  tooShort('Kürzer als die eingestellte Mindestdauer');

  final String label;
  const LocalSkipReason(this.label);
}

/// Wonach sich entscheidet, ob zwei Alben dasselbe sind. Der Albumname
/// zählt immer.
enum AlbumMergeField {
  albumArtist('Album-Künstler'),
  composer('Komponist'),
  year('Jahr');

  final String label;
  const AlbumMergeField(this.label);
}

/// Wann Bilder wie folder.jpg als Cover dienen.
enum FolderArtMode {
  never('Nie'),
  singleAlbum('Wenn der Ordner nur Titel eines Albums enthält'),
  always('Immer');

  final String label;
  const FolderArtMode(this.label);
}

class LocalMusicService extends ChangeNotifier {
  static final LocalMusicService _instance = LocalMusicService._internal();
  factory LocalMusicService() => _instance;
  LocalMusicService._internal();

  SharedPreferences? _prefs;
  final LibraryDatabaseService _db = LibraryDatabaseService();
  bool _isInitialized = false;
  bool _isScanning = false;
  double _scanProgress = 0.0;
  String _scanStatus = '';

  String? _artCacheDir;

  final List<Song> _songs = [];
  final List<Album> _albums = [];
  final List<Artist> _artists = [];

  /// Alle bekannten Titel nach Pfad, auch gerade ausgeschlossene.
  final Map<String, LocalTrack> _tracks = {};
  final Map<String, String> _folderImages = {};
  Map<String, LocalSkipReason> _skipped = {};

  /// Gibt es einen Scan ab 1.29.0? Vorher fehlen die Angaben, aus denen sich
  /// geänderte Einstellungen ohne neuen Scan anwenden lassen.
  bool get _hasTracks => _tracks.isNotEmpty;

  static const _defaultScanPaths = [
    '/storage/emulated/0/Music',
    '/storage/emulated/0/Download',
    '/storage/emulated/0/Downloads',
  ];

  List<Song> get songs => List.unmodifiable(_songs);
  List<Album> get albums => List.unmodifiable(_albums);
  List<Artist> get artists => List.unmodifiable(_artists);
  bool get isScanning => _isScanning;
  double get scanProgress => _scanProgress;
  String get scanStatus => _scanStatus;
  int get songCount => _songs.length;
  bool get isEmpty => _songs.isEmpty;

  /// Alle bekannten Titel, auch ausgeschlossene und fehlende.
  int get knownCount => _songs.length + _skipped.length;
  Map<String, LocalSkipReason> get skipped => Map.unmodifiable(_skipped);

  // ---- 1.29.0: Einstellungen ----------------------------------------------

  static const _kCustomPaths = 'local_custom_scan_paths'; // bis 1.28
  static const _kFolders = 'local_scan_folders';
  static const _kScanAll = 'local_scan_all';
  static const _kExcluded = 'local_excluded_folders';
  static const _kMinSeconds = 'local_min_seconds';
  static const _kArtistFallback = 'local_albumartist_fallback';
  static const _kHidden = 'local_scan_hidden';
  static const _kNomedia = 'local_scan_nomedia';
  static const _kVideos = 'local_scan_videos';
  static const _kAutoScan = 'local_auto_scan';
  static const _kMerge = 'local_album_merge';
  static const _kFolderArt = 'local_folder_art';
  static const _kPreferLrc = 'local_prefer_lrc';
  static const _kHideCurrent = 'local_hide_extras_current';
  static const _kHideAll = 'local_hide_extras_all';

  bool _flag(String key, [bool fallback = false]) =>
      _prefs?.getBool(key) ?? fallback;

  bool get scanAllFolders => _flag(_kScanAll);

  /// Die gewählten Ordner. Ohne Auswahl die bisherigen Standardordner samt
  /// denen, die vor 1.29.0 hinzugefügt wurden.
  List<String> get scanFolders =>
      _prefs?.getStringList(_kFolders) ??
      <String>{
        ..._getDefaultScanPaths().where((e) => Directory(e).existsSync()),
        ...?_prefs?.getStringList(_kCustomPaths),
      }.toList();

  List<String> get excludedFolders => _prefs?.getStringList(_kExcluded) ?? [];

  int get minSeconds => _prefs?.getInt(_kMinSeconds) ?? 0;
  bool get useArtistAsAlbumArtist => _flag(_kArtistFallback);
  bool get scanHiddenFolders => _flag(_kHidden);
  bool get scanNomediaFolders => _flag(_kNomedia);
  bool get scanVideos => _flag(_kVideos);
  bool get autoScan => _flag(_kAutoScan, true);
  bool get preferLrcFile => _flag(_kPreferLrc);
  bool get hideExtrasCurrent => _flag(_kHideCurrent);
  bool get hideExtrasAll => _flag(_kHideAll);

  Set<AlbumMergeField> get albumMergeFields {
    final names = _prefs?.getStringList(_kMerge) ?? const [];
    return AlbumMergeField.values.where((e) => names.contains(e.name)).toSet();
  }

  FolderArtMode get folderArtMode =>
      FolderArtMode.values.asNameMap()[_prefs?.getString(_kFolderArt)] ??
      FolderArtMode.singleAlbum;

  /// Einstellungen, die bestimmen, welche Dateien gefunden werden.
  Future<void> setScanFolders(List<String> folders, {required bool all}) async {
    await _prefs?.setStringList(_kFolders, folders);
    await _prefs?.setBool(_kScanAll, all);
    await _filesChanged();
  }

  Future<void> setExcludedFolders(List<String> folders) async {
    await _prefs?.setStringList(_kExcluded, folders);
    await _filesChanged();
  }

  Future<void> setScanHiddenFolders(bool v) => _setFilesFlag(_kHidden, v);
  Future<void> setScanNomediaFolders(bool v) => _setFilesFlag(_kNomedia, v);
  Future<void> setScanVideos(bool v) => _setFilesFlag(_kVideos, v);

  Future<void> _setFilesFlag(String key, bool value) async {
    await _prefs?.setBool(key, value);
    await _filesChanged();
  }

  bool _scanAgain = false;

  /// Neu scannen, aber nur, wenn lokale Musik überhaupt genutzt wird.
  Future<void> _filesChanged() async {
    notifyListeners();
    if (!_hasTracks && _songs.isEmpty) return;
    if (_isScanning) {
      _scanAgain = true;
    } else {
      unawaited(scanForMusic());
    }
  }

  /// Einstellungen, die nur die Darstellung der bekannten Titel betreffen.
  Future<void> setMinSeconds(int seconds) async {
    await _prefs?.setInt(_kMinSeconds, seconds);
    await _viewChanged();
  }

  Future<void> setUseArtistAsAlbumArtist(bool v) async {
    await _prefs?.setBool(_kArtistFallback, v);
    await _viewChanged();
  }

  Future<void> setAlbumMergeFields(Set<AlbumMergeField> fields) async {
    await _prefs?.setStringList(_kMerge, [for (final f in fields) f.name]);
    await _viewChanged();
  }

  Future<void> setFolderArtMode(FolderArtMode mode) async {
    await _prefs?.setString(_kFolderArt, mode.name);
    await _viewChanged();
  }

  Future<void> setHideExtrasAll(bool v) async {
    await _prefs?.setBool(_kHideAll, v);
    await _viewChanged();
  }

  Future<void> setHideExtrasCurrent(bool v) async {
    await _prefs?.setBool(_kHideCurrent, v);
    notifyListeners();
  }

  Future<void> setAutoScan(bool v) async {
    await _prefs?.setBool(_kAutoScan, v);
    notifyListeners();
  }

  Future<void> setPreferLrcFile(bool v) async {
    await _prefs?.setBool(_kPreferLrc, v);
    notifyListeners();
  }

  Future<void> _viewChanged() async {
    // Während eines Scans gelten die neuen Werte an dessen Ende.
    if (_isScanning || !_hasTracks) {
      notifyListeners();
      return;
    }
    _buildLibrary();
    notifyListeners();
    await _cacheLibrary();
  }

  // ---- Zugriff auf Dateien ------------------------------------------------

  bool _hasFullAccess = !Platform.isAndroid;

  /// Darf Musly alle Dateien lesen? Mit der normalen Musik-Berechtigung zeigt
  /// Android nur Musik, aber z. B. keine .lrc-Dateien und Ordnerbilder.
  bool get hasFullAccess => _hasFullAccess;

  Future<void> refreshAccess() async {
    if (!Platform.isAndroid) return;
    final granted = await Permission.manageExternalStorage.isGranted;
    if (granted != _hasFullAccess) {
      _hasFullAccess = granted;
      notifyListeners();
    }
  }

  /// Öffnet die Android-Seite "Zugriff auf alle Dateien".
  Future<bool> requestFullAccess() async {
    if (!Platform.isAndroid) return true;
    final before = _hasFullAccess;
    _hasFullAccess = (await Permission.manageExternalStorage.request()).isGranted;
    if (before != _hasFullAccess) await _filesChanged();
    return _hasFullAccess;
  }

  /// Interner Speicher und eingelegte Karten.
  Future<List<String>> storageRoots() async {
    if (Platform.isAndroid) {
      final roots = <String>{};
      try {
        for (final dir in await getExternalStorageDirectories() ?? const []) {
          final i = dir.path.indexOf('/Android/');
          if (i > 0) roots.add(dir.path.substring(0, i));
        }
      } catch (e) {
        debugPrint('Speichergeräte: $e');
      }
      if (roots.isEmpty) roots.add('/storage/emulated/0');
      return roots.toList();
    }
    final home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
    return [if (home != null && home.isNotEmpty) home];
  }

  Future<LocalScanRules> _rules() async => LocalScanRules(
        roots: scanAllFolders ? await storageRoots() : scanFolders,
        excluded: excludedFolders,
        hiddenFolders: scanHiddenFolders,
        nomediaFolders: scanNomediaFolders,
        videos: scanVideos,
        muslyDecoder: DecoderService.instance.musly,
      );

  Future<void>? _initializing;
  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    if (_isInitialized) return;

    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('LocalMusicService: failed to get SharedPreferences: $e');
    }

    try {
      final appDir = await getApplicationDocumentsDirectory();
      _artCacheDir = '${appDir.path}/art_cache';
      await Directory(_artCacheDir!).create(recursive: true);
    } catch (e) {
      debugPrint(
        'LocalMusicService: could not create art_cache directory (falling back to in-memory only): $e',
      );
      _artCacheDir = null;
    }

    try {
      await _loadCachedLibrary();
    } catch (e) {
      debugPrint('LocalMusicService: failed to load cached library: $e');
    }
    try {
      await _loadTracks();
    } catch (e) {
      debugPrint('LocalMusicService: failed to load scan data: $e');
    }
    try {
      await refreshAccess();
    } catch (_) {}

    _isInitialized = true;
  }

  Future<bool> requestPermission() async {
    if (Platform.isAndroid) {
      if (await Permission.manageExternalStorage.isGranted) {
        return true;
      }

      var status = await Permission.audio.request();
      if (status.isGranted) return true;

      status = await Permission.storage.request();
      return status.isGranted;
    }

    if (Platform.isIOS) {
      final status = await Permission.mediaLibrary.request();

      debugPrint('iOS mediaLibrary permission: $status');
      return true;
    }

    return true;
  }

  Future<int> pickAndAddFiles() async {
    if (!Platform.isIOS) return 0;

    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'mp3',
        'flac',
        'm4a',
        'aac',
        'wav',
        'ogg',
        'opus',
        'wma'
      ],
      //allowMultiple: true,
      //withData: false,
      //withReadStream: false,
    );

    if (result.isEmpty) return 0;

    final docsDir = await getApplicationDocumentsDirectory();
    final musicDir = Directory('${docsDir.path}/Music');
    if (!await musicDir.exists()) await musicDir.create(recursive: true);

    final before = _songs.length;

    for (final pf in result) {
      final srcPath = pf.path;
      if (srcPath == null) continue;
      final srcFile = File(srcPath);
      if (!await srcFile.exists()) continue;

      final destFile = File('${musicDir.path}/${pf.name}');
      try {
        if (!await destFile.exists()) await srcFile.copy(destFile.path);
      } catch (e) {
        debugPrint('Failed to copy picked file to sandbox: $e');
      }
    }

    await scanForMusic();
    return _songs.length - before;
  }

  /// Sucht neue, geänderte und entfernte Dateien. Unveränderte werden nicht
  /// noch einmal gelesen, außer mit [rereadAll].
  Future<void> scanForMusic({bool rereadAll = false}) async {
    if (_isScanning) return;
    _isScanning = true;
    _scanProgress = 0.0;
    _scanStatus = 'Ordner werden durchsucht ...';
    notifyListeners();

    try {
      await initialize();
      if (!await requestPermission()) {
        _scanStatus = 'Zugriff auf Musik nicht erlaubt';
        return;
      }
      await refreshAccess();

      final rules = await _rules();
      final walk = await compute(walkLocalFolders, rules);

      final changed = <LocalFileEntry>[];
      for (final f in walk.files) {
        final old = _tracks[f.path];
        if (rereadAll ||
            old == null ||
            old.size != f.size ||
            old.modified != f.modified) {
          changed.add(f);
        }
      }

      const batchSize = 25;
      for (var i = 0; i < changed.length; i += batchSize) {
        _scanStatus = 'Titel ${i + 1} von ${changed.length} ...';
        _scanProgress = i / changed.length;
        notifyListeners();
        final batch = changed.skip(i).take(batchSize).toList();
        final tracks = await compute(_readBatch, (batch, _artCacheDir));
        for (final t in tracks) {
          _tracks[t.path] = t;
        }
      }

      _folderImages
        ..clear()
        ..addAll(walk.folderImages);
      await _findSkipped({for (final f in walk.files) f.path}, rules);
      _buildLibrary();
      await _saveTracks();
      await _cacheLibrary();
      await _removeUnusedArt();

      _scanStatus = '${_songs.length} Titel gefunden';
    } catch (e) {
      _scanStatus = 'Fehler beim Scannen: $e';
      debugPrint('Scan error: $e');
    } finally {
      _isScanning = false;
      _scanProgress = 1.0;
      notifyListeners();
    }

    if (_scanAgain) {
      _scanAgain = false;
      await scanForMusic();
    }
  }

  /// Beim Start der App. Fragt nie nach einer Berechtigung.
  Future<void> scanOnStart() async {
    await initialize();
    if (!autoScan || _isScanning) return;
    if (Platform.isAndroid &&
        !await Permission.audio.isGranted &&
        !await Permission.storage.isGranted &&
        !_hasFullAccess) {
      return;
    }
    await scanForMusic();
  }

  /// Bekannte Titel, die der Scan nicht gefunden hat, mit dem Grund dafür.
  final Map<String, LocalSkipReason> _notFound = {};

  Future<void> _findSkipped(Set<String> found, LocalScanRules rules) async {
    _notFound.clear();
    for (final path in _tracks.keys) {
      if (found.contains(path)) continue;
      final LocalSkipReason reason;
      if (!await File(path).exists()) {
        reason = LocalSkipReason.missing;
      } else if (rules.isExcluded(path)) {
        reason = LocalSkipReason.excludedFolder;
      } else if (!rules.isInRoots(path)) {
        reason = LocalSkipReason.notInFolders;
      } else if (!rules.isAudio(path)) {
        reason = LocalSkipReason.video;
      } else {
        reason = LocalSkipReason.hidden;
      }
      _notFound[path] = reason;
    }
  }

  /// Vergisst ausgeschlossene und fehlende Titel (die Dateien bleiben).
  Future<void> forgetSkipped() async {
    if (_isScanning) return;
    _tracks.removeWhere((path, _) => _skipped.containsKey(path));
    _notFound.clear();
    _buildLibrary();
    notifyListeners();
    await _saveTracks();
  }

  List<String> _getDefaultScanPaths() {
    if (Platform.isAndroid) {
      return _defaultScanPaths;
    } else if (Platform.isIOS) {
      final docs = _artCacheDir != null
          ? path.join(path.dirname(path.dirname(_artCacheDir!)), 'Music')
          : null;
      if (docs != null) return [docs];
      return [];
    } else if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'] ?? '';
      return ['$userProfile\\Music', '$userProfile\\Downloads'];
    } else if (Platform.isMacOS || Platform.isLinux) {
      final home = Platform.environment['HOME'] ?? '';
      return ['$home/Music', '$home/Downloads'];
    }
    return [];
  }

  /// Baut Titel, Alben und Interpreten aus den bekannten Angaben und den
  /// aktuellen Einstellungen.
  void _buildLibrary() {
    final minimum = minSeconds;
    final skipped = Map<String, LocalSkipReason>.of(_notFound);
    final visible = <LocalTrack>[];
    for (final t in _tracks.values) {
      if (_notFound.containsKey(t.path)) continue;
      if (minimum > 0 && t.duration != null && t.duration! < minimum) {
        skipped[t.path] = LocalSkipReason.tooShort;
        continue;
      }
      visible.add(t);
    }

    final hide = hideExtrasAll;
    String show(String text) => hide ? hideTagExtras(text) : text;
    String albumOf(LocalTrack t) =>
        t.album ?? path.basename(path.dirname(t.path));

    final artMode = folderArtMode;
    final albumsInFolder = <String, Set<String>>{};
    if (artMode == FolderArtMode.singleAlbum) {
      for (final t in visible) {
        (albumsInFolder[path.dirname(t.path)] ??= {}).add(albumOf(t));
      }
    }

    final fields = albumMergeFields;
    final artistFallback = useArtistAsAlbumArtist;
    final songs = <Song>[];
    final byAlbum = <String, List<(Song, LocalTrack)>>{};
    final byArtist = <String, List<Song>>{};

    for (final t in visible) {
      final guess = t.title == null || t.artist == null
          ? _guessFromPath(t.path)
          : (title: null, artist: null, track: null);
      final artist = show(t.artist ?? guess.artist ?? 'Unknown Artist');
      final album = show(albumOf(t));
      final albumArtist = t.albumArtist ?? (artistFallback ? t.artist : null);

      final albumKey = [
        album,
        if (fields.contains(AlbumMergeField.albumArtist))
          'k:${albumArtist ?? ''}',
        if (fields.contains(AlbumMergeField.composer)) 'c:${t.composer ?? ''}',
        if (fields.contains(AlbumMergeField.year)) 'j:${t.year ?? ''}',
      ].join('\n');

      var cover = t.cover;
      if (cover == null && artMode != FolderArtMode.never) {
        final dir = path.dirname(t.path);
        if (artMode == FolderArtMode.always ||
            albumsInFolder[dir]?.length == 1) {
          cover = _folderImages[dir];
        }
      }

      // Die Zahl steht je nach Format in Bit oder Kilobit pro Sekunde.
      final rate = t.bitRate;
      final song = Song(
        id: 'local_${t.path.hashCode.abs()}',
        title: show(t.title ??
            guess.title ??
            path.basenameWithoutExtension(t.path)),
        artist: artist,
        artistId: 'local_artist_${artist.hashCode.abs()}',
        album: album,
        albumId: 'local_album_${albumKey.hashCode.abs()}',
        track: t.track ?? guess.track,
        year: t.year,
        genre: t.genre,
        duration: t.duration,
        bitRate: rate != null && rate > 5000 ? rate ~/ 1000 : rate,
        suffix: path.extension(t.path).replaceFirst('.', '').toLowerCase(),
        size: t.size,
        coverArt: cover,
        path: t.path,
        isLocal: true,
        created: DateTime.fromMillisecondsSinceEpoch(t.modified),
      );
      songs.add(song);
      (byAlbum[song.albumId!] ??= []).add((song, t));
      (byArtist[song.artistId!] ??= []).add(song);
    }

    _albums
      ..clear()
      ..addAll(byAlbum.entries.map((e) {
        final first = e.value.first.$1;
        final albumArtists = {
          for (final (_, t) in e.value)
            if (t.albumArtist != null) t.albumArtist!,
        };
        final songArtists = {for (final (s, _) in e.value) s.artist};
        final String? artist;
        if (albumArtists.length == 1) {
          artist = albumArtists.first;
        } else if (songArtists.length == 1 || artistFallback) {
          artist = first.artist;
        } else {
          artist = 'Verschiedene Interpreten';
        }
        return Album(
          id: e.key,
          name: first.album ?? 'Unknown Album',
          artist: artist,
          artistId: first.artistId,
          coverArt: e.value.map((x) => x.$1.coverArt).nonNulls.firstOrNull,
          songCount: e.value.length,
          year: first.year,
          isLocal: true,
        );
      }));
    _artists
      ..clear()
      ..addAll(byArtist.entries.map((e) => Artist(
            id: e.key,
            name: e.value.first.artist ?? 'Unknown Artist',
            albumCount: e.value.map((s) => s.albumId).toSet().length,
            isLocal: true,
          )));
    _songs
      ..clear()
      ..addAll(songs);
    _skipped = skipped;
    _sortLibrary();
  }

  /// Titel, Interpret und Nummer aus Dateinamen und Ordner, wenn Tags fehlen.
  ({String? title, String? artist, int? track}) _guessFromPath(String file) {
    var title = path.basenameWithoutExtension(file);
    String? artist;
    int? track;

    final number = RegExp(r'^(\d{1,2})[.\s]+(.+)$').firstMatch(title);
    if (number != null) {
      track = int.tryParse(number.group(1)!);
      title = number.group(2)!.replaceFirst(RegExp(r'^[-\s]+'), '');
    }
    final dash = title.indexOf(' - ');
    if (dash > 0) {
      artist = title.substring(0, dash).trim();
      title = title.substring(dash + 3).trim();
    } else {
      final folder = path.basename(path.dirname(path.dirname(file)));
      final lower = folder.toLowerCase();
      if (folder.isNotEmpty &&
          folder != '0' &&
          !lower.contains('music') &&
          !lower.contains('download')) {
        artist = folder;
      }
    }
    return (title: title.isEmpty ? null : title, artist: artist, track: track);
  }

  void _buildAlbumsAndArtists() {
    final albumMap = <String, List<Song>>{};
    final artistMap = <String, List<Song>>{};

    for (final song in _songs) {
      final albumKey = song.albumId ?? song.album ?? 'Unknown';
      albumMap.putIfAbsent(albumKey, () => []).add(song);

      final artistKey = song.artistId ?? song.artist ?? 'Unknown';
      artistMap.putIfAbsent(artistKey, () => []).add(song);
    }

    for (final entry in albumMap.entries) {
      final songs = entry.value;
      final firstSong = songs.first;
      _albums.add(
        Album(
          id: entry.key,
          name: firstSong.album ?? 'Unknown Album',
          artist: firstSong.artist ?? 'Unknown Artist',
          artistId: firstSong.artistId,
          coverArt: firstSong.coverArt,
          songCount: songs.length,
          year: firstSong.year,
          isLocal: true,
        ),
      );
    }

    for (final entry in artistMap.entries) {
      final songs = entry.value;
      final firstSong = songs.first;
      final uniqueAlbums = songs.map((s) => s.albumId).toSet();
      _artists.add(
        Artist(
          id: entry.key,
          name: firstSong.artist ?? 'Unknown Artist',
          albumCount: uniqueAlbums.length,
          isLocal: true,
        ),
      );
    }
    _sortLibrary();
  }

  void _sortLibrary() {
    _songs.sort((a, b) {
      final albumCmp = (a.album ?? '').compareTo(b.album ?? '');
      if (albumCmp != 0) return albumCmp;
      final trackA = a.track ?? 9999;
      final trackB = b.track ?? 9999;
      return trackA.compareTo(trackB);
    });

    _albums.sort((a, b) {
      if (a.year != null && b.year != null) {
        final yearCmp = b.year!.compareTo(a.year!);
        if (yearCmp != 0) return yearCmp;
      }
      if (a.year != null && b.year == null) return -1;
      if (a.year == null && b.year != null) return 1;
      return a.name.compareTo(b.name);
    });

    _artists.sort((a, b) => a.name.compareTo(b.name));
  }

  // ---- Angaben der gescannten Dateien -------------------------------------

  Future<File> _tracksFile() async => File(path.join(
      (await getApplicationDocumentsDirectory()).path, 'local_tracks.json'));

  Future<void> _saveTracks() async {
    try {
      final file = await _tracksFile();
      final temp = File('${file.path}.neu');
      await temp.writeAsString(json.encode({
        'tracks': [for (final t in _tracks.values) t.toJson()],
        'images': _folderImages,
        'notFound': {
          for (final e in _notFound.entries) e.key: e.value.name,
        },
      }));
      await temp.rename(file.path);
    } catch (e) {
      debugPrint('Scan-Daten nicht gespeichert: $e');
    }
  }

  Future<void> _loadTracks() async {
    final file = await _tracksFile();
    if (!await file.exists()) return;
    final data = json.decode(await file.readAsString()) as Map<String, dynamic>;
    for (final e in data['tracks'] as List) {
      final t = LocalTrack.fromJson(e as Map<String, dynamic>);
      _tracks[t.path] = t;
    }
    _folderImages.addAll((data['images'] as Map).cast<String, String>());
    final reasons = LocalSkipReason.values.asNameMap();
    for (final e in (data['notFound'] as Map).entries) {
      _notFound[e.key as String] =
          reasons[e.value] ?? LocalSkipReason.missing;
    }
    _buildLibrary();
    notifyListeners();
  }

  /// Löscht abgelegte Cover, die kein Titel mehr verwendet.
  Future<void> _removeUnusedArt() async {
    final dir = _artCacheDir;
    if (dir == null) return;
    final used = {for (final t in _tracks.values) t.cover};
    try {
      await for (final entity in Directory(dir).list()) {
        if (entity is File && !used.contains(entity.path)) {
          await entity.delete();
        }
      }
    } catch (e) {
      debugPrint('Alte Cover: $e');
    }
  }

  // ---- Songtexte und Anzeige ----------------------------------------------

  /// Songtext eines lokalen Titels, eingebettet oder aus der .lrc-Datei; die
  /// bevorzugte Quelle zuerst.
  Future<String?> loadLyrics(Song song) async {
    final file = song.path;
    if (!song.isLocal || file == null || file.isEmpty) return null;
    try {
      return await compute(_readLyrics, (file, preferLrcFile));
    } catch (e) {
      debugPrint('Songtext aus Datei: $e');
      return null;
    }
  }

  Song? _shownSource;
  Song? _shownSong;

  /// Der laufende Titel für Player und Benachrichtigung, auf Wunsch ohne
  /// Webseiten und Ähnliches in den Tags.
  Song? forPlayer(Song? song) {
    if (song == null || !song.isLocal || !hideExtrasCurrent) return song;
    if (!identical(_shownSource, song)) {
      _shownSource = song;
      _shownSong = song.copyWith(
        title: hideTagExtras(song.tagTitle),
        artist: song.artist == null ? null : hideTagExtras(song.artist!),
        album: song.album == null ? null : hideTagExtras(song.album!),
      );
    }
    return _shownSong;
  }

  List<Song> getSongsByAlbum(String albumId) {
    return _songs.where((s) => s.albumId == albumId).toList();
  }

  /// Entfernt einen einzelnen lokalen Song (nachdem seine Datei über
  /// "Dauerhaft löschen" im Song-Optionsmenü von der Festplatte gelöscht
  /// wurde), baut Alben/Interpreten neu auf und aktualisiert den Cache.
  Future<void> removeSongById(String id) async {
    final index = _songs.indexWhere((s) => s.id == id);
    if (index == -1) return;
    final removed = _songs.removeAt(index);
    if (_hasTracks) {
      _tracks.remove(removed.path);
      _buildLibrary();
      await _saveTracks();
    } else {
      _albums.clear();
      _artists.clear();
      _buildAlbumsAndArtists();
    }
    await _cacheLibrary();
    notifyListeners();
  }

  List<Song> getSongsByArtist(String artistId) {
    return _songs.where((s) => s.artistId == artistId).toList();
  }

  List<Album> getAlbumsByArtist(String artistId) {
    final artistSongs = getSongsByArtist(artistId);
    final albumIds = artistSongs.map((s) => s.albumId).toSet();
    return _albums.where((a) => albumIds.contains(a.id)).toList();
  }

  String getStreamUrl(String songId) {
    final song = _songs.firstWhere(
      (s) => s.id == songId,
      orElse: () => throw Exception('Local song not found'),
    );
    return 'file://${song.path}';
  }

  Future<void> _cacheLibrary() async {
    try {
      await _db.clearLocalData();
      await _db.insertSongsBatch(_songs);
      await _db.insertAlbumsBatch(_albums);
      await _db.insertArtistsBatch(_artists);
      await _prefs?.setInt('local_song_count', _songs.length);
    } catch (e) {
      debugPrint('Error caching local library: $e');
    }
  }

  Future<void> _loadCachedLibrary() async {
    try {
      var cachedSongs = await _db.getLocalSongs();

      if (cachedSongs.isEmpty) return;

      if (Platform.isIOS) {
        final docsDir = await getApplicationDocumentsDirectory();
        final musicDirPath = '${docsDir.path}/Music';

        final remapped = <Song>[];
        for (final song in cachedSongs) {
          if (song.path == null) continue;
          final filename = path.basename(song.path!);
          final sandboxPath = '$musicDirPath/$filename';
          if (await File(sandboxPath).exists()) {
            final fixedSong = song.copyWith(
              path: sandboxPath,
              id: 'local_${sandboxPath.hashCode.abs()}',
            );
            remapped.add(fixedSong);
          } else {
            debugPrint(
                'Dropping cached song (file missing in sandbox): $filename');
          }
        }
        if (remapped.isEmpty) return;
        _songs.clear();
        _songs.addAll(remapped);
        _buildAlbumsAndArtists();
        notifyListeners();
        debugPrint(
            'Loaded ${_songs.length} songs from local cache (iOS paths remapped).');

        await _cacheLibrary();
        return;
      }

      _songs.clear();
      _songs.addAll(cachedSongs);
      _buildAlbumsAndArtists();
      notifyListeners();
      debugPrint('Loaded ${_songs.length} songs from local cache (DB).');
    } catch (e) {
      debugPrint('Error loading local music cache, will rescan: $e');
    }
  }

  Future<void> clearLibrary() async {
    _songs.clear();
    _albums.clear();
    _artists.clear();
    _tracks.clear();
    _notFound.clear();
    _folderImages.clear();
    _skipped = {};
    try {
      final file = await _tracksFile();
      if (await file.exists()) await file.delete();
    } catch (_) {}
    await _prefs?.remove('local_song_count');
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final legacyFile = File('${docsDir.path}/local_music_cache.json');
      if (await legacyFile.exists()) await legacyFile.delete();
    } catch (e) {
      debugPrint('Error deleting legacy local music cache: $e');
    }
    try {
      await _db.clearAll();
    } catch (e) {
      debugPrint('Error clearing local DB: $e');
    }

    if (_artCacheDir != null) {
      try {
        final dir = Directory(_artCacheDir!);
        if (await dir.exists()) {
          await for (final entity in dir.list()) {
            await entity.delete();
          }
        }
      } catch (e) {
        debugPrint('Error clearing art cache: $e');
      }
    }
    notifyListeners();
  }
}

List<LocalTrack> _readBatch((List<LocalFileEntry>, String?) args) =>
    readLocalTracks(args.$1, args.$2);

String? _readLyrics((String, bool) args) {
  final (file, lrcFirst) = args;
  return lrcFirst
      ? readLrcFile(file) ?? readEmbeddedLyrics(file)
      : readEmbeddedLyrics(file) ?? readLrcFile(file);
}
