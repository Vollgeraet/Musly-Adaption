import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../models/song.dart';
import '../models/playlist.dart';
import 'subsonic_service.dart';

enum DownloadStatus { queued, downloading, done, failed }

class DownloadLogEntry {
  final Song song;
  final DownloadStatus status;
  const DownloadLogEntry(this.song, this.status);
  DownloadLogEntry copyWith({DownloadStatus? status}) =>
      DownloadLogEntry(song, status ?? this.status);
}

class DownloadState {
  final bool isDownloading;
  final int currentProgress;
  final int totalCount;
  final int downloadedCount;
  final Song? currentSong;
  final List<Song> failedSongs;

  DownloadState({
    this.isDownloading = false,
    this.currentProgress = 0,
    this.totalCount = 0,
    this.downloadedCount = 0,
    this.currentSong,
    this.failedSongs = const [],
  });

  DownloadState copyWith({
    bool? isDownloading,
    int? currentProgress,
    int? totalCount,
    int? downloadedCount,
    Song? currentSong,
    bool clearCurrentSong = false,
    List<Song>? failedSongs,
  }) {
    return DownloadState(
      isDownloading: isDownloading ?? this.isDownloading,
      currentProgress: currentProgress ?? this.currentProgress,
      totalCount: totalCount ?? this.totalCount,
      downloadedCount: downloadedCount ?? this.downloadedCount,
      currentSong: clearCurrentSong ? null : (currentSong ?? this.currentSong),
      failedSongs: failedSongs ?? this.failedSongs,
    );
  }
}

class OfflineService {
  static final OfflineService _instance = OfflineService._internal();
  factory OfflineService() => _instance;
  OfflineService._internal();

  SharedPreferences? _prefs;
  String? _offlineDir;

  bool _offlineMode = false;
  bool get isOfflineMode => _offlineMode;
  void setOfflineMode(bool value) => _offlineMode = value;

  final ValueNotifier<DownloadState> downloadState = ValueNotifier(
    DownloadState(),
  );

  final ValueNotifier<Set<String>> downloadedSongIds = ValueNotifier({});

  final ValueNotifier<List<DownloadLogEntry>> downloadLog = ValueNotifier([]);

  bool _isBackgroundDownloadActive = false;

  static const String _keyDownloadedSongs = 'offline_downloaded_songs';
  static const String _keyPendingScrobbles = 'pending_scrobbles';
  static const String _keyExpectedSizes = 'offline_expected_sizes';
  static const String _keyQueuedPlaylists = 'offline_queued_playlists';
  static const String _keyQueuedPlaylistData = 'offline_queued_playlist_data';
  static const String _keyDownloadedPlaylists = 'offline_downloaded_playlists';
  static const String _keyParallelDownloads = 'parallel_downloads_count';
  static const String _keyKeepScreenOn = 'offline_keep_screen_on';
  static const String _keyCustomDownloadPath = 'offline_custom_download_path';
  static const String _keyExportedFiles = 'offline_exported_files';

  static const int _defaultParallelDownloads = 3;
  static const int _maxParallelDownloads = 5;

  Map<String, int> _expectedSizes = {};

  /// Songs, die über "Song herunterladen" als Originaldatei (mit Originalname
  /// und -endung) gespeichert wurden: Song-ID -> Dateiname im Download-Ordner.
  /// Diese Dateien gehören NICHT zum Offline-Cache der App (kein <id>.mp3).
  Map<String, String> _exportedFiles = {};

  final ValueNotifier<Set<String>> queuedPlaylistIds = ValueNotifier({});

  final ValueNotifier<Set<String>> downloadedPlaylistIds = ValueNotifier({});

  Map<String, List<Map<String, dynamic>>> _queuedPlaylistData = {};

  final List<({String playlistId, List<Song> songs, SubsonicService service})>
      _downloadQueue = [];
  bool _queueProcessorRunning = false;
  String? _activePlaylistId;

  String? getCustomDownloadPath() {
    return _prefs?.getString(_keyCustomDownloadPath);
  }

  Future<void> setCustomDownloadPath(String? customPath) async {
    _prefs ??= await SharedPreferences.getInstance();
    if (customPath != null && customPath.isNotEmpty) {
      await _prefs!.setString(_keyCustomDownloadPath, customPath);
      _offlineDir = customPath;
    } else {
      await _prefs!.remove(_keyCustomDownloadPath);
      final dir = await getApplicationDocumentsDirectory();
      _offlineDir = '${dir.path}/offline_music';
    }
    final offlineDirectory = Directory(_offlineDir!);
    if (!await offlineDirectory.exists()) {
      await offlineDirectory.create(recursive: true);
    }
    await initialize();
  }

  Future<void> initialize() async {
    _prefs ??= await SharedPreferences.getInstance();
    final customPath = _prefs?.getString(_keyCustomDownloadPath);
    if (customPath != null &&
        customPath.isNotEmpty &&
        Directory(customPath).existsSync()) {
      _offlineDir = customPath;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      _offlineDir = '${dir.path}/offline_music';
    }

    final offlineDirectory = Directory(_offlineDir!);
    if (!await offlineDirectory.exists()) {
      await offlineDirectory.create(recursive: true);
    }

    final sizesJson = _prefs?.getString(_keyExpectedSizes);
    if (sizesJson != null) {
      try {
        final raw = json.decode(sizesJson) as Map<String, dynamic>;
        _expectedSizes = raw.map((k, v) => MapEntry(k, v as int));
      } catch (_) {}
    }

    final exportedJson = _prefs?.getString(_keyExportedFiles);
    if (exportedJson != null) {
      try {
        final raw = json.decode(exportedJson) as Map<String, dynamic>;
        _exportedFiles = raw.map((k, v) => MapEntry(k, v.toString()));
      } catch (_) {}
    }

    final prefsIds = getDownloadedSongIds().toSet();

    final diskIds = <String>{};
    final offDir = Directory(_offlineDir!);
    if (await offDir.exists()) {
      await for (final entity in offDir.list()) {
        if (entity is File && entity.path.endsWith('.mp3')) {
          // Exportierte Originaldateien sind keine Offline-Cache-Einträge.
          if (_exportedFiles.values.contains(entity.path.split('/').last)) {
            continue;
          }
          final songId = entity.path.split('/').last.replaceAll('.mp3', '');
          if (_isFileValid(songId, entity)) diskIds.add(songId);
        }
      }
    }

    // Nur Songs behalten, deren Datei wirklich noch existiert (z. B. weil sie
    // im Dateimanager gelöscht oder in einen anderen Ordner verschoben wurde).
    // Sonst würde die Wiedergabe auf eine fehlende Datei zeigen statt zu
    // streamen.
    final merged = {...prefsIds, ...diskIds}
        .where((id) => File(_getSongPath(id)).existsSync())
        .toSet();
    if (merged.length != prefsIds.length || !merged.containsAll(prefsIds)) {
      await _prefs?.setStringList(_keyDownloadedSongs, merged.toList());
    }
    downloadedSongIds.value = merged;

    final queuedIds = _prefs?.getStringList(_keyQueuedPlaylists) ?? [];
    final queuedDataJson = _prefs?.getString(_keyQueuedPlaylistData);
    if (queuedDataJson != null) {
      try {
        final raw = json.decode(queuedDataJson) as Map<String, dynamic>;
        _queuedPlaylistData = raw.map(
          (k, v) => MapEntry(k, (v as List).cast<Map<String, dynamic>>()),
        );
      } catch (_) {}
    }
    queuedPlaylistIds.value = queuedIds.toSet();

    final downloadedPlaylistList =
        _prefs?.getStringList(_keyDownloadedPlaylists) ?? [];
    downloadedPlaylistIds.value = downloadedPlaylistList.toSet();

    await _checkAndUnmarkCompleted(merged);
  }

  Future<void> _checkAndUnmarkCompleted(Set<String> presentIds) async {
    final nowDone = <String>{};
    for (final playlistId in queuedPlaylistIds.value) {
      final data = _queuedPlaylistData[playlistId];
      if (data == null || data.isEmpty) continue;
      final songIds = data
          .map((s) => s['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty);
      if (songIds.every(presentIds.contains)) nowDone.add(playlistId);
    }
    if (nowDone.isEmpty) return;
    for (final id in nowDone) {
      _queuedPlaylistData.remove(id);
    }
    queuedPlaylistIds.value = queuedPlaylistIds.value.difference(nowDone);
    downloadedPlaylistIds.value = {...downloadedPlaylistIds.value, ...nowDone};
    await _prefs?.setStringList(
        _keyQueuedPlaylists, queuedPlaylistIds.value.toList());
    await _prefs?.setString(
        _keyQueuedPlaylistData, json.encode(_queuedPlaylistData));
    await _prefs?.setStringList(
        _keyDownloadedPlaylists, downloadedPlaylistIds.value.toList());
  }

  Future<void> queuePlaylistDownload(
    String playlistId,
    List<Song> songs,
    SubsonicService subsonicService,
  ) async {
    if (_offlineDir == null) await initialize();

    _queuedPlaylistData[playlistId] = songs.map((s) => s.toJson()).toList();
    queuedPlaylistIds.value = {...queuedPlaylistIds.value, playlistId};
    await _prefs?.setStringList(
        _keyQueuedPlaylists, queuedPlaylistIds.value.toList());
    await _prefs?.setString(
        _keyQueuedPlaylistData, json.encode(_queuedPlaylistData));

    final missing = songs.where((s) => !isSongDownloaded(s.id)).toList();
    if (missing.isEmpty) {
      await _checkAndUnmarkCompleted(downloadedSongIds.value);
      return;
    }

    _downloadQueue.add(
        (playlistId: playlistId, songs: missing, service: subsonicService));
    _startQueueProcessor();
  }

  void _startQueueProcessor() {
    if (_queueProcessorRunning) return;
    _queueProcessorRunning = true;
    _processQueue();
  }

  Future<void> _processQueue() async {
    while (_downloadQueue.isNotEmpty) {
      final entry = _downloadQueue.removeAt(0);
      _activePlaylistId = entry.playlistId;
      await startBackgroundDownload(entry.songs, entry.service);
      _activePlaylistId = null;

      final playlistData = _queuedPlaylistData[entry.playlistId];
      if (playlistData != null && playlistData.isNotEmpty) {
        final presentIds = downloadedSongIds.value;
        final allDone = playlistData.every(
          (s) => presentIds.contains(s['id']?.toString() ?? ''),
        );
        if (allDone) {
          downloadedPlaylistIds.value = {
            ...downloadedPlaylistIds.value,
            entry.playlistId
          };
          await _prefs?.setStringList(
              _keyDownloadedPlaylists, downloadedPlaylistIds.value.toList());
        }
      }

      _queuedPlaylistData.remove(entry.playlistId);
      queuedPlaylistIds.value =
          queuedPlaylistIds.value.difference({entry.playlistId});
      await _prefs?.setStringList(
          _keyQueuedPlaylists, queuedPlaylistIds.value.toList());
      await _prefs?.setString(
          _keyQueuedPlaylistData, json.encode(_queuedPlaylistData));
    }
    _queueProcessorRunning = false;
  }

  Future<void> resumeIncompleteDownloads(
      SubsonicService subsonicService) async {
    if (_queuedPlaylistData.isEmpty) return;
    for (final entry in _queuedPlaylistData.entries) {
      final missing = entry.value
          .map((s) => Song.fromJson(s))
          .where((s) => !isSongDownloaded(s.id))
          .toList();
      if (missing.isEmpty) continue;
      _downloadQueue.add(
          (playlistId: entry.key, songs: missing, service: subsonicService));
    }
    if (_downloadQueue.isNotEmpty) _startQueueProcessor();
  }

  bool _isFileValid(String songId, File file) {
    try {
      final len = file.lengthSync();
      final expected = _expectedSizes[songId];
      if (expected != null && expected > 0) {
        return len >= expected;
      }
      return len >= 65536;
    } catch (_) {
      return false;
    }
  }

  Future<void> _persistExpectedSize(String songId, int bytes) async {
    _expectedSizes[songId] = bytes;
    await _prefs?.setString(_keyExpectedSizes, json.encode(_expectedSizes));
  }

  static String _sanitizeId(String id) {
    return id.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
  }

  String _getSongPath(String songId) {
    return '$_offlineDir/${_sanitizeId(songId)}.mp3';
  }

  String _getLyricsPath(String songId) {
    return '$_offlineDir/${_sanitizeId(songId)}.lyrics.json';
  }

  String _getCoverArtPath(String songId) {
    return '$_offlineDir/${_sanitizeId(songId)}.jpg';
  }

  String _getCoverArtByArtIdPath(String coverArtId) {
    return '$_offlineDir/art_${_sanitizeId(coverArtId)}.jpg';
  }

  String? getLocalCoverArtPath(String songId) {
    if (_offlineDir == null) return null;
    final path = _getCoverArtPath(songId);
    if (File(path).existsSync()) return path;
    return null;
  }

  String? getLocalCoverArtPathByCoverArtId(String? coverArtId) {
    if (_offlineDir == null || coverArtId == null || coverArtId.isEmpty) {
      return null;
    }
    final path = _getCoverArtByArtIdPath(coverArtId);
    if (File(path).existsSync()) {
      return path;
    }
    return null;
  }

  Future<void> saveLyrics(String songId, Map<String, dynamic> data) async {
    if (_offlineDir == null) await initialize();
    try {
      await File(_getLyricsPath(songId)).writeAsString(jsonEncode(data));
    } catch (e) {
      debugPrint('Error saving lyrics: $e');
    }
  }

  Future<Map<String, dynamic>?> getLocalLyrics(String songId) async {
    if (_offlineDir == null) await initialize();
    try {
      final file = File(_getLyricsPath(songId));
      if (!file.existsSync()) return null;
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>?;
    } catch (e) {
      return null;
    }
  }

  bool isSongDownloaded(String songId) {
    return downloadedSongIds.value.contains(songId);
  }

  List<String> getDownloadedSongIds() {
    return _prefs?.getStringList(_keyDownloadedSongs) ?? [];
  }

  int getDownloadedCount() {
    return getDownloadedSongIds().length;
  }

  Future<int> getDownloadedSize() async {
    if (_offlineDir == null) return 0;

    int totalSize = 0;
    final dir = Directory(_offlineDir!);
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File) {
          totalSize += await entity.length();
        }
      }
    }
    return totalSize;
  }

  String formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  (int, int) getPlaylistDownloadStatus(List<Song> songs) {
    final ids = downloadedSongIds.value;
    final downloaded = songs.where((s) => ids.contains(s.id)).length;
    return (downloaded, songs.length);
  }

  Future<bool> downloadSong(
    Song song,
    SubsonicService subsonicService, {
    Function(double progress)? onProgress,
  }) async {
    if (_offlineDir == null) await initialize();

    if (song.size != null && song.size! > 0) {
      await _persistExpectedSize(song.id, song.size!);
    }

    final filePath = _getSongPath(song.id);
    // Temp-Datei im App-eigenen Cache, NICHT neben der Zieldatei: Bei einem
    // eigenen Download-Pfad (z. B. /storage/emulated/0/Music/...) erlaubt
    // Android (Scoped Storage) nur Medien-Endungen; eine ".part"-Datei dort
    // scheitert mit "Operation not permitted".
    final tmpDir = await getTemporaryDirectory();
    final tmpPath = '${tmpDir.path}/${_sanitizeId(song.id)}.download';
    try {
      final url = subsonicService.getDownloadUrl(song.id);

      final dio = Dio();
      // Erst in die Temp-Datei laden und nach erfolgreicher Prüfung ans Ziel
      // kopieren: So bleibt bei einem Abbruch oder Fehlschlag eines erneuten
      // Downloads die vorhandene Datei intakt.
      await dio.download(
        url,
        tmpPath,
        onReceiveProgress: (received, total) {
          if (total > 0 && onProgress != null) {
            onProgress(received / total);
          }
        },
      );

      // Datei selbst prüfen: Die ID steht zu diesem Zeitpunkt noch nicht in
      // downloadedSongIds (wird erst weiter unten eingetragen), deshalb darf
      // hier nicht isSongDownloaded() verwendet werden.
      if (!_isFileValid(song.id, File(tmpPath))) {
        throw Exception('Downloaded file for ${song.id} failed size check');
      }
      // copy statt rename: Cache und Ziel können auf verschiedenen
      // Dateisystemen liegen (rename würde dann fehlschlagen).
      await File(tmpPath).copy(filePath);
      try {
        await File(tmpPath).delete();
      } catch (_) {}
      final downloadedIds = getDownloadedSongIds();
      if (!downloadedIds.contains(song.id)) {
        downloadedIds.add(song.id);
        await _prefs?.setStringList(_keyDownloadedSongs, downloadedIds);
      }

      downloadedSongIds.value = {...downloadedSongIds.value, song.id};

      try {
        if (song.coverArt != null) {
          final coverUrl =
              subsonicService.getCoverArtUrl(song.coverArt, size: 600);
          if (coverUrl.isNotEmpty) {
            final dioCover = Dio();
            final songCoverPath = _getCoverArtPath(song.id);
            await dioCover.download(coverUrl, songCoverPath);

            final artIdPath = _getCoverArtByArtIdPath(song.coverArt!);
            if (!File(artIdPath).existsSync()) {
              await File(songCoverPath).copy(artIdPath);
            }
          }
        }
      } catch (e) {
        debugPrint('Error downloading cover art for ${song.title}: $e');
      }
      try {
        final lyricsMap = <String, dynamic>{};
        final syncedLyrics = await subsonicService.getLyricsBySongId(song.id);
        if (syncedLyrics != null) lyricsMap['lyricsList'] = syncedLyrics;
        final plainLyrics = await subsonicService.getLyrics(
          artist: song.artist,
          title: song.tagTitle,
        );
        if (plainLyrics != null) lyricsMap['lyrics'] = plainLyrics;
        if (lyricsMap.isNotEmpty) await saveLyrics(song.id, lyricsMap);
      } catch (e) {
        debugPrint('Error downloading lyrics for ${song.title}: $e');
      }

      return true;
    } catch (e) {
      try {
        final tmp = File(tmpPath);
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      debugPrint('Error downloading song: $e');
      return false;
    }
  }

  /// Wurde der Song schon als Originaldatei in den Download-Ordner geladen
  /// (und liegt die Datei noch dort)?
  bool isSongExported(Song song) {
    final dir = _offlineDir;
    final name = _exportedFiles[song.id];
    if (dir == null || name == null) return false;
    return File('$dir/$name').existsSync();
  }

  static String _safeFileName(String name) {
    var n = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
    n = n.replaceFirst(RegExp(r'^\.+'), '_');
    return n.isEmpty ? 'song' : n;
  }

  /// Lädt die Originaldatei des Songs unverändert in den Download-Ordner:
  /// Dateiname und Endung wie auf dem Server (z. B. "01 - Titel.flac"),
  /// kein Transcoding, keine Umbenennung auf .mp3. Der Name kommt vom
  /// echten Dateipfad, den Navidrome mit "Report Real Path" liefert.
  /// Gibt den gespeicherten Dateinamen zurück, bei Fehlern null.
  Future<String?> exportSongOriginal(
    Song song,
    SubsonicService subsonicService, {
    Function(double progress)? onProgress,
  }) async {
    if (_offlineDir == null) await initialize();
    final dirPath = _offlineDir!;

    String? remotePath;
    try {
      remotePath = await subsonicService.fetchSongPath(song.id);
    } catch (_) {}
    if (remotePath == null || remotePath.isEmpty) remotePath = song.path;

    // Temp-Datei im App-Cache (siehe Hinweis bei downloadSong).
    final tmpDir = await getTemporaryDirectory();
    final tmpPath = '${tmpDir.path}/${_sanitizeId(song.id)}.export';
    try {
      final response = await Dio().download(
        subsonicService.getDownloadUrl(song.id),
        tmpPath,
        onReceiveProgress: (received, total) {
          if (total > 0 && onProgress != null) onProgress(received / total);
        },
      );

      final len = await File(tmpPath).length();
      final expected = song.size;
      if (len == 0 || (expected != null && expected > 0 && len < expected)) {
        throw Exception('Download unvollständig ($len von $expected Bytes)');
      }

      String? name;
      if (remotePath != null && remotePath.isNotEmpty) {
        name = remotePath.split(RegExp(r'[\\/]')).last;
      }
      if (name == null || name.isEmpty) {
        final cd = response.headers.value('content-disposition');
        final m = cd == null
            ? null
            : RegExp(r'filename="?([^";]+)"?', caseSensitive: false)
                .firstMatch(cd);
        name = m?.group(1);
      }
      if (name == null || name.isEmpty) {
        name = '${song.artist ?? 'Unbekannt'} - ${song.tagTitle}'
            '.${song.suffix ?? 'mp3'}';
      }
      final safe = _safeFileName(name);

      // Gleichen Namen nur überschreiben, wenn es unsere eigene frühere
      // Datei zu diesem Song ist; sonst "Name (2).ext" usw.
      final own = _exportedFiles[song.id];
      var finalName = safe;
      if (finalName != own && File('$dirPath/$finalName').existsSync()) {
        final dot = safe.lastIndexOf('.');
        final base = dot > 0 ? safe.substring(0, dot) : safe;
        final ext = dot > 0 ? safe.substring(dot) : '';
        var i = 2;
        do {
          finalName = '$base ($i)$ext';
          i++;
        } while (finalName != own && File('$dirPath/$finalName').existsSync());
      }

      await File(tmpPath).copy('$dirPath/$finalName');
      try {
        await File(tmpPath).delete();
      } catch (_) {}

      _exportedFiles[song.id] = finalName;
      await _prefs?.setString(_keyExportedFiles, json.encode(_exportedFiles));
      return finalName;
    } catch (e) {
      try {
        final tmp = File(tmpPath);
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      debugPrint('Error exporting song: $e');
      return null;
    }
  }

  Future<void> downloadSongs(
    List<Song> songs,
    SubsonicService subsonicService, {
    Function(int current, int total)? onProgress,
    Function(Song song, bool success)? onSongComplete,
    Function()? onComplete,
  }) async {
    if (_offlineDir == null) await initialize();

    for (int i = 0; i < songs.length; i++) {
      final song = songs[i];

      if (isSongDownloaded(song.id)) {
        onProgress?.call(i + 1, songs.length);
        onSongComplete?.call(song, true);
        continue;
      }

      final success = await downloadSong(song, subsonicService);
      onProgress?.call(i + 1, songs.length);
      onSongComplete?.call(song, success);
    }

    onComplete?.call();
  }

  int getParallelDownloadsCount() {
    return _prefs?.getInt(_keyParallelDownloads) ?? _defaultParallelDownloads;
  }

  Future<void> setParallelDownloadsCount(int count) async {
    if (_prefs == null) await initialize();
    final clampedCount = count.clamp(1, _maxParallelDownloads);
    await _prefs?.setInt(_keyParallelDownloads, clampedCount);
  }

  Future<void> setKeepScreenOn(bool value) async {
    if (_prefs == null) await initialize();
    await _prefs?.setBool(_keyKeepScreenOn, value);
  }

  bool getKeepScreenOn() {
    return _prefs?.getBool(_keyKeepScreenOn) ?? true;
  }

  Future<void> startBackgroundDownload(
    List<Song> songs,
    SubsonicService subsonicService, {
    int? parallelCount,
  }) async {
    if (_isBackgroundDownloadActive) {
      debugPrint('Background download already in progress');
      return;
    }

    _isBackgroundDownloadActive = true;
    final alreadyDownloadedCount = getDownloadedCount();
    final concurrentDownloads = parallelCount ?? getParallelDownloadsCount();
    final keepScreenOn = getKeepScreenOn();

    if (keepScreenOn && !kIsWeb) {
      try {
        await WakelockPlus.enable();
        debugPrint('Wake lock enabled for library download');
      } catch (e) {
        debugPrint('Failed to enable wake lock: $e');
      }
    }

    downloadLog.value =
        songs.map((s) => DownloadLogEntry(s, DownloadStatus.queued)).toList();

    downloadState.value = DownloadState(
      isDownloading: true,
      currentProgress: 0,
      totalCount: songs.length,
      downloadedCount: alreadyDownloadedCount,
      failedSongs: [],
    );

    if (_offlineDir == null) await initialize();

    try {
      final pendingSongs = songs.where((s) => !isSongDownloaded(s.id)).toList();
      int completedCount = songs.length - pendingSongs.length;

      for (int i = 0; i < pendingSongs.length; i += concurrentDownloads) {
        if (!_isBackgroundDownloadActive) {
          break;
        }

        final batch = pendingSongs.skip(i).take(concurrentDownloads).toList();

        final downloadFutures = batch.asMap().entries.map((entry) async {
          final batchIdx = entry.key;
          final song = entry.value;
          if (!_isBackgroundDownloadActive) return false;

          final logIdx = i + batchIdx;
          _updateLogEntry(logIdx, DownloadStatus.downloading);

          final success = await downloadSong(song, subsonicService);
          completedCount++;

          _updateLogEntry(
              logIdx, success ? DownloadStatus.done : DownloadStatus.failed);

          final newDownloadedCount = getDownloadedCount();
          final newFailed = success
              ? downloadState.value.failedSongs
              : [...downloadState.value.failedSongs, song];

          downloadState.value = downloadState.value.copyWith(
            currentProgress: completedCount,
            downloadedCount: newDownloadedCount,
            failedSongs: newFailed,
          );

          if (!success) {
            debugPrint('Failed to download song: ${song.title}');
          }
          return success;
        }).toList();

        await Future.wait(downloadFutures);
      }
    } catch (e) {
      debugPrint('Error during background download: $e');
    }

    final toRetry = List<Song>.from(downloadState.value.failedSongs);
    if (toRetry.isNotEmpty && _isBackgroundDownloadActive) {
      debugPrint('Retrying ${toRetry.length} failed song(s)...');
      final retryFailed = <Song>[];
      for (final song in toRetry) {
        if (!_isBackgroundDownloadActive) break;
        final success = await downloadSong(song, subsonicService);
        if (!success) retryFailed.add(song);
      }
      downloadState.value = downloadState.value.copyWith(
        failedSongs: retryFailed,
      );
    }

    if (!kIsWeb) {
      try {
        await WakelockPlus.disable();
        debugPrint('Wake lock disabled after download');
      } catch (e) {
        debugPrint('Failed to disable wake lock: $e');
      }
    }

    _isBackgroundDownloadActive = false;
    downloadState.value = downloadState.value.copyWith(
      isDownloading: false,
      clearCurrentSong: true,
    );
  }

  void _updateLogEntry(int index, DownloadStatus status) {
    final log = List<DownloadLogEntry>.from(downloadLog.value);
    if (index < log.length) {
      log[index] = log[index].copyWith(status: status);
      downloadLog.value = log;
    }
  }

  void cancelBackgroundDownload() {
    _isBackgroundDownloadActive = false;
    downloadState.value = downloadState.value.copyWith(
      isDownloading: false,
      clearCurrentSong: true,
    );
  }

  Future<void> cancelPlaylistDownload(String playlistId) async {
    _downloadQueue.removeWhere((e) => e.playlistId == playlistId);

    if (_isBackgroundDownloadActive && _activePlaylistId == playlistId) {
      cancelBackgroundDownload();
    }
    queuedPlaylistIds.value = queuedPlaylistIds.value.difference({playlistId});
    downloadedPlaylistIds.value =
        downloadedPlaylistIds.value.difference({playlistId});
    _queuedPlaylistData.remove(playlistId);
    await _prefs?.setStringList(
        _keyQueuedPlaylists, queuedPlaylistIds.value.toList());
    await _prefs?.setStringList(
        _keyDownloadedPlaylists, downloadedPlaylistIds.value.toList());
    await _prefs?.setString(
        _keyQueuedPlaylistData, json.encode(_queuedPlaylistData));
  }

  Future<void> deletePlaylistDownloads(List<Song> songs) async {
    for (final song in songs) {
      await deleteSong(song.id);
    }
  }

  bool get isBackgroundDownloadActive => _isBackgroundDownloadActive;

  Future<void> downloadPlaylist(
    Playlist playlist,
    SubsonicService subsonicService, {
    Function(int current, int total)? onProgress,
    Function()? onComplete,
  }) async {
    final songs = playlist.songs ?? [];
    await downloadSongs(
      songs,
      subsonicService,
      onProgress: onProgress,
      onComplete: onComplete,
    );
  }

  Future<bool> deleteSong(String songId) async {
    if (_offlineDir == null) return false;

    try {
      final file = File(_getSongPath(songId));
      if (await file.exists()) {
        await file.delete();
      }
      final lyricsFile = File(_getLyricsPath(songId));
      if (await lyricsFile.exists()) {
        await lyricsFile.delete();
      }
      final coverArtFile = File(_getCoverArtPath(songId));
      if (await coverArtFile.exists()) {
        await coverArtFile.delete();
      }

      final downloadedIds = getDownloadedSongIds();
      downloadedIds.remove(songId);
      await _prefs?.setStringList(_keyDownloadedSongs, downloadedIds);
      downloadedSongIds.value = {...downloadedSongIds.value}..remove(songId);
      _expectedSizes.remove(songId);
      await _prefs?.setString(_keyExpectedSizes, json.encode(_expectedSizes));

      return true;
    } catch (e) {
      debugPrint('Error deleting song: $e');
      return false;
    }
  }

  Future<void> deleteAllDownloads() async {
    if (_offlineDir == null) return;

    if (_isBackgroundDownloadActive) {
      cancelBackgroundDownload();
      _activePlaylistId = null;
    }
    _downloadQueue.clear();

    try {
      final dir = Directory(_offlineDir!);
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is File) {
            await entity.delete();
          }
        }
      }

      await _prefs?.setStringList(_keyDownloadedSongs, []);
      await _prefs?.remove(_keyExpectedSizes);
      await _prefs?.remove(_keyQueuedPlaylists);
      await _prefs?.remove(_keyQueuedPlaylistData);
      await _prefs?.remove(_keyDownloadedPlaylists);
      _expectedSizes = {};
      _queuedPlaylistData = {};
      _downloadQueue.clear();
      queuedPlaylistIds.value = {};
      downloadedPlaylistIds.value = {};
      downloadedSongIds.value = {};
    } catch (e) {
      debugPrint('Error deleting all downloads: $e');
    }
  }

  String? getLocalPath(String songId) {
    if (isSongDownloaded(songId)) {
      final path = _getSongPath(songId);
      if (File(path).existsSync()) return path;
      // Datei ist weg: Eintrag verwerfen, damit gestreamt wird.
      _forgetMissingSong(songId);
    }
    return null;
  }

  void _forgetMissingSong(String songId) {
    final ids = {...downloadedSongIds.value}..remove(songId);
    downloadedSongIds.value = ids;
    _expectedSizes.remove(songId);
    _prefs?.setStringList(_keyDownloadedSongs, ids.toList());
    _prefs?.setString(_keyExpectedSizes, json.encode(_expectedSizes));
  }

  Future<void> queueScrobble(String songId, {bool submission = true}) async {
    if (_prefs == null) await initialize();
    final scrobbles = _getPendingScrobbles();
    scrobbles.add({
      'id': songId,
      'submission': submission ? 'true' : 'false',
      'time': DateTime.now().millisecondsSinceEpoch.toString(),
    });
    await _prefs!.setString(_keyPendingScrobbles, json.encode(scrobbles));
    debugPrint(
      'Scrobble queued for $songId (submission=$submission). Total pending: ${scrobbles.length}',
    );
  }

  List<Map<String, String>> _getPendingScrobbles() {
    final raw = _prefs?.getString(_keyPendingScrobbles);
    if (raw == null) return [];
    try {
      final list = json.decode(raw) as List;
      return list.map((e) => Map<String, String>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  int getPendingScrobbleCount() => _getPendingScrobbles().length;

  Future<void> flushPendingScrobbles(SubsonicService subsonicService) async {
    if (_prefs == null) await initialize();
    final pending = _getPendingScrobbles();
    if (pending.isEmpty) return;

    debugPrint('Flushing ${pending.length} pending scrobble(s)...');
    final remaining = <Map<String, String>>[];
    for (final scrobble in pending) {
      try {
        await subsonicService.scrobble(
          scrobble['id']!,
          submission: scrobble['submission'] == 'true',
        );
      } catch (e) {
        debugPrint('Scrobble flush failed for ${scrobble['id']}: $e');
        remaining.add(scrobble);
      }
    }

    if (remaining.isEmpty) {
      await _prefs!.remove(_keyPendingScrobbles);
      debugPrint('All pending scrobbles flushed successfully.');
    } else {
      await _prefs!.setString(_keyPendingScrobbles, json.encode(remaining));
      debugPrint('${remaining.length} scrobble(s) still pending after flush.');
    }
  }

  String getPlayableUrl(Song song, SubsonicService subsonicService) {
    if (song.isLocal == true && song.path != null) {
      return 'file://${song.path}';
    }

    final localPath = getLocalPath(song.id);
    if (localPath != null) {
      return 'file://$localPath';
    }
    return subsonicService.getStreamUrl(song.id);
  }
}
