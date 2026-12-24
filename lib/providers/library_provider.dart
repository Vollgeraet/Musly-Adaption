import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../services/audio_handler.dart';
import '../services/local_music_service.dart';
import '../services/services.dart';
import '../widgets/common/album_artwork.dart';

class LibraryProvider extends ChangeNotifier {
  final SubsonicService _subsonicService;
  final MuslyAudioHandler _audioHandler;

  bool _localOnlyMode = false;
  bool _serverOfflineMode = false;
  bool _mergeLocalLibrary = false;
  LocalMusicService? _localMusicService;
  final LibraryDatabaseService _db = LibraryDatabaseService();

  List<Artist> _artists = [];
  List<Album> _recentAlbums = [];
  List<Album> _frequentAlbums = [];
  List<Album> _newestAlbums = [];
  List<Album> _randomAlbums = [];
  List<Playlist> _playlists = [];
  List<Song> _randomSongs = [];
  List<String> _genres = [];
  List<Genre> _richGenres = [];
  SearchResult? _starred;

  List<Album> _cachedAllAlbums = [];
  List<Song> _cachedAllSongs = [];
  List<Playlist> _cachedPlaylists = [];
  DateTime? _lastCacheUpdate;

  bool _isLoading = false;
  bool _isInitialized = false;
  String? _error;

  static const String _playlistsCacheKey = 'cached_playlists';
  static const String _artistsCacheKey = 'cached_artists';
  static const String _lastUpdateKey = 'last_cache_update';

  LibraryProvider(this._subsonicService, this._audioHandler) {
    _audioHandler.onGetRecentSongs = _recentSongsForAuto;
    _audioHandler.onGetLibraryAlbums = _albumsForAuto;
    _audioHandler.onGetLibraryArtists = _artistsForAuto;
    _audioHandler.onGetLibraryPlaylists = _playlistsForAuto;
    _audioHandler.onIsYoutubeMode = () => _subsonicService.isYoutube;
  }

  SubsonicService get subsonicService => _subsonicService;
  bool get isLocalOnlyMode => _localOnlyMode;
  bool get isServerOfflineMode => _serverOfflineMode;
  bool get mergeLocalLibrary => _mergeLocalLibrary;

  static const _mergeKey = 'merge_local_library';

  /// 1.29.0: Wird gespeichert; vorher war der Schalter nach jedem Start aus.
  void _saveMerge() {
    final value = _mergeLocalLibrary;
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool(_mergeKey, value))
        .catchError((_) => false);
  }

  /// Stellt "Lokale Musik zusammenführen" beim Start wieder her.
  Future<void> restoreLocalMerge(LocalMusicService service) async {
    final prefs = await SharedPreferences.getInstance();
    if (_localOnlyMode || _mergeLocalLibrary) return;
    if (prefs.getBool(_mergeKey) != true) return;
    _localMusicService?.removeListener(_onLocalMusicServiceChanged);
    _localMusicService = service;
    _mergeLocalLibrary = true;
    service.addListener(_onLocalMusicServiceChanged);
    notifyListeners();
    await service.scanOnStart();
  }
  List<Album> get recentAlbums => _recentAlbums;
  List<Album> get frequentAlbums => _frequentAlbums;
  List<Album> get newestAlbums => _newestAlbums;
  List<Album> get randomAlbums => _randomAlbums;
  List<Playlist> get playlists => _playlists;
  List<Song> get randomSongs => _randomSongs;
  List<String> get genres => _genres;
  List<Genre> get richGenres => _richGenres;
  SearchResult? get starred => _starred;
  bool get isLoading => _isLoading;
  bool get isInitialized => _isInitialized;
  String? get error => _error;

  void setLocalMusicService(
    LocalMusicService service, {
    bool mergeWithServer = false,
  }) {
    _localMusicService?.removeListener(_onLocalMusicServiceChanged);
    _localMusicService = service;
    _localOnlyMode = !mergeWithServer;
    _mergeLocalLibrary = mergeWithServer;
    _isInitialized = false;
    service.addListener(_onLocalMusicServiceChanged);
    if (mergeWithServer) {
      _saveMerge();
      _onLocalMusicServiceChanged();
    }
  }

  void _onLocalMusicServiceChanged() {
    if (_localMusicService == null || _localMusicService!.isScanning) return;

    if (_localOnlyMode) {
      _cachedAllSongs = List.from(_localMusicService!.songs);
      _cachedAllAlbums = List.from(_localMusicService!.albums);
      _artists = List.from(_localMusicService!.artists);
      _randomSongs = _cachedAllSongs.take(50).toList();
      _recentAlbums = _cachedAllAlbums.take(20).toList();
      _isInitialized = true;
      _isLoading = false;
      notifyListeners();
    } else if (_mergeLocalLibrary) {
      _songsRevision++;
      notifyListeners();
    }
  }

  void setMergeLocalLibrary(bool enabled) {
    if (_mergeLocalLibrary == enabled) return;
    _mergeLocalLibrary = enabled;
    _saveMerge();
    notifyListeners();
  }

  void setLocalOnlyMode(bool enabled) {
    if (!enabled && _localOnlyMode) {
      _localMusicService?.removeListener(_onLocalMusicServiceChanged);
      _localMusicService = null;
      _cachedAllSongs = [];
      _cachedAllAlbums = [];
      _artists = [];
      _randomSongs = [];
      _recentAlbums = [];
      _playlists = [];
      _cachedPlaylists = [];
    }
    _localOnlyMode = enabled;
    _isInitialized = false;
    notifyListeners();
  }

  void setServerOfflineMode(bool offline) {
    _serverOfflineMode = offline;
  }

  String getCoverArtUrl(String? coverArt) {
    return _subsonicService.getCoverArtUrl(coverArt, size: 300);
  }

  List<Album> get cachedAllAlbums {
    if (!_mergeLocalLibrary ||
        _localMusicService == null ||
        _localMusicService!.isEmpty) {
      return _cachedAllAlbums;
    }
    final localAlbums = _localMusicService!.albums;
    return [..._cachedAllAlbums, ...localAlbums];
  }

  List<Song> get cachedAllSongs {
    if (!_mergeLocalLibrary ||
        _localMusicService == null ||
        _localMusicService!.isEmpty) {
      return _cachedAllSongs;
    }
    final localSongs = _localMusicService!.songs;
    return [..._cachedAllSongs, ...localSongs];
  }

  List<Artist> get artists {
    if (!_mergeLocalLibrary ||
        _localMusicService == null ||
        _localMusicService!.isEmpty) {
      return _artists;
    }
    final localArtists = _localMusicService!.artists;
    final merged = [..._artists];
    for (final localArtist in localArtists) {
      if (!merged.any((artist) => artist.id == localArtist.id)) {
        merged.add(localArtist);
      }
    }
    return merged;
  }

  Future<void> initialize() async {
    if (_isInitialized) return;

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      if (_localOnlyMode && _localMusicService != null) {
        _cachedAllSongs = List.from(_localMusicService!.songs);
        _cachedAllAlbums = List.from(_localMusicService!.albums);
        _artists = List.from(_localMusicService!.artists);
        _randomSongs = _cachedAllSongs.take(50).toList();
        _recentAlbums = _cachedAllAlbums.take(20).toList();
        _isInitialized = true;
        _isLoading = false;
        notifyListeners();
        return;
      }

      await _loadCachedData(loadFullLibrary: true);

      // Selbstheilung: Ein abgebrochenes Neuladen kann eine unvollständige
      // Bibliothek hinterlassen haben - dann sofort vollständig neu laden.
      if (_libraryLooksIncomplete()) {
        Future.delayed(const Duration(seconds: 3), () {
          if (!_serverOfflineMode) _refreshAllDataInBackground();
        });
      }

      if (_recentAlbums.isEmpty && _cachedAllAlbums.isNotEmpty) {
        _recentAlbums = _cachedAllAlbums.take(20).toList();
      }
      if (_randomSongs.isEmpty && _cachedAllSongs.isNotEmpty) {
        _randomSongs = _cachedAllSongs.take(50).toList();
      }
      if (_playlists.isEmpty && _cachedPlaylists.isNotEmpty) {
        _playlists = _cachedPlaylists;
      }

      _audioHandler.notifyAutoChildrenChanged();

      if (!_serverOfflineMode) {
        try {
          await Future.wait([
            loadRecentAlbums(),
            loadRandomSongs(),
            loadPlaylists(),
            loadArtists(),
          ]).timeout(
            const Duration(seconds: 5),
            onTimeout: () => throw TimeoutException('Server not responding'),
          );
        } catch (_) {}
      }

      _isInitialized = true;
      _preloadCoverArt();
      _scheduleBackgroundRefresh();
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> ensureLibraryLoaded() async {
    if (_cachedAllSongs.isNotEmpty) return;

    if (_localOnlyMode && _localMusicService != null) {
      _cachedAllSongs = List.from(_localMusicService!.songs);
      _cachedAllAlbums = List.from(_localMusicService!.albums);
      _artists = List.from(_localMusicService!.artists);
      _randomSongs = _cachedAllSongs.take(50).toList();
      _recentAlbums = _cachedAllAlbums.take(20).toList();
      notifyListeners();
      return;
    }

    _isLoading = true;
    notifyListeners();

    await _loadCachedData(loadFullLibrary: true);

    if (_cachedAllSongs.isEmpty) {
      await _refreshAllDataInBackground();
    }

    _isLoading = false;
    notifyListeners();
  }

  Future<List<Song>> _serverSongsFromDb() async =>
      (await _db.getAllSongs()).where((s) => !s.isLocal).toList();

  Future<void> _loadCachedData({bool loadFullLibrary = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final playlistsJson = prefs.getString(_playlistsCacheKey);
      if (playlistsJson != null) {
        final List<dynamic> playlistsList = json.decode(playlistsJson);
        _cachedPlaylists = playlistsList
            .map((playlistMap) =>
                Playlist.fromJson(playlistMap as Map<String, dynamic>))
            .toList();
        _playlists = _cachedPlaylists;
      }

      if (_subsonicService.isYoutube) {
        _cachedAllAlbums = [];
        _cachedAllSongs = await _serverSongsFromDb();
        _cachedPlaylists = await _subsonicService.getPlaylists();
        _playlists = _cachedPlaylists;

        final songMap = {for (final song in _cachedAllSongs) song.id: song};
        for (final playlist in _playlists) {
          if (playlist.songs != null) {
            for (final song in playlist.songs!) {
              songMap[song.id] = song;
            }
          }
        }
        _cachedAllSongs = songMap.values.toList();

        final artistMap = <String, int>{};
        for (final song in _cachedAllSongs) {
          if (song.artist != null &&
              song.artist!.isNotEmpty &&
              song.artist != 'Unknown') {
            artistMap[song.artist!] = (artistMap[song.artist!] ?? 0) + 1;
          }
        }
        _artists = artistMap.keys
            .map((name) => Artist(id: 'yt-$name', name: name))
            .toList();

        if (_randomSongs.isEmpty && _cachedAllSongs.isNotEmpty) {
          _randomSongs = _cachedAllSongs.take(50).toList();
        } else if (_cachedAllSongs.isEmpty) {
          Future.microtask(() => loadRandomSongs());
        }
        return;
      }

      final artistsJson = prefs.getString(_artistsCacheKey);
      if (artistsJson != null) {
        final List<dynamic> artistsList = json.decode(artistsJson);
        _artists = artistsList
            .map((artistMap) =>
                Artist.fromJson(artistMap as Map<String, dynamic>))
            .toList();
      }

      if (loadFullLibrary) {
        try {
          // Lokale Titel kommen über [cachedAllSongs] dazu, nicht von hier.
          _cachedAllAlbums = (await _db.getAllAlbums())
              .where((a) => !a.isLocal)
              .toList();
          _cachedAllSongs = await _serverSongsFromDb();
        } catch (_) {}
      }

      final lastUpdate = prefs.getInt(_lastUpdateKey);
      if (lastUpdate != null) {
        _lastCacheUpdate = DateTime.fromMillisecondsSinceEpoch(lastUpdate);
      }
    } catch (_) {}
  }

  void _scheduleBackgroundRefresh() {
    if (_cachedAllSongs.isEmpty || _subsonicService.isYoutube) return;

    final shouldRefresh = _lastCacheUpdate == null ||
        DateTime.now().difference(_lastCacheUpdate!) > const Duration(hours: 6);

    if (shouldRefresh) {
      Future.delayed(const Duration(seconds: 5), () {
        _refreshAllDataInBackground();
      });
    }
  }

  int _refreshGeneration = 0;
  int _runningRefreshGeneration = -1;
  Future<void>? _refreshFuture;

  bool get isRefreshingAll => _refreshFuture != null;

  /// Lädt die komplette Server-Bibliothek neu. Anders als [refresh] bleiben
  /// die vorhandenen Daten bis zum erfolgreichen Abschluss unangetastet:
  /// bricht der Abruf ab (schlechte Verbindung, App wird beendet), bleibt
  /// die bisherige Bibliothek erhalten.
  Future<void> reloadLibrary() => _refreshAllDataInBackground();

  Future<void> _refreshAllDataInBackground() {
    if (_subsonicService.isYoutube) return Future.value();

    final running = _refreshFuture;
    if (running != null && _runningRefreshGeneration == _refreshGeneration) {
      return running;
    }

    final generation = _refreshGeneration;
    _runningRefreshGeneration = generation;
    late final Future<void> future;
    future = _doRefreshAll(generation).whenComplete(() {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
        notifyListeners();
      }
    });
    _refreshFuture = future;
    notifyListeners();
    return future;
  }

  Future<void> _doRefreshAll(int generation) async {
    try {
      const pageSize = 500;
      int offset = 0;
      final List<Album> allAlbums = [];
      final Map<String, Song> songsById = {};
      int failedAlbums = 0;

      // 1) Alles zuerst im Speicher sammeln - die Datenbank wird erst am
      //    Ende ersetzt, wenn der Abruf vollständig und plausibel ist.
      while (true) {
        final page = await _subsonicService.getAlbumList(
          type: 'alphabeticalByName',
          size: pageSize,
          offset: offset,
        );
        if (page.isEmpty) break;
        allAlbums.addAll(page);
        if (page.length < pageSize) break;
        offset += pageSize;
      }

      if (_subsonicService.isJellyfin) {
        try {
          final allSongs = await _subsonicService.getAllSongs();
          for (final song in allSongs) {
            songsById[song.id] = song;
          }
        } catch (_) {}
      }

      if (songsById.isEmpty) {
        for (final album in allAlbums) {
          List<Song>? albumSongs;
          for (int attempt = 0; attempt < 3 && albumSongs == null; attempt++) {
            try {
              albumSongs = await _subsonicService.getAlbumSongs(album.id);
            } catch (_) {
              await Future.delayed(Duration(milliseconds: 500 * (attempt + 1)));
            }
          }
          if (albumSongs == null) {
            failedAlbums++;
            continue;
          }
          for (final song in albumSongs) {
            songsById.putIfAbsent(song.id, () => song);
          }
        }
      }

      // Wurde die Anmeldung/der Server inzwischen gewechselt, gehören diese
      // Daten nicht mehr zum aktuellen Server.
      if (generation != _refreshGeneration) return;

      // 2) Plausibilitätsprüfung: niemals eine bestehende Bibliothek durch
      //    ein leeres oder offensichtlich unvollständiges Ergebnis ersetzen.
      final previousServerSongs =
          _cachedAllSongs.where((s) => !s.isLocal).length;
      final fetched = songsById.length;
      final looksTruncated = failedAlbums > 0 &&
          previousServerSongs >= 10 &&
          fetched < previousServerSongs * 0.8;
      if (allAlbums.isEmpty || fetched == 0 || looksTruncated) {
        debugPrint(
            '[Library] Reload verworfen (Alben: ${allAlbums.length}, Songs: $fetched, fehlgeschlagene Alben: $failedAlbums) - bisherige Daten bleiben erhalten.');
        return;
      }

      // 3) Erst jetzt die Daten ersetzen.
      await _db.clearServerData();
      await _db.insertAlbumsBatch(allAlbums);
      await _db.insertSongsBatch(songsById.values.toList());

      _cachedAllAlbums = allAlbums;
      _cachedAllSongs = await _serverSongsFromDb();
      _lastCacheUpdate = DateTime.now();
      await _saveCachedData();

      if (failedAlbums > 0) {
        // Teilweise unvollständig: beim nächsten Start erneut versuchen.
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt(_lastUpdateKey, 0);
          _lastCacheUpdate = null;
        } catch (_) {}
      }

      _songsRevision++;
      notifyListeners();
    } catch (e) {
      debugPrint('[Library] Reload fehlgeschlagen: $e');
    }
  }

  /// Wirkt die Bibliothek unvollständig (z. B. nach einem abgebrochenen
  /// Neuladen)? Jedes Album enthält mindestens einen Song - gibt es weniger
  /// Songs als Alben (oder fast gar keine), ist der Cache unbrauchbar.
  bool _libraryLooksIncomplete() {
    if (_subsonicService.isYoutube || _serverOfflineMode || _localOnlyMode) {
      return false;
    }
    final serverSongs = _cachedAllSongs.where((s) => !s.isLocal).length;
    final serverAlbums = _cachedAllAlbums.where((a) => !a.isLocal).length;
    return serverSongs < 10 || serverSongs < serverAlbums;
  }

  // ---- Sofort sichtbare Tag-Änderungen -----------------------------------

  int _songsRevision = 0;
  final Map<String, Song> _songOverrides = {};

  /// Zählt hoch, wenn sich Songdaten geändert haben (Tag-Bearbeitung,
  /// neu geladene Bibliothek). Listen vergleichen diesen Wert, um sich
  /// neu aufzubauen.
  int get songsRevision => _songsRevision;

  Song _applyEdit(Song base, Song edited) => base.copyWith(
        title: edited.tagTitle,
        artist: edited.artist,
        album: edited.album,
        genre: edited.genre,
        year: edited.year,
        track: edited.track,
        clearArtistParticipants: edited.artist != base.artist,
      );

  /// Merkt sich geänderte Tags eines Songs, damit alle Listen ihn sofort mit
  /// den neuen Werten zeigen - ohne auf den nächsten Navidrome-Scan oder ein
  /// komplettes Neuladen der Bibliothek zu warten.
  Future<void> registerSongEdit(Song edited) async {
    _songOverrides[edited.id] = edited;

    Song patch(Song s) => s.id == edited.id ? _applyEdit(s, edited) : s;
    _cachedAllSongs = _cachedAllSongs.map(patch).toList();
    _randomSongs = _randomSongs.map(patch).toList();
    _songsRevision++;
    notifyListeners();

    try {
      for (final s in _cachedAllSongs) {
        if (s.id == edited.id) {
          await _db.insertOrUpdateSong(s);
          break;
        }
      }
    } catch (_) {}
  }

  /// Wendet gemerkte Tag-Änderungen auf eine (ggf. veraltete) Songliste an.
  List<Song> withEdits(List<Song> songs) {
    if (_songOverrides.isEmpty) return songs;
    return songs
        .map((s) => _songOverrides.containsKey(s.id)
            ? _applyEdit(s, _songOverrides[s.id]!)
            : s)
        .toList();
  }

  Future<void> _saveCachedData() async {
    try {
      if (!_subsonicService.isYoutube) {
        await _db.insertAlbumsBatch(_cachedAllAlbums);
        await _db.insertSongsBatch(_cachedAllSongs);
      }

      final prefs = await SharedPreferences.getInstance();
      final playlistsJson = json.encode(
        _cachedPlaylists.map((playlist) => playlist.toJson()).toList(),
      );
      await prefs.setString(_playlistsCacheKey, playlistsJson);

      if (!_subsonicService.isYoutube && _artists.isNotEmpty) {
        final artistsJson = json.encode(
          _artists.map((artist) => artist.toJson()).toList(),
        );
        await prefs.setString(_artistsCacheKey, artistsJson);
      }

      await prefs.setInt(
        _lastUpdateKey,
        _lastCacheUpdate?.millisecondsSinceEpoch ??
            DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  Future<void> _ensureInitializedForAuto() async {
    if (_isInitialized) return;
    if (!_isLoading) {
      try {
        await initialize();
      } catch (_) {}
      return;
    }

    for (var i = 0; i < 40 && _isLoading && !_isInitialized; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<Set<String>> _downloadedSongIdsForAuto() async {
    final offlineService = OfflineService();
    await offlineService.initialize();
    return offlineService.getDownloadedSongIds().toSet();
  }

  Future<List<Map<String, dynamic>>> _recentSongsForAuto() async {
    await _ensureInitializedForAuto();
    var songs = _subsonicService.isYoutube
        ? (_cachedAllSongs.isNotEmpty ? _cachedAllSongs : _randomSongs)
        : _randomSongs;
    if (_serverOfflineMode) {
      final downloadedIds = await _downloadedSongIdsForAuto();
      songs = _cachedAllSongs
          .where((song) => downloadedIds.contains(song.id))
          .toList();
    }
    return songs
        .take(50)
        .map(
          (song) => <String, dynamic>{
            'id': song.id,
            'title': song.title,
            'artist': song.artist ?? '',
            'album': song.album ?? '',
            'artworkUrl': getCoverArtUrl(song.coverArt),
            'duration': song.duration ?? 0,
          },
        )
        .toList();
  }

  Future<List<Map<String, dynamic>>> _albumsForAuto() async {
    await _ensureInitializedForAuto();
    var albums = _recentAlbums;
    if (_serverOfflineMode) {
      final downloadedIds = await _downloadedSongIdsForAuto();
      final albumIdsWithDownloads = _cachedAllSongs
          .where((song) => downloadedIds.contains(song.id))
          .map((song) => song.albumId)
          .whereType<String>()
          .toSet();
      albums = _cachedAllAlbums
          .where((album) => albumIdsWithDownloads.contains(album.id))
          .toList();
    }
    return albums
        .take(100)
        .map(
          (album) => <String, dynamic>{
            'id': album.id,
            'name': album.name,
            'artist': album.artist ?? '',
            'artworkUrl': getCoverArtUrl(album.coverArt),
          },
        )
        .toList();
  }

  Future<List<Map<String, dynamic>>> _artistsForAuto() async {
    await _ensureInitializedForAuto();
    var artists = _artists;
    if (_serverOfflineMode) {
      final downloadedIds = await _downloadedSongIdsForAuto();
      final artistIdsWithDownloads = _cachedAllSongs
          .where((song) => downloadedIds.contains(song.id))
          .map((song) => song.artistId)
          .whereType<String>()
          .toSet();
      artists = _artists
          .where((artist) => artistIdsWithDownloads.contains(artist.id))
          .toList();
    }
    return artists
        .take(100)
        .map(
          (artist) => <String, dynamic>{
            'id': artist.id,
            'name': artist.name,
            'albumCount': artist.albumCount,
          },
        )
        .toList();
  }

  Future<List<Map<String, dynamic>>> _playlistsForAuto() async {
    await _ensureInitializedForAuto();
    var playlists = _playlists;
    if (_serverOfflineMode) {
      final downloadedIds = await _downloadedSongIdsForAuto();
      playlists = _playlists
          .where(
            (playlist) =>
                playlist.songs
                    ?.any((song) => downloadedIds.contains(song.id)) ??
                false,
          )
          .toList();
    }
    return playlists
        .take(50)
        .map(
          (playlist) => <String, dynamic>{
            'id': playlist.id,
            'name': playlist.name,
            'songCount': playlist.songCount,
            'artworkUrl': getCoverArtUrl(playlist.coverArt),
          },
        )
        .toList();
  }

  void _preloadCoverArt() {
    Future.microtask(() async {
      final allAlbums = [..._recentAlbums, ..._randomAlbums];
      for (final album in allAlbums.take(20)) {
        if (album.coverArt != null) {
          try {
            final url = _subsonicService.getCoverArtUrl(
              album.coverArt,
              size: 300,
            );
            if (url.isNotEmpty) {
              _subsonicService.getCoverArtUrl(album.coverArt, size: 300);
            }
          } catch (_) {}
        }
      }
    });
  }

  Future<void> refresh() async {
    _refreshGeneration++;
    _isInitialized = false;
    _lastCacheUpdate = null;
    _artists = [];
    _cachedAllAlbums = [];
    _cachedAllSongs = [];
    _recentAlbums = [];
    _frequentAlbums = [];
    _newestAlbums = [];
    _randomAlbums = [];
    _playlists = [];
    _cachedPlaylists = [];
    _randomSongs = [];
    _richGenres = [];
    _genres = [];
    _starred = null;
    ImageUrlCache.clear();
    try {
      if (!_subsonicService.isYoutube) {
        await _db.clearServerData();
      }
    } catch (_) {}
    notifyListeners();
    await initialize();

    if (!_serverOfflineMode && !_localOnlyMode && !_subsonicService.isYoutube) {
      _refreshAllDataInBackground();
    }
  }

  Future<void> loadArtists() async {
    if (_serverOfflineMode) return;
    try {
      _artists = await _subsonicService.getArtists();
      notifyListeners();
      _audioHandler
          .notifyAutoChildrenChanged([MuslyAudioHandler.mediaIdArtists]);
      _saveCachedData();
    } catch (_) {}
  }

  Future<void> loadRecentAlbums() async {
    if (_serverOfflineMode) return;
    try {
      final fetched = await _subsonicService.getAlbumList(
        type: 'recent',
        size: 20,
      );
      if (fetched.isNotEmpty) {
        _recentAlbums = fetched;
      }
      notifyListeners();
      _audioHandler
          .notifyAutoChildrenChanged([MuslyAudioHandler.mediaIdAlbums]);
    } catch (_) {}
  }

  Future<void> loadFrequentAlbums() async {
    if (_serverOfflineMode) return;
    try {
      _frequentAlbums = await _subsonicService.getAlbumList(
        type: 'frequent',
        size: 20,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadNewestAlbums() async {
    if (_serverOfflineMode) return;
    try {
      _newestAlbums = await _subsonicService.getAlbumList(
        type: 'newest',
        size: 20,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadRandomAlbums() async {
    if (_serverOfflineMode) return;
    try {
      _randomAlbums = await _subsonicService.getAlbumList(
        type: 'random',
        size: 20,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadPlaylists() async {
    if (_serverOfflineMode) return;
    try {
      final newPlaylists = await _subsonicService.getPlaylists();
      final List<Playlist> mergedPlaylists = [];

      for (final newPlaylist in newPlaylists) {
        final cachedIndex = _cachedPlaylists.indexWhere(
          (playlist) => playlist.id == newPlaylist.id,
        );
        if (cachedIndex != -1) {
          final cached = _cachedPlaylists[cachedIndex];
          if (cached.songs != null && cached.songs!.isNotEmpty) {
            mergedPlaylists.add(newPlaylist.copyWith(songs: cached.songs));
            continue;
          }
        }
        mergedPlaylists.add(newPlaylist);
      }

      _playlists = mergedPlaylists;
      _cachedPlaylists = _playlists;
      _saveCachedData();
      notifyListeners();
      _audioHandler
          .notifyAutoChildrenChanged([MuslyAudioHandler.mediaIdPlaylists]);
    } catch (_) {
      if (_playlists.isEmpty && _cachedPlaylists.isNotEmpty) {
        _playlists = _cachedPlaylists;
        notifyListeners();
      }
    }
  }

  Future<void> loadRandomSongs() async {
    if (_serverOfflineMode) return;
    try {
      final songs = await _subsonicService.getRandomSongs(size: 50);
      _randomSongs = songs;
      if (_subsonicService.isYoutube && songs.isNotEmpty) {
        final existingMap = {for (final song in _cachedAllSongs) song.id: song};
        for (final song in songs) {
          existingMap[song.id] = song;
        }
        _cachedAllSongs = existingMap.values.toList();

        final artistMap = <String, int>{};
        for (final song in _cachedAllSongs) {
          if (song.artist != null &&
              song.artist!.isNotEmpty &&
              song.artist != 'Unknown') {
            artistMap[song.artist!] = (artistMap[song.artist!] ?? 0) + 1;
          }
        }
        _artists = artistMap.keys
            .map((name) => Artist(id: 'yt-$name', name: name))
            .toList();
      }
      notifyListeners();
      _audioHandler
          .notifyAutoChildrenChanged([MuslyAudioHandler.mediaIdRecent]);
    } catch (_) {}
  }

  Future<void> loadGenres() async {
    if (_serverOfflineMode) return;
    try {
      _richGenres = await _subsonicService.getGenres();
      _genres = _richGenres.map((genre) => genre.value).toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadStarred() async {
    if (_serverOfflineMode) return;
    try {
      _starred = await _subsonicService.getStarred();
      notifyListeners();
    } catch (_) {}
  }

  Future<List<Album>> getArtistAlbums(String artistId) async {
    if (_localOnlyMode && _localMusicService != null) {
      return _localMusicService!.getAlbumsByArtist(artistId);
    }
    try {
      return await _subsonicService.getArtistAlbums(artistId);
    } catch (_) {
      return [];
    }
  }

  Future<List<Song>> getAlbumSongs(String albumId) async {
    if (_localOnlyMode && _localMusicService != null) {
      return _localMusicService!.getSongsByAlbum(albumId);
    }
    try {
      return await _subsonicService.getAlbumSongs(albumId);
    } catch (_) {
      return [];
    }
  }

  Future<Playlist> getPlaylist(String playlistId) async {
    if (_serverOfflineMode) {
      final cached = _playlists.firstWhere(
        (playlist) => playlist.id == playlistId,
        orElse: () => _cachedPlaylists.firstWhere(
          (playlist) => playlist.id == playlistId,
          orElse: () => throw Exception('Playlist not available offline'),
        ),
      );
      return cached;
    }

    try {
      final playlist = await _subsonicService.getPlaylist(playlistId);
      final index = _playlists.indexWhere((p) => p.id == playlistId);
      if (index != -1) {
        _playlists[index] = playlist;
      } else {
        _playlists.add(playlist);
      }

      _cachedPlaylists = List.from(_playlists);
      _saveCachedData();
      notifyListeners();
      return playlist;
    } catch (e) {
      final cachedPlaylist = _playlists.firstWhere(
        (playlist) => playlist.id == playlistId,
        orElse: () => throw e,
      );

      if (cachedPlaylist.songs != null && cachedPlaylist.songs!.isNotEmpty) {
        return cachedPlaylist;
      }

      rethrow;
    }
  }

  Future<void> createPlaylist(String name, {List<String>? songIds}) async {
    await _subsonicService.createPlaylist(name: name, songIds: songIds);
    await loadPlaylists();
  }

  Future<void> deletePlaylist(String playlistId) async {
    await _subsonicService.deletePlaylist(playlistId);
    await loadPlaylists();
  }

  Future<void> addSongToPlaylist(String playlistId, String songId) async {
    await _subsonicService.updatePlaylist(
      playlistId: playlistId,
      songIdsToAdd: [songId],
    );
  }

  Future<SearchResult> search(String query) async {
    if (_localOnlyMode) {
      return _searchLocal(query);
    }
    return await _subsonicService.search(query);
  }

  SearchResult _searchLocal(String query) {
    final lowerQuery = query.toLowerCase();
    final songs = _cachedAllSongs
        .where(
          (song) =>
              song.searchText.toLowerCase().contains(lowerQuery) ||
              (song.artist?.toLowerCase().contains(lowerQuery) ?? false) ||
              (song.album?.toLowerCase().contains(lowerQuery) ?? false),
        )
        .take(50)
        .toList();
    final artists = _artists
        .where((artist) => artist.name.toLowerCase().contains(lowerQuery))
        .take(20)
        .toList();
    final albums = _cachedAllAlbums
        .where(
          (album) =>
              album.name.toLowerCase().contains(lowerQuery) ||
              (album.artist?.toLowerCase().contains(lowerQuery) ?? false),
        )
        .take(20)
        .toList();
    return SearchResult(songs: songs, artists: artists, albums: albums);
  }

  Future<void> star({String? songId, String? albumId, String? artistId}) async {
    await _subsonicService.star(
      id: songId,
      albumId: albumId,
      artistId: artistId,
    );
    await loadStarred();
  }

  Future<void> unstar({
    String? songId,
    String? albumId,
    String? artistId,
  }) async {
    await _subsonicService.unstar(
      id: songId,
      albumId: albumId,
      artistId: artistId,
    );
    await loadStarred();
  }

  Future<List<Song>> getSongsByGenre(String genre) async {
    try {
      return await _subsonicService.getSongsByGenre(genre);
    } catch (_) {
      return [];
    }
  }

  Future<List<Album>> getAlbumsByGenre(String genre) async {
    try {
      return await _subsonicService.getAlbumsByGenre(genre);
    } catch (_) {
      return [];
    }
  }

  Future<List<Song>> getAllSongs() async {
    try {
      final allArtists = await _subsonicService.getArtists();
      final List<Song> allSongs = [];

      for (final artist in allArtists) {
        try {
          final artistAlbums =
              await _subsonicService.getArtistAlbums(artist.id);
          for (final album in artistAlbums) {
            try {
              final songs = await _subsonicService.getAlbumSongs(album.id);
              allSongs.addAll(songs);
            } catch (_) {}
          }
        } catch (_) {}
      }

      return allSongs;
    } catch (_) {
      return [];
    }
  }

  Future<List<Album>> getAllAlbums() async {
    try {
      final allArtists = await _subsonicService.getArtists();
      final List<Album> allAlbums = [];

      for (final artist in allArtists) {
        try {
          final artistAlbums =
              await _subsonicService.getArtistAlbums(artist.id);
          allAlbums.addAll(artistAlbums);
        } catch (_) {}
      }

      return allAlbums;
    } catch (_) {
      return [];
    }
  }

  @override
  void dispose() {
    _localMusicService?.removeListener(_onLocalMusicServiceChanged);
    super.dispose();
  }
}
