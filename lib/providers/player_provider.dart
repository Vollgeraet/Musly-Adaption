import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:window_manager/window_manager.dart';
import '../models/models.dart';
import '../services/subsonic_auth.dart';
import '../services/subsonic_service.dart';
import '../services/offline_service.dart';
import '../services/windows_system_service.dart';
import '../services/recommendation_service.dart';
import '../services/replay_gain_service.dart';
import '../services/auto_dj_service.dart';
import '../services/ytdlp_service.dart';
import '../services/lrclib_service.dart';
import '../services/discord_rpc_service.dart';
import '../services/storage_service.dart';
import '../services/cast_service.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import '../services/upnp_service.dart';
import '../services/advanced_settings.dart';
import '../services/audio_focus_settings.dart';
import '../services/headset_settings.dart';
import '../services/jukebox_service.dart';
import '../services/system_volume.dart';
import '../services/track_positions.dart';
import '../services/local_music_service.dart';
import '../services/audio_handler.dart';
import '../services/queue_manager.dart';
import '../services/fade_settings_service.dart';
import '../services/crossfade_service.dart';

import '../services/transcoding_service.dart';

import '../providers/library_provider.dart';
import '../utils/navigation_helper.dart';
import '../services/equalizer_service.dart';
import '../services/usb_dac_service.dart';
import '../services/linux_media_service.dart';

enum RepeatMode { off, all, one }

/// Was passiert, wenn ein Titel endet (zusätzlich zu RepeatMode.one).
enum SongEndAction { next, stop, loadPause }

/// Was passiert, wenn die Warteschlange endet (ohne Wiederholung).
enum QueueEndAction { stop, nextQueue }

class PlayerProvider extends ChangeNotifier with WidgetsBindingObserver {
  final SubsonicService _subsonicService;
  late final StorageService _storageService;
  final MuslyAudioHandler _audioHandler;

  AudioPlayer get _audioPlayer => _audioHandler.player;
  final OfflineService _offlineService = OfflineService();
  final WindowsSystemService _windowsService = WindowsSystemService();
  final ReplayGainService _replayGainService = ReplayGainService();
  final AutoDjService _autoDjService = AutoDjService();
  final CrossfadeService _crossfadeService = CrossfadeService();
  late final DiscordRpcService _discordRpcService;
  final CastService _castService;
  late final UpnpService _upnpService;

  LibraryProvider? _libraryProvider;
  RecommendationService? _recommendationService;

  List<Song> _queue = [];
  int _currentIndex = -1;
  bool _isPlaying = false;
  bool _isLoading = false;
  bool _shuffleEnabled = false;
  bool _gaplessEnabled = true;
  final List<String> _shuffleHistory = [];
  RepeatMode _repeatMode = RepeatMode.off;
  SongEndAction _songEndAction = SongEndAction.next;
  QueueEndAction _queueEndAction = QueueEndAction.stop;
  bool _reshuffleOnLoop = true;
  // Eigene Merker für "Warteschlange wiederholen", damit er auch bei
  // "Titel wiederholen" (RepeatMode.one) erhalten bleibt.
  bool _queueRepeat = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Song? _currentSong;
  double _volume = 1.0;
  double _lastNonZeroVolume = 1.0;

  /// True when audio renders on another device rather than this phone.
  ///
  /// Derived rather than stored. As a bool assigned from eight places, a single
  /// stale write sent `skipNext()` down its local branch (UI advanced, renderer
  /// kept playing) and made `_updateAndroidAuto()` skip the media-session
  /// update (frozen notification, pause dead over DLNA). Radio is the one real
  /// exception and reuses the existing [_isPlayingRadio] flag.
  bool get _isRenderingRemotely =>
      !_isPlayingRadio &&
      (_castService.isConnected || _upnpService.isConnected);

  String? _resolvedArtworkUrl;

  RadioStation? _currentRadioStation;
  bool _isPlayingRadio = false;

  /// 1.38.0: Die Verbindung zum Sender wird gerade aufgebaut.
  bool _radioConnecting = false;
  bool get radioConnecting => _isPlayingRadio && _radioConnecting;
  int _radioAttempt = 0;

  /// Stelle im Titel, an der die Warteschlange beim Start des Radios stand.
  Duration _radioReturnPosition = Duration.zero;

  /// Stelle im aktuellen Titel der Warteschlange, auch während Radio läuft.
  Duration get _queuePosition =>
      _isPlayingRadio ? _radioReturnPosition : _position;

  bool _isRadioQueue = false;
  bool _isRefillingQueue = false;

  bool get isRadioQueue => _isRadioQueue;

  bool _hasPlayedOnce = false;

  DateTime? _songPlaybackStartTime;
  Duration _songAccumulatedPlayTime = Duration.zero;
  String? _scrobbleTrackedSongId;

  bool _canScrobble(Song song) {
    if (_scrobbleTrackedSongId != song.id) return false;
    final played = _songAccumulatedPlayTime +
        ((_songPlaybackStartTime != null && _isPlaying)
            ? DateTime.now().difference(_songPlaybackStartTime!)
            : Duration.zero);
    final duration = _duration > Duration.zero
        ? _duration
        : (song.duration != null
            ? Duration(seconds: song.duration!)
            : Duration.zero);
    if (duration <= Duration.zero) return played.inSeconds >= 30;
    final percent = AdvancedSettings.instance.playedPercent; // 1.35.0
    if (percent > 0) return played * 100 >= duration * percent;
    return played.inSeconds >= 240 ||
        played.inMilliseconds >= duration.inMilliseconds ~/ 2;
  }

  void _resetScrobbleTracking(Song song) {
    TrackPositions.instance.commit(); // des vorigen Titels
    _songPlaybackStartTime = DateTime.now();
    _songAccumulatedPlayTime = Duration.zero;
    _scrobbleTrackedSongId = song.id;
  }

  SharedPreferences? _prefs;
  Timer? _persistDebounceTimer;
  static const String _keyQueue = 'persistent_queue';
  static const String _keyQueueIndex = 'persistent_queue_index';
  static const String _keyQueueSongId = 'persistent_queue_song_id';
  static const String _keyQueuePosition = 'persistent_queue_position_ms';

  final bool _reactivatingSession = false;

  Timer? _sleepTimer;
  DateTime? _sleepTimerEnd;
  bool _sleepTimerEndCurrentSong = false;
  bool _sleepTimerFadeOut = false;
  int _sleepTimerFadeDurationSeconds = 30;
  Timer? _sleepTimerFadeTimer;
  Timer? _sleepTimerFadePeriodicTimer;
  Timer? _jukeboxPollTimer;

  final FadeSettingsService _fadeSettingsService = FadeSettingsService();
  Timer? _fadeTimer;
  bool _isFading = false;

  final JukeboxService _jukeboxService;
  final TranscodingService _transcodingService;

  double _playbackSpeed = 1.0;
  double _pitch = 1.0;
  bool _pitchCorrection = true;

  VoidCallback? onMilestone50Triggered;

  PlayerProvider(
    this._subsonicService,
    StorageService storageService,
    this._castService,
    this._upnpService,
    this._audioHandler,
    this._jukeboxService,
    this._transcodingService,
  ) {
    _storageService = storageService;
    _discordRpcService = DiscordRpcService(storageService);
    _castService.addListener(_onCastStateChanged);
    _upnpService.addListener(_onUpnpStateChanged);
    _upnpService.onRendererLost = _onUpnpRendererLost;
    _jukeboxService.addListener(_onJukeboxEnabledChanged);

    _initializePlayer();
    _onJukeboxEnabledChanged();
    try {
      _initializeAndroidAuto();
    } catch (_) {}
    try {
      _initializeSystemServices();
    } catch (_) {}
    _initializeAutoDj();
    _wireAudioHandlerCallbacks();

    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      try {
        _discordRpcService.initialize();
      } catch (_) {}
      try {
        loadDiscordRpcStateStyle();
      } catch (_) {}
    }

    // v182: danach die gespeicherten Warteschlangen anbinden.
    restored = _restoreQueueState().whenComplete(_attachQueues);

    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.detached) {
      HeadsetSettings.instance.markAppOpened();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.detached) {
      HeadsetSettings.instance.markAppOpened();
    }
    if (state != AppLifecycleState.inactive) {
      _inBackground = state != AppLifecycleState.resumed;
      _updateAutoClose();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      TrackPositions.instance.commit();
      debugPrint(
          '[Player] App lifecycle state: $state - saving queue state immediately');
      _saveQueueStateImmediate();
      // v182: Schnappschuss der aktiven Warteschlange (für den Tab).
      if (_queue.isNotEmpty) {
        _queueMgr.persistActive(_queue, _currentIndex, _queuePosition);
      }
    }
  }

  // ── 1.35.0: Automatisch schließen ─────────────────────────────────────
  bool _inBackground = false;
  Timer? _autoCloseTimer;

  /// Läuft nur, solange Musly im Hintergrund ist und nichts spielt.
  void _updateAutoClose() {
    _autoCloseTimer?.cancel();
    final minutes = AdvancedSettings.instance.autoCloseMinutes;
    if (minutes <= 0 || !_inBackground || _isPlaying) return;
    final due = DateTime.now().add(Duration(minutes: minutes));
    _autoCloseTimer = Timer(Duration(minutes: minutes), () async {
      // Android friert Apps im Hintergrund ein und holt Verpasstes nach,
      // sobald man sie wieder öffnet. Dann nicht mehr schließen.
      if (!_inBackground ||
          _isPlaying ||
          _isRenderingRemotely ||
          DateTime.now().difference(due) > const Duration(seconds: 30)) {
        return;
      }
      debugPrint('[Player] Auto close after $minutes min');
      await _audioHandler.onNotificationDeleted();
      try {
        await SystemNavigator.pop();
      } catch (_) {}
    });
  }

  // ── v182: Mehrere Warteschlangen (Musicolet-Stil) ─────────────────────
  final QueueManager _queueMgr = QueueManager.instance;

  /// Zeitpunkt des letzten manuellen Titelsprungs (Gapless): ein
  /// Indexwechsel kurz danach ist kein natürliches Songende.
  DateTime _userSkipAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// "Hören Sie nach diesem Lied auf": nach diesem Titel pausieren.
  String? _stopAfterSongId;
  String? get stopAfterSongId => _stopAfterSongId;
  void setStopAfterSong(String? id) {
    _stopAfterSongId = id;
    notifyListeners();
  }

  Future<void> _attachQueues() async {
    await _queueMgr.load();
    if (_queue.isNotEmpty && _queueMgr.active == null) {
      _queueMgr.createActive('Warteschlange');
    }
  }

  /// Wechselt zur Warteschlange [id]. Ohne [index] geht es beim zuletzt
  /// gespielten Titel/der zuletzt gespielten Stelle weiter. Der Player-Tab
  /// wird dabei nicht geöffnet.
  Future<void> activateQueue(String id, {int? index, bool play = true}) async {
    if (id == _queueMgr.activeId) {
      if (_isPlayingRadio) {
        await _returnFromRadio(index: index, play: play);
        return;
      }
      if (index != null) {
        // Wird nur gesprungen, bleibt eine Pause bestehen. Sonst lädt und
        // startet playSong den Titel.
        final jumps = _concatenatingSource != null && !_isRenderingRemotely;
        await skipToIndex(index, openPlayer: false);
        if (jumps && !_isPlaying) await this.play();
      } else if (play && !_isPlaying) {
        await this.play();
      }
      return;
    }
    final entry = await _queueMgr.switchActive(
      id,
      currentSongs: _queue.isEmpty ? null : List<Song>.of(_queue),
      currentIndex: _currentIndex,
      currentPosition: _queuePosition,
    );
    final songs = entry?.songs ?? const <Song>[];
    if (entry == null || songs.isEmpty) {
      notifyListeners();
      return;
    }
    final idx = (index ?? entry.index).clamp(0, songs.length - 1);
    final pos = index == null
        ? Duration(milliseconds: entry.positionMs)
        : Duration.zero;
    if (play) {
      await playSong(
        songs[idx],
        playlist: songs,
        startIndex: idx,
        initialPosition: pos > Duration.zero ? pos : null,
        registerQueue: false,
        openPlayer: false,
        forceQueue: true,
      );
    } else {
      await _loadQueuePaused(songs, idx, pos);
    }
  }

  /// Lädt eine Warteschlange, ohne abzuspielen (Play lädt dann die Quelle).
  Future<void> _loadQueuePaused(List<Song> songs, int idx, Duration pos) async {
    _radioAttempt++; // eine laufende Verbindung zum Sender ist hinfällig
    _stopFade();
    try {
      await _audioPlayer.stop();
    } catch (_) {}
    _concatenatingSource = null;
    _isPlayingRadio = false;
    _currentRadioStation = null;
    _radioConnecting = false;
    _queue = List<Song>.of(songs);
    _currentIndex = idx;
    _currentSong = songs[idx];
    _position = pos;
    final d = songs[idx].duration;
    _duration = d != null && d > 0 ? Duration(seconds: d) : Duration.zero;
    _isPlaying = false;
    _shuffleHistory.clear();
    _lastPreloadedSongId = null;
    _resolvedArtworkUrl = _resolveInitialArtworkUrl(songs[idx]);
    notifyListeners();
    _saveQueueState();
    _updateAndroidAuto();
  }

  /// 1.28.0: Nach geänderten Serverdaten. Die geladenen Titel zeigen noch auf
  /// die alte Adresse, also an derselben Stelle neu laden.
  Future<void> reloadQueueSources() async {
    if (_queue.isEmpty ||
        _currentIndex < 0 ||
        _isPlayingRadio ||
        _jukeboxService.enabled ||
        _castService.isConnected ||
        _upnpService.isConnected) {
      return;
    }
    final wasPlaying = _isPlaying;
    await _loadQueuePaused(List<Song>.of(_queue),
        _currentIndex.clamp(0, _queue.length - 1), _position);
    if (wasPlaying) await play();
  }

  /// Löscht eine Warteschlange. War es die gespielte, wird die benachbarte
  /// (pausiert) geladen; gibt es keine mehr, wird der Player geleert.
  Future<void> deleteQueue(String id) async {
    if (id != _queueMgr.activeId) {
      _queueMgr.remove(id);
      return;
    }
    final pos = _queueMgr.indexOf(id);
    _queueMgr.remove(id);
    final rest = _queueMgr.entries;
    if (rest.isEmpty) {
      clearQueue();
      return;
    }
    final next = rest[pos.clamp(0, rest.length - 1)];
    final entry = await _queueMgr.switchActive(next.id);
    final songs = entry?.songs ?? const <Song>[];
    if (songs.isEmpty) {
      clearQueue();
      return;
    }
    await _loadQueuePaused(
        songs,
        entry!.index.clamp(0, songs.length - 1),
        Duration(milliseconds: entry.positionMs));
  }

  /// "Alle anderen Warteschlangen löschen".
  Future<void> deleteOtherQueues(String keepId) async {
    final activeGone = _queueMgr.activeId != keepId;
    _queueMgr.removeAllExcept(keepId);
    if (!activeGone) return;
    final entry = await _queueMgr.switchActive(keepId);
    final songs = entry?.songs ?? const <Song>[];
    if (songs.isEmpty) {
      clearQueue();
      return;
    }
    await _loadQueuePaused(
        songs,
        entry!.index.clamp(0, songs.length - 1),
        Duration(milliseconds: entry.positionMs));
  }

  /// v183: Wechsel in die benachbarte Warteschlange. Weiter am Ende: in die
  /// nächste (erster Titel); gibt es keine, wird aus derselben Liste eine
  /// neue gebaut – gemischt bei Zufallswiedergabe, sonst die ganze Liste in
  /// ursprünglicher Reihenfolge. Zurück am Anfang: in die vorherige (letzter
  /// Titel). Liefert false, wenn nichts passiert ist.
  Future<bool> _hopQueue({required bool next}) async {
    final active = _queueMgr.active;
    if (active == null) return false;
    final entries = _queueMgr.entries;
    final i = entries.indexWhere((e) => e.id == active.id);
    final j = next ? i + 1 : i - 1;
    if (j >= 0 && j < entries.length) {
      final target = entries[j];
      final songs = await _queueMgr.ensureLoaded(target);
      if (songs.isEmpty) return false;
      await activateQueue(target.id,
          index: next ? 0 : songs.length - 1, play: true);
      return true;
    }
    if (!next) return false;

    final origin = await _queueMgr.originIds(active);
    final base = _originOrder(origin);
    if (base.isEmpty) return false;
    final list = List<Song>.of(base);
    if (_shuffleEnabled) list.shuffle();
    await playSong(
      list.first,
      playlist: list,
      startIndex: 0,
      queueName: active.name,
      openPlayer: false,
      forceQueue: true,
      forceNewQueue: true,
      queueOrigin: origin ?? base.map((s) => s.id).toList(),
    );
    return true;
  }

  /// Titel der aktuellen Warteschlange in ursprünglicher Listenreihenfolge.
  List<Song> _originOrder(List<String>? ids) {
    if (ids == null) return List<Song>.of(_queue);
    final byId = <String, Song>{};
    for (final s in _queue) {
      byId.putIfAbsent(s.id, () => s);
    }
    final out = <Song>[];
    final used = <String>{};
    for (final id in ids) {
      final s = byId[id];
      if (s != null && used.add(id)) out.add(s);
    }
    for (final s in _queue) {
      if (used.add(s.id)) out.add(s);
    }
    return out;
  }

  /// Neue Reihenfolge der aktiven Warteschlange (Sortieren). Der laufende
  /// Titel bleibt der aktuelle.
  Future<void> setQueueOrder(List<Song> ordered) async {
    final cur = _currentSong ??
        (_isPlayingRadio && _currentIndex >= 0 && _currentIndex < _queue.length
            ? _queue[_currentIndex]
            : null);
    final pos = _position;
    final wasPlaying = _isPlaying;
    _queue = List<Song>.of(ordered);
    final i = cur == null ? 0 : _queue.indexWhere((s) => s.id == cur.id);
    _currentIndex = i < 0 ? 0 : i;
    final hadSource = _audioPlayer.audioSource != null;
    _concatenatingSource = null;
    notifyListeners();
    _saveQueueState();
    if (cur != null &&
        hadSource &&
        !_isPlayingRadio &&
        !_isRenderingRemotely) {
      _position = pos;
      await _prepareCurrentSong();
      if (wasPlaying) {
        try {
          await _audioPlayer.play();
        } catch (_) {}
      }
    }
  }

  void _wireAudioHandlerCallbacks() {
    _audioHandler.onPlay = play;
    _audioHandler.onPause = pause;
    _audioHandler.onStop = stop;
    _audioHandler.onSkipNext = skipNext;
    _audioHandler.onSkipPrevious = skipPrevious;
    _audioHandler.onSeekTo = seek;
    _audioHandler.onSeekBy = seekBy;
    _audioHandler.onTogglePlayPause = togglePlayPause;
  }

  void _saveQueueState() {
    _persistDebounceTimer?.cancel();
    _persistDebounceTimer = Timer(const Duration(milliseconds: 200), () async {
      await _saveQueueStateImmediate();
    });
  }

  Future<void> _saveQueueStateImmediate() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      if (_prefs == null) return;
      final queueJson = _queue.map((s) => s.toJson()).toList();
      await _prefs!.setString(_keyQueue, jsonEncode(queueJson));
      await _prefs!.setInt(_keyQueueIndex, _currentIndex);
      await _prefs!.setString(_keyQueueSongId, _currentSong?.id ?? '');
      await _prefs!.setInt(_keyQueuePosition, _queuePosition.inMilliseconds);
      debugPrint(
          'Queue state saved: index $_currentIndex, position $_position');
    } catch (e) {
      debugPrint('Error saving queue state: $e');
    }
  }

  /// Fertig, sobald die gespeicherte Warteschlange geladen ist.
  late final Future<void> restored;

  Future<void> _restoreQueueState() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      if (_prefs == null) return;

      final queueRaw = _prefs!.getString(_keyQueue);
      if (queueRaw == null || queueRaw.isEmpty) return;

      final queueJson = jsonDecode(queueRaw) as List<dynamic>;
      if (queueJson.isEmpty) return;

      final restoredSongs = queueJson
          .map((j) => Song.fromJson(j as Map<String, dynamic>))
          .where((s) {
        if (s.isLocal && s.path != null) {
          return File(s.path!).existsSync();
        }
        return true;
      }).toList();

      if (restoredSongs.isEmpty) return;

      final savedIndex = _prefs!.getInt(_keyQueueIndex) ?? 0;
      final savedSongId = _prefs!.getString(_keyQueueSongId);
      final savedPositionMs = _prefs!.getInt(_keyQueuePosition) ?? 0;

      var targetIndex = savedIndex.clamp(0, restoredSongs.length - 1);
      if (savedSongId != null && savedSongId.isNotEmpty) {
        final idIndex = restoredSongs.indexWhere((s) => s.id == savedSongId);
        if (idIndex != -1) targetIndex = idIndex;
      }

      _queue = restoredSongs;
      _currentIndex = targetIndex;
      _currentSong = restoredSongs[targetIndex];
      _position = Duration(milliseconds: savedPositionMs);
      final songDurationSecs = restoredSongs[targetIndex].duration;
      if (songDurationSecs != null && songDurationSecs > 0) {
        _duration = Duration(seconds: songDurationSecs);
      }
      notifyListeners();
      debugPrint(
          'Restored persistent queue: ${restoredSongs.length} songs, index $targetIndex, position $_position');
    } catch (e) {
      debugPrint('Error restoring queue state: $e');
    }
  }

  void _clearPersistedQueue() {
    _persistDebounceTimer?.cancel();
    try {
      SharedPreferences.getInstance().then((p) {
        p.remove(_keyQueue);
        p.remove(_keyQueueIndex);
        p.remove(_keyQueueSongId);
      });
    } catch (_) {}
  }

  void _onJukeboxEnabledChanged() {
    if (_jukeboxService.enabled) {
      // 1.28.2: Der Dienst meldet sich bei jeder Abfrage. Ohne diese Prüfung
      // startete jede Meldung sofort die nächste Abfrage: Endlosschleife,
      // Musly fror ein und blieb auch beim Start schwarz.
      if (_jukeboxPollTimer == null) _startJukeboxPolling();
    } else {
      _stopJukeboxPolling();
    }
  }

  void _startJukeboxPolling() {
    _stopJukeboxPolling();
    _jukeboxPollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _pollJukebox();
    });
    _pollJukebox();
  }

  void _stopJukeboxPolling() {
    _jukeboxPollTimer?.cancel();
    _jukeboxPollTimer = null;
  }

  Future<void> _pollJukebox() async {
    if (!_jukeboxService.enabled) return;
    try {
      await _jukeboxService.refresh(_subsonicService);
      _syncFromJukeboxStatus();
    } catch (e) {
      debugPrint('Jukebox poll error: $e');
    }
  }

  void _syncFromJukeboxStatus() {
    if (!_jukeboxService.enabled) return;
    final status = _jukeboxService.status;
    final song = status.currentSong;

    bool changed = false;
    if (song != null && song.id != _currentSong?.id) {
      _currentSong = song;
      _resolvedArtworkUrl = null;
      changed = true;
    }
    if (_isPlaying != status.playing) {
      _isPlaying = status.playing;
      changed = true;
    }
    if (_position != status.position) {
      _position = status.position;
      changed = true;
    }
    if (status.playlist.isNotEmpty && !identical(_queue, status.playlist)) {
      _queue = List.from(status.playlist);
      changed = true;
    }
    final clampedIndex = status.currentIndex.clamp(
      0,
      (_queue.length - 1).clamp(0, double.maxFinite.toInt()),
    );
    if (_currentIndex != clampedIndex) {
      _currentIndex = clampedIndex;
      changed = true;
    }
    if (changed) {
      notifyListeners();
      _updateAllServices();
      _updateAndroidAuto();
    }
  }

  void setLibraryProvider(LibraryProvider libraryProvider) {
    _libraryProvider = libraryProvider;
  }

  void setRecommendationService(RecommendationService recommendationService) {
    _recommendationService = recommendationService;
    _autoDjService.setServices(_subsonicService, recommendationService);
  }

  AutoDjService get autoDjService => _autoDjService;

  Future<void> _initializeAutoDj() async {
    await _autoDjService.initialize();
    _autoDjService.setServices(_subsonicService, _recommendationService);
  }

  // ── 1.40.0: Mediensteuerung am Linux-Desktop ───────────────────────────
  LinuxMediaService? _linuxMedia;
  bool _disposed = false;

  static const _mprisLoops = {
    RepeatMode.off: 'None',
    RepeatMode.all: 'Playlist',
    RepeatMode.one: 'Track',
  };

  Future<void> _initializeLinuxMedia() async {
    if (kIsWeb || !Platform.isLinux) return;
    final service = await LinuxMediaService.start(MediaCommands(
      play: play,
      pause: pause,
      toggle: togglePlayPause,
      stop: stop,
      next: skipNext,
      previous: skipPrevious,
      seek: seek,
      setVolume: setVolume,
      setSpeed: setPlaybackSpeed,
      setShuffle: (on) {
        if (on != _shuffleEnabled) toggleShuffle(forceValue: on);
      },
      setLoop: (loop) => setRepeatMode(
          _mprisLoops.entries.firstWhere((e) => e.value == loop).key),
      raise: () async {
        await windowManager.show();
        await windowManager.focus();
      },
      quit: windowManager.close,
    ));
    if (_disposed) {
      await service?.dispose();
      return;
    }
    _linuxMedia = service;
    debugPrint(service == null
        ? '[Player] Mediensteuerung: kein D-Bus'
        : '[Player] Mediensteuerung angemeldet');
    if (service == null) return;
    addListener(_updateLinuxMedia);
    _updateLinuxMedia();
  }

  void _updateLinuxMedia() {
    final station = _isPlayingRadio ? _currentRadioStation : null;
    final song = currentSong;
    final MediaSnapshot? snapshot;
    if (station != null) {
      snapshot = MediaSnapshot(
        id: 'radio_${station.id}',
        title: station.name,
        artist: 'Internetradio',
        playing: _isPlaying,
        canSeek: false,
        volume: _volume,
      );
    } else if (song != null) {
      snapshot = MediaSnapshot(
        id: song.id,
        title: song.title,
        artist: song.artist,
        album: song.album,
        coverFile: artworkFile,
        duration: _duration > Duration.zero
            ? _duration
            : Duration(seconds: song.duration ?? 0),
        position: _position,
        playing: _isPlaying,
        hasNext: hasNext,
        hasPrevious: hasPrevious,
        shuffle: _shuffleEnabled,
        loop: _mprisLoops[_repeatMode]!,
        volume: _volume,
        speed: _playbackSpeed,
      );
    } else {
      snapshot = null;
    }
    _linuxMedia?.update(snapshot);
  }

  Future<void> _initializeSystemServices() async {
    unawaited(_initializeLinuxMedia());
    await _windowsService.initialize();
    _windowsService.onPlay = play;
    _windowsService.onPause = pause;
    _windowsService.onStop = stop;
    _windowsService.onSkipNext = skipNext;
    _windowsService.onSkipPrevious = skipPrevious;
    _windowsService.onSeekTo = seek;
  }

  void _initializeAndroidAuto() {
    _audioHandler.onGetAlbumSongs = _getAlbumSongsForAndroidAuto;
    _audioHandler.onGetArtistAlbums = _getArtistAlbumsForAndroidAuto;
    _audioHandler.onGetPlaylistSongs = _getPlaylistSongsForAndroidAuto;
    _audioHandler.onSearch = _searchForAndroidAuto;
    _audioHandler.onPlayFromMediaId = _playFromMediaId;
    _audioHandler.onPlayFromSearch = _playFromSearchForAndroidAuto;
    _audioHandler.onSetRemoteVolume = _onRemoteVolumeChange;
  }

  Future<List<Map<String, String>>> _getAlbumSongsForAndroidAuto(
    String albumId,
  ) async {
    if (_offlineService.isOfflineMode && _libraryProvider != null) {
      await _offlineService.initialize();
      final downloadedIds = _offlineService.getDownloadedSongIds().toSet();
      final offlineSongs = _libraryProvider!.cachedAllSongs
          .where((s) => s.albumId == albumId && downloadedIds.contains(s.id))
          .toList();
      if (offlineSongs.isNotEmpty) {
        return offlineSongs
            .map(
              (song) => {
                'id': song.id,
                'title': song.title,
                'artist': song.artist ?? '',
                'album': song.album ?? '',
                'artworkUrl': _offlineService.getLocalCoverArtPath(song.id) !=
                        null
                    ? Uri.file(_offlineService.getLocalCoverArtPath(song.id)!)
                        .toString()
                    : _subsonicService.getCoverArtUrl(song.coverArt, size: 300),
                'duration': (song.duration ?? 0).toString(),
              },
            )
            .toList();
      }
    }
    try {
      final songs = await _subsonicService.getAlbumSongs(albumId);
      return songs
          .map(
            (song) => {
              'id': song.id,
              'title': song.title,
              'artist': song.artist ?? '',
              'album': song.album ?? '',
              'artworkUrl': _subsonicService.getCoverArtUrl(
                song.coverArt,
                size: 300,
              ),
              'duration': (song.duration ?? 0).toString(),
            },
          )
          .toList();
    } catch (e) {
      debugPrint('Error getting album songs for Android Auto: $e');
      return [];
    }
  }

  Future<List<Map<String, String>>> _getArtistAlbumsForAndroidAuto(
    String artistId,
  ) async {
    if (_offlineService.isOfflineMode && _libraryProvider != null) {
      await _offlineService.initialize();
      final downloadedIds = _offlineService.getDownloadedSongIds().toSet();
      final albumIdsWithDownloads = _libraryProvider!.cachedAllSongs
          .where((s) => s.artistId == artistId && downloadedIds.contains(s.id))
          .map((s) => s.albumId)
          .whereType<String>()
          .toSet();
      final offlineAlbums = _libraryProvider!.cachedAllAlbums
          .where((a) => albumIdsWithDownloads.contains(a.id))
          .toList();
      if (offlineAlbums.isNotEmpty) {
        return offlineAlbums
            .map(
              (album) => {
                'id': album.id,
                'name': album.name,
                'artist': album.artist ?? '',
                'artworkUrl': _subsonicService.getCoverArtUrl(
                  album.coverArt,
                  size: 300,
                ),
              },
            )
            .toList();
      }
    }
    try {
      final albums = await _subsonicService.getArtistAlbums(artistId);
      return albums
          .map(
            (album) => {
              'id': album.id,
              'name': album.name,
              'artist': album.artist ?? '',
              'artworkUrl': _subsonicService.getCoverArtUrl(
                album.coverArt,
                size: 300,
              ),
            },
          )
          .toList();
    } catch (e) {
      debugPrint('Error getting artist albums for Android Auto: $e');
      return [];
    }
  }

  Future<List<Map<String, String>>> _getPlaylistSongsForAndroidAuto(
    String playlistId,
  ) async {
    if (_offlineService.isOfflineMode && _libraryProvider != null) {
      await _offlineService.initialize();
      final downloadedIds = _offlineService.getDownloadedSongIds().toSet();
      final cachedPlaylist = _libraryProvider!.playlists
          .where((p) => p.id == playlistId)
          .firstOrNull;
      if (cachedPlaylist?.songs != null && cachedPlaylist!.songs!.isNotEmpty) {
        final offlineSongs = cachedPlaylist.songs!
            .where((s) => downloadedIds.contains(s.id))
            .toList();
        if (offlineSongs.isNotEmpty) {
          return offlineSongs
              .map(
                (song) => {
                  'id': song.id,
                  'title': song.title,
                  'artist': song.artist ?? '',
                  'album': song.album ?? '',
                  'artworkUrl': _offlineService.getLocalCoverArtPath(song.id) !=
                          null
                      ? Uri.file(_offlineService.getLocalCoverArtPath(song.id)!)
                          .toString()
                      : _subsonicService.getCoverArtUrl(song.coverArt,
                          size: 300),
                  'duration': (song.duration ?? 0).toString(),
                },
              )
              .toList();
        }
      }
    }
    try {
      final playlist = await _subsonicService.getPlaylist(playlistId);
      final songs = playlist.songs ?? [];
      return songs
          .map(
            (song) => {
              'id': song.id,
              'title': song.title,
              'artist': song.artist ?? '',
              'album': song.album ?? '',
              'artworkUrl': _subsonicService.getCoverArtUrl(
                song.coverArt,
                size: 300,
              ),
              'duration': (song.duration ?? 0).toString(),
            },
          )
          .toList();
    } catch (e) {
      debugPrint('Error getting playlist songs for Android Auto: $e');
      return [];
    }
  }

  Future<List<Map<String, String>>> _searchForAndroidAuto(
    String query,
  ) async {
    debugPrint(
        'PlayerProvider: _searchForAndroidAuto called with query="$query"');
    debugPrint(
        'PlayerProvider: isOfflineMode=${_offlineService.isOfflineMode}, libraryProvider=$_libraryProvider');

    if (_offlineService.isOfflineMode && _libraryProvider != null) {
      await _offlineService.initialize();
      final downloadedIds = _offlineService.getDownloadedSongIds().toSet();
      final lowerQuery = query.toLowerCase();
      final offlineResults = _libraryProvider!.cachedAllSongs
          .where(
            (s) =>
                downloadedIds.contains(s.id) &&
                (s.searchText.toLowerCase().contains(lowerQuery) ||
                    (s.artist?.toLowerCase().contains(lowerQuery) ?? false) ||
                    (s.album?.toLowerCase().contains(lowerQuery) ?? false)),
          )
          .take(20)
          .toList();
      return offlineResults
          .map(
            (song) => {
              'id': song.id,
              'title': song.title,
              'artist': song.artist ?? '',
              'album': song.album ?? '',
              'artworkUrl': _offlineService.getLocalCoverArtPath(song.id) !=
                      null
                  ? Uri.file(_offlineService.getLocalCoverArtPath(song.id)!)
                      .toString()
                  : _subsonicService.getCoverArtUrl(song.coverArt, size: 300),
              'duration': (song.duration ?? 0).toString(),
            },
          )
          .toList();
    }

    if (_subsonicService.isYoutube && _libraryProvider != null) {
      final lowerQuery = query.toLowerCase();
      final localHits = _libraryProvider!.cachedAllSongs
          .where(
            (s) =>
                s.searchText.toLowerCase().contains(lowerQuery) ||
                (s.artist?.toLowerCase().contains(lowerQuery) ?? false),
          )
          .take(20)
          .toList();
      if (localHits.isNotEmpty) {
        return localHits
            .map(
              (song) => {
                'id': song.id,
                'title': song.title,
                'artist': song.artist ?? '',
                'album': song.album ?? '',
                'artworkUrl': song.coverArt ?? '',
                'duration': (song.duration ?? 0).toString(),
              },
            )
            .toList();
      }
    }

    try {
      debugPrint(
          'PlayerProvider: Calling subsonicService.search with query="$query"');
      final results = await _subsonicService.search(
        query,
        songCount: 20,
        albumCount: 0,
        artistCount: 0,
      );
      debugPrint(
          'PlayerProvider: Search returned ${results.songs.length} songs');
      return results.songs
          .map(
            (song) => {
              'id': song.id,
              'title': song.title,
              'artist': song.artist ?? '',
              'album': song.album ?? '',
              'artworkUrl': _subsonicService.isYoutube
                  ? (song.coverArt ?? '')
                  : _subsonicService.getCoverArtUrl(song.coverArt, size: 300),
              'duration': (song.duration ?? 0).toString(),
            },
          )
          .toList();
    } catch (e, stackTrace) {
      debugPrint('PlayerProvider: Android Auto search error: $e');
      debugPrint('PlayerProvider: Stack trace: $stackTrace');
      return [];
    }
  }

  Future<void> _playFromSearchForAndroidAuto(String query) async {
    debugPrint('Android Auto: playFromSearch called with query: "$query"');
    try {
      if (query.trim().isEmpty) {
        if (_currentSong != null) {
          await play();
          return;
        }

        if (_subsonicService.isYoutube &&
            _libraryProvider != null &&
            _libraryProvider!.cachedAllSongs.isNotEmpty) {
          final songs = _libraryProvider!.cachedAllSongs;
          await playSong(songs.first, playlist: songs, startIndex: 0);
          return;
        }
        if (_libraryProvider != null &&
            _libraryProvider!.randomSongs.isNotEmpty) {
          final songs = _libraryProvider!.randomSongs;
          await playSong(songs.first, playlist: songs, startIndex: 0);
        }
        return;
      }

      if (_subsonicService.isYoutube) {
        final ytResults = await _searchForAndroidAuto(query);
        if (ytResults.isNotEmpty) {
          final first = ytResults.first;
          final song = Song(
            id: first['id'] ?? '',
            title: first['title'] ?? query,
            artist: first['artist'],
            album: first['album'],
            coverArt: first['artworkUrl'],
            duration: int.tryParse(first['duration'] ?? '') ?? 0,
          );
          final allSongs = ytResults
              .map((r) => Song(
                    id: r['id'] ?? '',
                    title: r['title'] ?? '',
                    artist: r['artist'],
                    coverArt: r['artworkUrl'],
                    duration: int.tryParse(r['duration'] ?? '') ?? 0,
                  ))
              .where((s) => s.id.isNotEmpty)
              .toList();
          await playSong(song, playlist: allSongs, startIndex: 0);
        } else {
          debugPrint('Android Auto: no YT search results for "$query"');
        }
        return;
      }

      final results = await _subsonicService.search(
        query,
        songCount: 20,
        albumCount: 0,
        artistCount: 0,
      );
      if (results.songs.isNotEmpty) {
        await playSong(
          results.songs.first,
          playlist: results.songs,
          startIndex: 0,
        );
      } else {
        debugPrint('Android Auto: no search results for "$query"');
      }
    } catch (e) {
      debugPrint('Android Auto: playFromSearch error: $e');
    }
  }

  Future<void> _playFromMediaId(String mediaId) async {
    debugPrint('Android Auto: playFromMediaId called with: $mediaId');

    final queueIndex = _queue.indexWhere((song) => song.id == mediaId);
    if (queueIndex != -1) {
      await skipToIndex(queueIndex);
      return;
    }

    if (_libraryProvider != null) {
      final allSongs = _subsonicService.isYoutube
          ? _libraryProvider!.cachedAllSongs
          : _libraryProvider!.randomSongs;
      final songIndex = allSongs.indexWhere((song) => song.id == mediaId);
      if (songIndex != -1) {
        await playSong(
          allSongs[songIndex],
          playlist: allSongs,
          startIndex: songIndex,
        );
        return;
      }
    }

    if (_subsonicService.isYoutube) {
      _audioHandler.updateNowPlaying(
        id: mediaId,
        title: 'Loading…',
        artist: 'YouTube',
      );

      final tempSong = Song(
        id: mediaId,
        title: 'Loading…',
        artist: 'YouTube',
        duration: 0,
      );

      try {
        await playSong(tempSong);
      } catch (e) {
        debugPrint('Android Auto: Web Stream playFromMediaId error: $e');
        return;
      }

      _resolveAndUpdateYoutubeMetadata(mediaId);
      return;
    }

    try {
      final searchResults = await _subsonicService.search(
        mediaId,
        songCount: 5,
      );
      if (searchResults.songs.isNotEmpty) {
        final song = searchResults.songs.firstWhere(
          (s) => s.id == mediaId,
          orElse: () => searchResults.songs.first,
        );
        await playSong(song);
        return;
      }

      debugPrint('Android Auto: Could not find song with id: $mediaId');
    } catch (e) {
      debugPrint('Android Auto: Error fetching song: $e');
    }
  }

  void _resolveAndUpdateYoutubeMetadata(String videoId) {
    final ytDlp = YtDlpService();
    ytDlp.getVideoInfo(videoId).then((info) {
      if (info == null) return;

      if (_currentSong?.id != videoId) return;

      final title = info['title'] as String? ?? videoId;
      final artist = info['artist'] as String? ??
          info['uploader'] as String? ??
          info['channel'] as String? ??
          'YouTube';
      final thumbUrl = info['thumbnailUrl'] as String? ??
          info['thumbnail'] as String? ??
          info['coverArt'] as String?;

      final updatedSong = Song(
        id: videoId,
        title: title,
        artist: artist,
        coverArt: thumbUrl,
        duration: _currentSong?.duration ?? 0,
      );
      _currentSong = updatedSong;
      _resolvedArtworkUrl = thumbUrl;
      notifyListeners();
      _updateAndroidAuto();
      debugPrint('Android Auto: YT metadata resolved — "$title" by $artist');
    }).catchError((e) {
      debugPrint('Android Auto: YT metadata resolution failed (harmless): $e');
    });
  }

  String? _resolveInitialArtworkUrl(Song? song) {
    if (song == null || !AdvancedSettings.instance.loadCovers) return null;
    if (song.isLocal) {
      return Uri.file(song.coverArt ?? song.path ?? '').toString();
    }
    if (_resolvedArtworkUrl != null && _currentSong?.id == song.id) {
      return _resolvedArtworkUrl;
    }
    if (song.coverArt != null && song.coverArt!.isNotEmpty) {
      if (song.coverArt!.startsWith('/') ||
          (song.coverArt!.length > 2 && song.coverArt![1] == ':')) {
        return Uri.file(song.coverArt!).toString();
      }
      return _subsonicService.getCoverArtUrl(song.coverArt, size: 800);
    }
    return _subsonicService.getCoverArtUrl(song.id, size: 800);
  }

  String? _resolveArtworkUrl() {
    if (_currentSong == null || !AdvancedSettings.instance.loadCovers) {
      return null;
    }
    if (_currentSong!.isLocal) {
      return Uri.file(_currentSong!.coverArt ?? _currentSong!.path ?? '')
          .toString();
    }
    if (_resolvedArtworkUrl != null && _resolvedArtworkUrl!.isNotEmpty) {
      return _resolvedArtworkUrl;
    }
    return _resolveInitialArtworkUrl(_currentSong);
  }

  /// 1.33.0: Cover des laufenden Titels, sobald es als Datei vorliegt.
  String? get artworkFile {
    final uri = Uri.tryParse(_resolveArtworkUrl() ?? '');
    return uri == null || !uri.isScheme('file') ? null : uri.toFilePath();
  }

  Future<void> _refreshArtworkUrl() async {
    final song = _currentSong;
    if (song == null || !AdvancedSettings.instance.loadCovers) {
      _resolvedArtworkUrl = null;
      return;
    }
    if (song.isLocal) {
      _resolvedArtworkUrl =
          Uri.file(song.coverArt ?? song.path ?? '').toString();
      if (_currentSong?.id == song.id) {
        _updateAndroidAuto();
        _updateAllServices();
      }
      return;
    }

    await _offlineService.initialize();

    final localPath = _offlineService.getLocalCoverArtPath(song.id);
    if (localPath != null && File(localPath).existsSync()) {
      _resolvedArtworkUrl = Uri.file(localPath).toString();
      if (_currentSong?.id == song.id) {
        _updateAndroidAuto();
        _updateAllServices();
      }
      return;
    }

    final coverArtId = song.coverArt ?? song.id;

    for (final sz in [1200, 800, 600, 400, 300, 200]) {
      for (final key in [
        '${coverArtId}_natural_$sz',
        '${coverArtId}_$sz',
        '${song.coverArt}_$sz',
        '${song.coverArt}_natural_$sz',
        coverArtId,
      ]) {
        try {
          final fileInfo = await DefaultCacheManager().getFileFromCache(key);
          if (fileInfo != null && fileInfo.file.existsSync()) {
            if (_currentSong?.id == song.id) {
              _resolvedArtworkUrl = Uri.file(fileInfo.file.path).toString();
              _updateAndroidAuto();
              _updateAllServices();
            }
            return;
          }
        } catch (_) {}
      }
    }

    final serverUrl = _subsonicService.getCoverArtUrl(coverArtId, size: 800);

    if (!_offlineService.isOfflineMode && serverUrl.isNotEmpty) {
      _resolvedArtworkUrl = serverUrl;
      if (_currentSong?.id == song.id) {
        _updateAndroidAuto();
        _updateAllServices();
      }

      try {
        final cacheKey = coverArtId.startsWith('http')
            ? 'yt_thumb_${coverArtId.split('=').first.hashCode}_800'
            : '${coverArtId}_800';
        final fileInfo =
            await DefaultCacheManager().downloadFile(serverUrl, key: cacheKey);
        if (_currentSong?.id == song.id && fileInfo.file.existsSync()) {
          _resolvedArtworkUrl = Uri.file(fileInfo.file.path).toString();
          _updateAndroidAuto();
          _updateAllServices();
        }
      } catch (_) {}
    }
  }

  void _updateAndroidAuto() {
    final station = _currentRadioStation;
    if (_isPlayingRadio && station != null) {
      _audioHandler.updateNowPlaying(
        id: 'radio_${station.id}',
        title: station.name,
        artist: 'Internetradio',
      );
      _updateSystemServicesForRadio();
      return;
    }
    if (_currentSong == null) return;

    final artworkUrl = _resolveArtworkUrl();

    final effectiveDuration = _duration.inMilliseconds > 0
        ? _duration
        : Duration(seconds: _currentSong!.duration ?? 0);

    _audioHandler.updateNowPlaying(
      id: _currentSong!.id,
      title: currentSong!.title,
      artist: currentSong!.artist,
      album: currentSong!.album,
      artworkUrl: artworkUrl,
      duration: effectiveDuration,
    );

    if (_isRenderingRemotely || _jukeboxService.enabled) {
      _audioHandler.updateRemotePlaybackState(
        playing: _isPlaying,
        position: _position,
      );
    }

    _updateDiscordRpc();
    _updateAllServices();
  }

  void _updateAllServices() {
    if (_currentSong == null) return;

    final artworkUrl = _resolveArtworkUrl();

    final effectiveDuration = _duration.inMilliseconds > 0
        ? _duration
        : Duration(seconds: _currentSong!.duration ?? 0);

    _windowsService.updatePlaybackState(
      song: currentSong!,
      artworkUrl: artworkUrl,
      duration: effectiveDuration,
      position: _position,
      isPlaying: _isPlaying,
    );
    if (_linuxMedia != null) _updateLinuxMedia();
    _updateDiscordRpc();
  }

  /// 1.29.0: "Extra-Infos in den Tags verstecken" wurde umgeschaltet.
  void tagDisplayChanged() {
    notifyListeners();
    _updateAndroidAuto();
  }

  /// 1.36.0: "Album-Cover laden" wurde umgeschaltet.
  void coversChanged() {
    _resolvedArtworkUrl = null;
    tagDisplayChanged();
    _refreshArtworkUrl().catchError((_) {});
  }

  List<Song> get queue => _queue;
  int get currentIndex => _currentIndex;

  // ---- v139: A-B-Wiederholung ---------------------------------------------
  bool _abVisible = false;
  Duration? _abA;
  Duration? _abB;
  String? _abSongId;
  bool _abJumping = false;

  bool get abVisible => _abVisible;
  Duration? get abA => _abA;
  Duration? get abB => _abB;

  /// Leiste einblenden (Werte bleiben leer, bis A/B gesetzt werden).
  void showAbRepeat() {
    _abVisible = true;
    notifyListeners();
  }

  /// Nur über das X: Leiste weg, Werte verworfen.
  void closeAbRepeat() {
    _abVisible = false;
    _abA = null;
    _abB = null;
    notifyListeners();
  }

  /// A-B-Symbol: Werte verwerfen, Leiste bleibt.
  void clearAbRepeat() {
    _abA = null;
    _abB = null;
    notifyListeners();
  }

  /// A = aktuelle Stelle. Liegt ein vorhandenes B nicht mehr dahinter,
  /// wird B verworfen.
  void setAbA() {
    _abA = _position;
    _abSongId = _currentSong?.id;
    if (_abB != null && _abB! <= _abA!) _abB = null;
    notifyListeners();
  }

  /// B = aktuelle Stelle – nur wenn A gesetzt ist und B deutlich nach A liegt
  /// (gleiche Stelle wie A wird nicht übernommen).
  void setAbB() {
    final a = _abA;
    if (a == null) return;
    if (_position - a < const Duration(milliseconds: 500)) return;
    _abB = _position;
    notifyListeners();
  }

  void _checkAbRepeat(Duration position) {
    if (_abA == null && _abB == null) return;
    if (_abSongId != _currentSong?.id) {
      // Anderer Song: Werte gelten nicht mehr.
      _abA = null;
      _abB = null;
      notifyListeners();
      return;
    }
    final a = _abA, b = _abB;
    if (a != null && b != null && position >= b && !_abJumping) {
      _abJumping = true;
      seek(a).whenComplete(() => _abJumping = false);
    }
  }
  bool get isPlaying => _isPlaying;
  bool get isLoading => _isLoading;

  bool get isRemotePlayback => _isRenderingRemotely;
  bool get shuffleEnabled => _shuffleEnabled;
  bool get gaplessEnabled => _gaplessEnabled;
  RepeatMode get repeatMode => _repeatMode;
  SongEndAction get songEndAction => _songEndAction;
  QueueEndAction get queueEndAction => _queueEndAction;
  bool get reshuffleOnLoop => _reshuffleOnLoop;
  bool get queueRepeat => _queueRepeat;

  // v91: Zusatzoptionen für "Wenn die aktuelle Warteschlange endet".
  bool _endSetFirstSong = true; // Aktuellen Song einstellen = Erster Song
  bool _nextQueueResume = true; // nächste Warteschlange ab letzter Position
  bool _nextQueueWrap = false; // nach der letzten die erste und umgekehrt
  bool get endSetFirstSong => _endSetFirstSong;
  bool get nextQueueResume => _nextQueueResume;
  bool get nextQueueWrap => _nextQueueWrap;

  void setEndSetFirstSong(bool v) {
    leaveSimpleMode();
    _endSetFirstSong = v;
    _prefs?.setBool('endSetFirstSong', v);
    notifyListeners();
  }

  void setNextQueueResume(bool v) {
    leaveSimpleMode();
    _nextQueueResume = v;
    _prefs?.setBool('nextQueueResume', v);
    notifyListeners();
  }

  void setNextQueueWrap(bool v) {
    leaveSimpleMode();
    _nextQueueWrap = v;
    _prefs?.setBool('nextQueueWrap', v);
    notifyListeners();
  }

  // v89: Einfache Ansicht = Entweder-oder. Ist eine Wahl aktiv
  // (0 Nächsten Titel spielen, 1 Warteschlange wiederholen, 2 Titel
  // wiederholen), gilt nur sie; die Erweitert-Einstellungen bleiben
  // gespeichert und gelten wieder, sobald dort etwas gewählt wird.
  int? _simpleChoice;
  RepeatMode _advRepeatMode = RepeatMode.off;
  int? get simpleChoice => _simpleChoice;

  /// Wiederholmodus, wie ihn die Ansicht "Erweitert" zeigen soll.
  RepeatMode get advancedRepeatMode =>
      _simpleChoice != null ? _advRepeatMode : _repeatMode;

  SongEndAction get _effSongEnd =>
      _simpleChoice != null ? SongEndAction.next : _songEndAction;
  QueueEndAction get _effQueueEnd =>
      _simpleChoice != null ? QueueEndAction.stop : _queueEndAction;

  void setSimpleChoice(int choice) {
    if (_simpleChoice == null) {
      _advRepeatMode = _repeatMode;
      _prefs?.setInt('advRepeatMode', _advRepeatMode.index);
    }
    _simpleChoice = choice.clamp(0, 2);
    _prefs?.setInt('simpleChoice', _simpleChoice!);
    _applyRepeatMode(const [RepeatMode.off, RepeatMode.all, RepeatMode.one][
        _simpleChoice!]);
  }

  /// v90: Wechsel zum Reiter "Einfach": Wahl aus den Erweitert-Werten
  /// ableiten. Zählt nur "Wenn ein Titel endet"; einzige Ausnahme ist
  /// "Warteschlange wiederholen". Titel wiederholen → 2, sonst
  /// Warteschlange wiederholen → 1, sonst (beenden, laden + Pause,
  /// nächster Titel) → 0.
  void enterSimpleFromAdvanced() {
    final adv = advancedRepeatMode;
    final int choice;
    if (adv == RepeatMode.one) {
      choice = 2;
    } else if (adv == RepeatMode.all || _queueRepeat) {
      choice = 1;
    } else {
      choice = 0;
    }
    setSimpleChoice(choice);
  }

  /// Verlässt die einfache Ansicht und stellt die Erweitert-Werte her.
  void leaveSimpleMode() {
    if (_simpleChoice == null) return;
    _simpleChoice = null;
    _prefs?.remove('simpleChoice');
    _applyRepeatMode(_advRepeatMode);
  }

  Future<void> _loadEndActions() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      final s = _prefs!.getInt('songEndAction') ?? 0;
      final q = _prefs!.getInt('queueEndAction') ?? 0;
      _songEndAction = SongEndAction.values[s.clamp(0, 2)];
      _queueEndAction = QueueEndAction.values[q.clamp(0, 1)];
      _reshuffleOnLoop = _prefs!.getBool('reshuffleOnLoop') ?? true;
      _queueRepeat = _prefs!.getBool('queueRepeat') ?? _queueRepeat;
      _endSetFirstSong = _prefs!.getBool('endSetFirstSong') ?? true;
      _nextQueueResume = _prefs!.getBool('nextQueueResume') ?? true;
      _nextQueueWrap = _prefs!.getBool('nextQueueWrap') ?? false;
      final sc = _prefs!.getInt('simpleChoice');
      _simpleChoice = sc == null ? null : sc.clamp(0, 2);
      final ar = _prefs!.getInt('advRepeatMode');
      if (ar != null) {
        _advRepeatMode = RepeatMode.values[ar.clamp(0, 2)];
      }
      notifyListeners();
    } catch (_) {}
  }

  void setSongEndAction(SongEndAction a) {
    leaveSimpleMode();
    _songEndAction = a;
    // Titel-Einstellung ändert nichts an der Warteschlangen-Einstellung.
    if (_repeatMode == RepeatMode.one) {
      setRepeatMode(_queueRepeat ? RepeatMode.all : RepeatMode.off);
    }
    _prefs?.setInt('songEndAction', a.index);
    notifyListeners();
  }

  void setQueueEndAction(QueueEndAction a) {
    leaveSimpleMode();
    _queueEndAction = a;
    _queueRepeat = false;
    _prefs?.setBool('queueRepeat', false);
    if (_repeatMode == RepeatMode.all) setRepeatMode(RepeatMode.off);
    _prefs?.setInt('queueEndAction', a.index);
    notifyListeners();
  }

  /// "Warteschlange wiederholen" wählen, ohne "Titel wiederholen" zu ändern.
  void setQueueRepeat() {
    leaveSimpleMode();
    _queueRepeat = true;
    _prefs?.setBool('queueRepeat', true);
    if (_repeatMode != RepeatMode.one) {
      setRepeatMode(RepeatMode.all);
    } else {
      notifyListeners();
    }
  }

  void setReshuffleOnLoop(bool v) {
    leaveSimpleMode();
    _reshuffleOnLoop = v;
    _prefs?.setBool('reshuffleOnLoop', v);
    notifyListeners();
  }

  /// Prüft beim automatischen Titelwechsel, ob "Wiedergabe beenden" bzw.
  /// "Nächstes Lied laden und Pause" greift. true = Wechsel wurde
  /// abgefangen (alter Titel bleibt am Anfang stehen, pausiert).
  bool _applyEndActionOnAdvance(int newIndex) {
    final old = _currentIndex;
    if (old < 0 || _repeatMode == RepeatMode.one) return false;
    if (_duration.inMilliseconds <= 0 ||
        (_duration - _position).inMilliseconds > 2500) {
      return false;
    }
    final wrapped = newIndex == 0 && old == _queue.length - 1 && _queue.length > 1;
    if (_effSongEnd == SongEndAction.stop) {
      () async {
        await _audioPlayer.pause();
        await _audioPlayer.seek(Duration.zero, index: old);
        _isPlaying = false;
        notifyListeners();
      }();
      return true;
    }
    if (wrapped && _shuffleEnabled && _reshuffleOnLoop && _simpleChoice == null) {
      final tail = _queue.sublist(1)..shuffle();
      _queue.replaceRange(1, _queue.length, tail);
      final src = _concatenatingSource;
      if (src != null && tail.isNotEmpty) _replaceSourceTail(src, 0, tail);
      _saveQueueState();
    }
    if (_effSongEnd == SongEndAction.loadPause) {
      _audioPlayer.pause();
      _isPlaying = false;
    }
    return false;
  }
  Duration get position => _position;
  Duration get duration => _duration;
  Song? get currentSong => LocalMusicService().forPlayer(_currentSong);
  bool get hasNext =>
      _queue.isNotEmpty &&
      (_currentIndex < _queue.length - 1 ||
          _repeatMode == RepeatMode.all ||
          (_shuffleEnabled && _queue.length > 1));
  bool get hasPrevious =>
      _queue.isNotEmpty &&
      (_currentIndex > 0 ||
          _repeatMode == RepeatMode.all ||
          (_shuffleEnabled && _shuffleHistory.isNotEmpty));
  double get volume => _volume;

  RadioStation? get currentRadioStation => _currentRadioStation;
  bool get isPlayingRadio => _isPlayingRadio;

  final _positionController = StreamController<Duration>.broadcast();
  Stream<Duration> get positionStream => _positionController.stream;

  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<int?>? _currentIndexSub;

  ConcatenatingAudioSource? _concatenatingSource;

  Timer? _windowsPositionTimer;
  Duration? _lastPolledPosition;

  String? _lastPreloadedSongId;

  void _checkAndPreloadNextSong(Duration position) {
    if (_queue.isEmpty || _currentSong == null || _isRenderingRemotely) return;
    final totalSeconds = _duration.inSeconds > 0
        ? _duration.inSeconds
        : (_currentSong?.duration ?? 0);
    if (totalSeconds <= 5) return;

    final secondsRemaining = totalSeconds - position.inSeconds;
    final progressRatio = position.inSeconds / totalSeconds;

    final shouldPreload = (secondsRemaining <= 25 && secondsRemaining > 0) ||
        (progressRatio >= 0.75 && position.inSeconds >= 5);

    if (!shouldPreload) return;

    final nextSong = _getNextSongToPreload();
    if (nextSong == null ||
        nextSong.id == _lastPreloadedSongId ||
        nextSong.id == _currentSong?.id) {
      return;
    }

    _lastPreloadedSongId = nextSong.id;
    _preloadSong(nextSong);
  }

  Song? _getNextSongToPreload() {
    if (_queue.isEmpty || _currentIndex < 0) return null;
    if (_repeatMode == RepeatMode.one) return _currentSong;
    if (_shuffleEnabled && _queue.length > 1) {
      for (int i = 0; i < _queue.length; i++) {
        if (i != _currentIndex) return _queue[i];
      }
    }
    if (_currentIndex < _queue.length - 1) {
      return _queue[_currentIndex + 1];
    }
    if (_repeatMode == RepeatMode.all && _queue.isNotEmpty) {
      return _queue[0];
    }
    return null;
  }

  Future<void> _preloadSong(Song nextSong) async {
    debugPrint(
      '[Player Preload] ⚡ Pre-buffering next song: "${nextSong.title}" (${nextSong.id})',
    );

    if (nextSong.isLocal != true) {
      final cleanId = nextSong.id.replaceFirst('ytmusic://', '');
      if (_subsonicService.isYoutube ||
          nextSong.id.startsWith('ytmusic://') ||
          nextSong.id.length == 11) {
        unawaited(
          YtDlpService().resolveStreamInfo(cleanId).catchError((e) {
            debugPrint(
                '[Player Preload] YtDlp pre-resolve error (harmless): $e');
            return YtStreamInfo(url: '', headers: {});
          }),
        );
      } else {
        unawaited(
          _subsonicService.resolveStreamUrlAsync(nextSong).catchError((e) {
            debugPrint(
                '[Player Preload] Subsonic pre-resolve error (harmless): $e');
            return '';
          }),
        );
      }
    }

    if (nextSong.tagTitle.isNotEmpty) {
      LrcLibService()
          .searchLyrics(
            artist: nextSong.artist,
            title: nextSong.tagTitle,
            durationSeconds: nextSong.duration,
          )
          .catchError((_) => null);
    }

    if (nextSong.coverArt != null && nextSong.coverArt!.isNotEmpty) {
      final coverUrl =
          _subsonicService.getCoverArtUrl(nextSong.coverArt, size: 800);
      if (coverUrl.isNotEmpty) {
        try {
          final provider = CachedNetworkImageProvider(coverUrl);
          provider.resolve(ImageConfiguration.empty).addListener(
                ImageStreamListener(
                  (info, sync) {},
                  onError: (dynamic error, StackTrace? stackTrace) {},
                ),
              );
          DefaultCacheManager()
              .downloadFile(coverUrl, key: '${nextSong.coverArt}_800')
              .catchError((_) => null as dynamic);
        } catch (_) {}
      }
    }

    _checkAndRefillAutoQueue().catchError((_) {});
  }

  double get progress {
    if (_duration.inMilliseconds == 0) {
      if (_currentSong?.duration != null && _currentSong!.duration! > 0) {
        return (_position.inSeconds / _currentSong!.duration!).clamp(0.0, 1.0);
      }
      return 0.0;
    }
    final val = _position.inMilliseconds / _duration.inMilliseconds;
    if (val.isNaN || val.isInfinite) return 0.0;
    return val.clamp(0.0, 1.0);
  }

  double get playbackSpeed => _playbackSpeed;

  double get pitch => _pitch;

  bool get pitchCorrection => _pitchCorrection;

  Future<void> setPlaybackSpeed(double speed) async {
    _playbackSpeed = speed.clamp(0.25, 4.0);

    final targetPitch = _pitchCorrection ? 1.0 : _playbackSpeed;
    _pitch = targetPitch.clamp(0.5, 2.0);

    final success = await _audioHandler.setPlaybackParameters(
      _playbackSpeed,
      _pitch,
    );
    if (!success) {
      await _audioPlayer.setSpeed(_playbackSpeed);
    }

    notifyListeners();
  }

  Future<void> setPitch(double pitch) async {
    _pitch = pitch.clamp(0.5, 2.0);

    final success = await _audioHandler.setPlaybackParameters(
      _playbackSpeed,
      _pitch,
    );
    if (!success) {
      await _audioPlayer.setSpeed(_playbackSpeed);
    }

    notifyListeners();
  }

  Future<void> togglePitchCorrection() async {
    _pitchCorrection = !_pitchCorrection;
    final targetPitch = _pitchCorrection ? 1.0 : _playbackSpeed;
    _pitch = targetPitch.clamp(0.5, 2.0);

    final success = await _audioHandler.setPlaybackParameters(
      _playbackSpeed,
      _pitch,
    );
    if (!success) {
      await _audioPlayer.setSpeed(_playbackSpeed);
    }

    notifyListeners();
  }

  bool get hasSleepTimer => _sleepTimer != null;
  bool get sleepTimerEndCurrentSong => _sleepTimerEndCurrentSong;
  bool get sleepTimerFadeOut => _sleepTimerFadeOut;
  int get sleepTimerFadeDurationSeconds => _sleepTimerFadeDurationSeconds;

  Duration? get sleepTimerRemaining {
    if (_sleepTimerEnd == null) return null;
    final remaining = _sleepTimerEnd!.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  void setSleepTimer(
    Duration duration, {
    bool endCurrentSong = false,
    bool fadeOut = false,
    int fadeDurationSeconds = 30,
  }) {
    _sleepTimer?.cancel();
    _sleepTimerFadeTimer?.cancel();
    _sleepTimerFadePeriodicTimer?.cancel();
    _sleepTimerFadePeriodicTimer = null;
    _sleepTimer = null;
    _sleepTimerEnd = null;
    _sleepTimerEndCurrentSong = endCurrentSong;
    _sleepTimerFadeOut = fadeOut;
    _sleepTimerFadeDurationSeconds = fadeDurationSeconds;

    if (duration > Duration.zero) {
      _sleepTimerEnd = DateTime.now().add(duration);

      if (fadeOut) {
        final fadeStart = duration - Duration(seconds: fadeDurationSeconds);
        if (fadeStart > Duration.zero) {
          _sleepTimerFadeTimer =
              Timer(fadeStart, () => _startFadeOut(fadeDurationSeconds));
        } else {
          _startFadeOut(fadeDurationSeconds);
        }
      }

      _sleepTimer = Timer(duration, () {
        if (endCurrentSong) {
          _sleepTimerEndCurrentSong = true;
          _sleepTimer = null;
          _sleepTimerEnd = null;
          notifyListeners();
        } else {
          _doSleepTimerStop();
        }
      });
    }
    notifyListeners();
  }

  void _startFadeOut([int fadeDurationSeconds = 30]) {
    _sleepTimerFadePeriodicTimer?.cancel();
    final steps = fadeDurationSeconds.clamp(5, 300);
    const stepDuration = Duration(seconds: 1);
    final originalVolume = _volume;
    int step = 0;
    _sleepTimerFadePeriodicTimer = Timer.periodic(stepDuration, (t) {
      step++;
      final newVolume = originalVolume * (1.0 - step / steps);
      _audioPlayer.setVolume(newVolume.clamp(0.0, 1.0));
      if (step >= steps) {
        t.cancel();
        _sleepTimerFadePeriodicTimer = null;
      }
    });
  }

  void _doSleepTimerStop() {
    _sleepTimerFadePeriodicTimer?.cancel();
    _sleepTimerFadePeriodicTimer = null;
    _audioPlayer.setVolume(_volume);
    pause();
    _sleepTimer = null;
    _sleepTimerEnd = null;
    _sleepTimerFadeOut = false;
    _sleepTimerFadeDurationSeconds = 30;
    _sleepTimerEndCurrentSong = false;
    notifyListeners();
  }

  bool _wasUsbDirect = false;

  /// 1.26.0: Bitgenau läuft immer mit Tempo 1; danach gilt wieder das
  /// eingestellte Tempo.
  void _onUsbDacChanged() {
    final direct = UsbDacService.instance.direct;
    if (_wasUsbDirect && !direct && _playbackSpeed != 1.0) {
      setPlaybackSpeed(_playbackSpeed);
    }
    _wasUsbDirect = direct;
  }

  void _initializePlayer() {
    _configureAudioSession();
    EqualizerService.instance.attach(_audioPlayer); // 1.24.0
    UsbDacService.instance.attach(_audioPlayer); // 1.26.0
    UsbDacService.instance.addListener(_onUsbDacChanged);

    _storageService.getVolume().then((savedVolume) {
      _volume = savedVolume;
      _audioPlayer.setVolume(_volume);
      notifyListeners();
    });

    _storageService.getShuffleMode().then((saved) {
      _shuffleEnabled = saved;
      notifyListeners();
    });

    _offlineService.initialize().then((_) {
      _offlineService.resumeIncompleteDownloads(_subsonicService);
    });

    _loadEndActions();
    _storageService.getRepeatMode().then((saved) {
      _repeatMode =
          RepeatMode.values[saved.clamp(0, RepeatMode.values.length - 1)];
      if (_repeatMode == RepeatMode.all &&
          _prefs?.getBool('queueRepeat') == null) {
        _queueRepeat = true;
      }
      notifyListeners();
    });

    _storageService.getGaplessPlayback().then((saved) {
      _gaplessEnabled = saved;
      notifyListeners();
    });

    _playerStateSub = _audioPlayer.playerStateStream.listen(
      (state) {
        if (_isRenderingRemotely) return;

        final wasPlaying = _isPlaying;
        _isPlaying = state.playing;

        if (wasPlaying != _isPlaying && !_reactivatingSession) {
          debugPrint(
              '[Player] ${_isPlaying ? '▶ Playing' : '⏸ Paused'} — "${_currentSong?.title ?? 'unknown'}" (${state.processingState.name})');

          if (_isPlaying && Platform.isWindows && !_isRenderingRemotely) {
            _windowsPositionTimer?.cancel();
            _lastPolledPosition = null;
            _windowsPositionTimer = Timer.periodic(
              const Duration(milliseconds: 500),
              (_) {
                final pos = _audioPlayer.position;
                if (_lastPolledPosition == null ||
                    pos.inMilliseconds != _lastPolledPosition!.inMilliseconds) {
                  _lastPolledPosition = pos;
                  _position = pos;
                  _positionController.add(pos);
                  _checkAndPreloadNextSong(pos);
                  notifyListeners();
                  _updateAllServices();
                }
              },
            );
          } else {
            _windowsPositionTimer?.cancel();
            _windowsPositionTimer = null;
            _lastPolledPosition = null;
          }
        }

        if (state.processingState == ProcessingState.completed) {
          debugPrint(
              '[Player] ✓ Song completed: "${_currentSong?.title ?? 'unknown'}"');
          _onSongComplete().catchError(
              (e) => debugPrint('[Player] _onSongComplete error: $e'));
        }

        if (state.processingState == ProcessingState.buffering && !wasPlaying) {
          debugPrint(
              '[Player] ⟳ Buffering: "${_currentSong?.title ?? 'unknown'}"');
        }

        if (wasPlaying != _isPlaying && !_reactivatingSession) {
          if (!_isPlaying) TrackPositions.instance.commit();
          _updateAutoClose();
          notifyListeners();
          _updateAndroidAuto();
        }
      },
      onError: (error) {
        debugPrint('[Player] State stream error (usually harmless): $error');
      },
    );

    Duration? lastSystemUpdate;
    _positionSub = _audioPlayer.positionStream.listen(
      (position) {
        if (_isRenderingRemotely) return;

        _position = position;
        _positionController.add(position);
        final playing = _currentSong;
        if (playing != null) {
          TrackPositions.instance.note(playing, position, _duration);
        }
        _checkAbRepeat(position); // v139
        _checkAndPreloadNextSong(position);
        _checkCrossfade(position);

        if (lastSystemUpdate == null ||
            (position.inMilliseconds - lastSystemUpdate!.inMilliseconds).abs() >
                1000) {
          lastSystemUpdate = position;
          _updateAllServices();
        }
      },
      onError: (error) {
        debugPrint('Position stream error (can be ignored): $error');
      },
    );

    _durationSub = _audioPlayer.durationStream.listen(
      (duration) {
        if (_isRenderingRemotely) return;

        _duration =
            _isPlayingRadio ? Duration.zero : duration ?? Duration.zero;
        notifyListeners();
        _updateAndroidAuto();
      },
      onError: (error) {
        debugPrint('Duration stream error (can be ignored): $error');
      },
    );

    _currentIndexSub = _audioPlayer.currentIndexStream.listen(
      (index) {
        if (index != null &&
            index != _currentIndex &&
            !_isRenderingRemotely &&
            _concatenatingSource != null) {
          if (_applyEndActionOnAdvance(index)) return;
          _onCurrentIndexChanged(index).catchError((e) {
            debugPrint('[Player] _onCurrentIndexChanged error: $e');
          });
        }
      },
      onError: (error) {
        debugPrint('Current index stream error (can be ignored): $error');
      },
    );
  }

  bool _wasPlayingBeforeInterruption = false;
  bool _isManuallyPaused = false;

  Future<void> _fadeOutAndPause() async {
    try {
      if (!_isPlaying) return;
      _stopFade();
      final currentVol =
          _audioPlayer.volume > 0 ? _audioPlayer.volume : _volume;

      await _audioPlayer.setVolume((currentVol * 0.4).clamp(0.0, 1.0));
      await Future.delayed(const Duration(milliseconds: 100));
      await _audioPlayer.setVolume(0.0);
      await _audioPlayer.pause();
      _isPlaying = false;
      notifyListeners();
      _updateAndroidAuto();

      await _applyReplayGain(_currentSong);
    } catch (_) {
      await _audioPlayer.pause();
      _isPlaying = false;
      notifyListeners();
      await _applyReplayGain(_currentSong);
    }
  }

  Future<void> _fadeInAndResume() async {
    if (_isPlayingRadio) return play();
    if (_currentSong == null || !await _prepareOutput()) return;
    await _applyReplayGain(_currentSong);
    _isPlaying = true;
    notifyListeners();
    _updateAndroidAuto();
    // Nicht abwarten: play() ist erst fertig, wenn wieder pausiert wird.
    unawaited(_audioPlayer.play().catchError((Object e) {
      debugPrint('[Player] Resume error: $e');
    }));
  }

  Future<void> _configureAudioSession() async {
    unawaited(_replayGainService.initialize());
    if (kIsWeb) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      debugPrint('[Player] AudioSession configured for music playback');

      session.interruptionEventStream.listen((event) async {
        debugPrint(
            '[Player AudioSession] Interruption: begin=${event.begin}, type=${event.type}');
        if (event.begin) {
          await _onInterruptionBegin(event.type);
        } else {
          await _onInterruptionEnd();
        }
      });

      session.becomingNoisyEventStream.listen((_) => _onOutputDisconnected());

      session.devicesChangedEventStream.listen(_onAudioDevicesChanged);
      AudioFocusSettings.instance.addListener(_onFocusSettingsChanged);
      if (Platform.isAndroid) {
        _volumeSub = SystemVolume.instance.changes.listen(_onSystemVolume);
      }
    } catch (e) {
      debugPrint('[Player] AudioSession configuration failed: $e');
    }
  }

  // ── 1.31.0: Audiofokus und Stummschaltung ──────────────────────────────

  /// Kurze Hinweise an den Nutzer.
  void Function(String message)? onNotice;

  FocusLevel _focusLevel = AudioFocusSettings.instance.level;
  bool _ducked = false;
  bool _pausedByCall = false;
  bool _inCall = false;
  Timer? _callTimer;
  Timer? _muteTimer;
  StreamSubscription<double>? _volumeSub;

  Future<void> _onInterruptionBegin(AudioInterruptionType type) async {
    if (!_isPlaying || _isRenderingRemotely || _jukeboxService.enabled) return;
    if (type == AudioInterruptionType.duck) {
      if (_focusLevel == FocusLevel.duck) {
        // Meist macht Android das selbst und meldet sich hier gar nicht.
        _ducked = true;
        await _applyReplayGain(_currentSong);
        return;
      }
      if (_focusLevel != FocusLevel.pauseAlways) return;
    }
    _ducked = false;
    _wasPlayingBeforeInterruption = true;
    await _fadeOutAndPause();
    if (await _isInCall()) {
      _pausedByCall = true;
    } else {
      // Der Fokus geht manchmal kurz vor dem Anruf verloren.
      await Future.delayed(const Duration(seconds: 1));
      if (_wasPlayingBeforeInterruption && await _isInCall()) {
        _pausedByCall = true;
      }
    }
  }

  Future<void> _onInterruptionEnd() async {
    if (_ducked) {
      _ducked = false;
      await _applyReplayGain(_currentSong);
    }
    final afterCall = _pausedByCall;
    _pausedByCall = false;
    if (!_wasPlayingBeforeInterruption || _isManuallyPaused) return;
    _wasPlayingBeforeInterruption = false;
    if (afterCall && !AudioFocusSettings.instance.resumeAfterCall) return;
    await _fadeInAndResume();
  }

  Future<bool> _isInCall() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final mode = await AndroidAudioManager().getMode();
      return mode == AndroidAudioHardwareMode.ringtone ||
          mode == AndroidAudioHardwareMode.inCall ||
          mode == AndroidAudioHardwareMode.inCommunication;
    } catch (_) {
      return false;
    }
  }

  /// Stufe "Nur Anrufe": Ohne angemeldeten Fokus meldet Android den Anruf
  /// nicht, daher sieht Musly während der Wiedergabe jede Sekunde nach.
  Future<void> _watchCalls() async {
    if (_callTimer != null) return;
    _callTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (_focusLevel != FocusLevel.calls || (!_isPlaying && !_pausedByCall)) {
        timer.cancel();
        _callTimer = null;
        return;
      }
      final inCall = await _isInCall();
      if (inCall == _inCall) return;
      _inCall = inCall;
      if (!inCall) {
        if (_pausedByCall) await _onInterruptionEnd();
      } else if (_isPlaying && !_isRenderingRemotely) {
        _pausedByCall = true;
        _wasPlayingBeforeInterruption = true;
        await _fadeOutAndPause();
      }
    });
    // Wer während eines Anrufs auf Play drückt, will das so.
    _inCall = await _isInCall();
  }

  Future<void> _onFocusSettingsChanged() async {
    final level = AudioFocusSettings.instance.level;
    if (level == _focusLevel) return;
    _focusLevel = level;
    try {
      // Neu anmelden, damit Android die neue Stufe kennt.
      final session = await AudioSession.instance;
      await session.setActive(false);
      if (_isPlaying && !_isRenderingRemotely) await _requestFocus();
    } catch (e) {
      debugPrint('[Player] focus change error: $e');
    }
  }

  Future<void> _requestFocus() async {
    if (kIsWeb) return;
    if (Platform.isAndroid && !_focusLevel.requestsFocus) {
      if (_focusLevel == FocusLevel.calls) unawaited(_watchCalls());
      return;
    }
    try {
      final session = await AudioSession.instance;
      // Nur auf der Stufe "leiser" darf Android selbst leiser drehen, sonst
      // entscheidet Musly.
      await session.setActive(true,
          androidWillPauseWhenDucked: _focusLevel != FocusLevel.duck);
    } catch (e) {
      debugPrint('[Player] setActive error: $e');
    }
  }

  /// Vor jedem Abspielen. false = es darf gerade nicht gespielt werden.
  Future<bool> _prepareOutput() async {
    if (AudioFocusSettings.instance.blockWhenMuted && await _isMuted()) {
      await _audioPlayer.pause();
      _isPlaying = false;
      notifyListeners();
      _updateAndroidAuto();
      onNotice?.call('Die Lautstärke ist 0.');
      return false;
    }
    await _requestFocus();
    return true;
  }

  Future<bool> _isMuted() async {
    if (kIsWeb || !Platform.isAndroid || UsbDacService.instance.direct) {
      return false;
    }
    try {
      return await SystemVolume.instance.get() <= 0;
    } catch (_) {
      return false;
    }
  }

  void _onSystemVolume(double volume) {
    _muteTimer?.cancel();
    if (volume > 0) return;
    // Kurz abwarten: Beim Ziehen am Regler oder beim Gerätewechsel steht die
    // Lautstärke manchmal nur einen Augenblick auf 0.
    _muteTimer = Timer(const Duration(milliseconds: 400), () async {
      if (!AudioFocusSettings.instance.pauseWhenMuted ||
          !_isPlaying ||
          _isRenderingRemotely ||
          _jukeboxService.enabled ||
          !await _isMuted()) {
        return;
      }
      await pause();
      onNotice?.call('Pausiert, weil der Ton aus ist.');
    });
  }

  // ── 1.30.0: Kopfhörer und Lautsprecher ─────────────────────────────────

  /// Die Wiedergabe steht, weil ein Gerät getrennt wurde.
  bool _pausedByDisconnect = false;
  Timer? _connectTimer;

  /// Pausiert sofort und ohne Ausblenden, sonst wäre die Musik noch kurz über
  /// den Lautsprecher zu hören.
  Future<void> _pauseForDisconnect() async {
    _stopFade();
    _isPlaying = false;
    _pausedByDisconnect = true;
    await _audioPlayer.pause();
    notifyListeners();
    _updateAndroidAuto();
    await _applyReplayGain(_currentSong);
  }

  Future<void> _onOutputDisconnected() async {
    if (!_isPlaying ||
        _isRenderingRemotely ||
        !HeadsetSettings.instance.pauseOnDisconnect) {
      return;
    }
    _wasPlayingBeforeInterruption = false;
    _isManuallyPaused = true;
    await _pauseForDisconnect();
  }

  void _onAudioDevicesChanged(AudioDevicesChangedEvent event) {
    // Ohne angemeldeten Audiofokus kommt das schnellere Signal
    // "becomingNoisy" nicht an.
    if (!_focusLevel.requestsFocus && HeadsetSettings.isDisconnect(event)) {
      unawaited(_onOutputDisconnected());
    }
    final connected = HeadsetSettings.instance.onDevicesChanged(event);
    if (event.devicesRemoved.isNotEmpty) _connectTimer?.cancel();
    if (connected == null) return;
    // Bluetooth braucht nach dem Verbinden einen Moment, bis der Ton wirklich
    // dort ankommt.
    _connectTimer?.cancel();
    _connectTimer = Timer(
      Duration(
          milliseconds: connected == HeadsetConnection.bluetooth ? 1500 : 600),
      () {
        if (_isPlaying ||
            (_currentSong == null && !_isPlayingRadio) ||
            _isRenderingRemotely ||
            _jukeboxService.enabled ||
            !HeadsetSettings.instance.resumesOn(connected,
                pausedByDisconnect: _pausedByDisconnect)) {
          return;
        }
        unawaited(play());
      },
    );
  }

  /// Vorspulen über die Kopfhörertaste.
  Future<void> seekBy(Duration step) async {
    var target = _position + step;
    final end = _duration - const Duration(seconds: 1);
    if (_duration > Duration.zero && target > end) target = end;
    if (target < Duration.zero) target = Duration.zero;
    await seek(target);
  }

  final bool _audioFocusDenied = false;
  bool get audioFocusDenied => _audioFocusDenied;

  VoidCallback? onAudioFocusDenied;

  Future<void> _ensureAudioFocus(Future<void> Function() onGranted) async {
    if (await _prepareOutput()) await onGranted();
  }

  Future<void> _onSongComplete() async {
    if (_isPlayingRadio) return pause(); // Sender hat die Übertragung beendet
    if (_currentSong != null && _currentSong!.isLocal != true) {
      if (_canScrobble(_currentSong!)) {
        _subsonicService
            .scrobble(_currentSong!.id, submission: true)
            .catchError((
          e,
        ) {
          _offlineService.queueScrobble(_currentSong!.id, submission: true);
        });
      }
    }

    if (_currentSong != null && _recommendationService != null) {
      _recommendationService!.trackSongPlay(
        _currentSong!,
        durationPlayed: _duration.inSeconds,
        completed: true,
      );
    }

    _check50SongsMilestone()
        .catchError((e) => debugPrint('[Player] Milestone check error: $e'));

    if (_sleepTimerEndCurrentSong) {
      _doSleepTimerStop();
      return;
    }

    // v182: "Hören Sie nach diesem Lied auf".
    if (_stopAfterSongId != null && _stopAfterSongId == _currentSong?.id) {
      _stopAfterSongId = null;
      await pause();
      notifyListeners();
      return;
    }

    if (_concatenatingSource != null && !_isRenderingRemotely) {
      await _handleEndOfQueue();
      return;
    }

    if (_repeatMode == RepeatMode.one ||
        (_repeatMode == RepeatMode.all && _queue.length == 1)) {
      await seek(Duration.zero);
      await play();
    } else if (_currentIndex < _queue.length - 1 ||
        _repeatMode == RepeatMode.all ||
        _shuffleEnabled) {
      _checkAndRefillAutoQueue().catchError((_) {});
      await skipNext(manual: false);
    } else if (_isRadioQueue || _autoDjService.isEnabled) {
      await _checkAndRefillAutoQueue();
      if (_currentIndex < _queue.length - 1) {
        await skipNext(manual: false);
      } else {
        await _handleEndOfQueue();
      }
    } else {
      await _handleEndOfQueue();
    }
  }

  Future<void> _handleEndOfQueue() async {
    if (_autoDjService.isEnabled || _isRadioQueue) {
      await _checkAndRefillAutoQueue();

      if (_currentIndex < _queue.length - 1) {
        await skipToIndex(_currentIndex + 1);
        return;
      }
    }
    if (_repeatMode != RepeatMode.off || _queue.isEmpty) return;

    final stopOnly = _effSongEnd != SongEndAction.next ||
        _effQueueEnd == QueueEndAction.stop;
    if (stopOnly) {
      // Titel pausieren und an dessen Anfang setzen; bei "Wiedergabe
      // beenden" (Warteschlange) und "Aktuellen Song = Erster Song" auf den
      // ersten Song der Warteschlange springen.
      await pause();
      if (_simpleChoice == null &&
          _queueEndAction == QueueEndAction.stop &&
          _endSetFirstSong &&
          _queue.isNotEmpty) {
        await _audioPlayer.seek(Duration.zero, index: 0);
      } else {
        await _audioPlayer.seek(Duration.zero);
      }
      _position = Duration.zero;
      notifyListeners();
    } else {
      // Nächste Warteschlange: zufällig gemischte Neuauflage.
      final next = List<Song>.from(_queue)..shuffle();
      await playSong(next.first, playlist: next, startIndex: 0);
    }
  }

  Future<void> _checkAndRefillAutoQueue() async {
    if (_isRefillingQueue) return;
    final bool shouldRefillAutoDj = _autoDjService.isEnabled &&
        _autoDjService.shouldAddSongs(_currentIndex, _queue.length);
    final bool shouldRefillRadio =
        _isRadioQueue && (_queue.length - _currentIndex <= 3);

    if (!shouldRefillAutoDj && !shouldRefillRadio) return;

    _isRefillingQueue = true;
    try {
      if (shouldRefillAutoDj) {
        await _addAutoDjSongs();
      } else if (shouldRefillRadio) {
        final seedSong = _queue.isNotEmpty ? _queue.last : _currentSong;
        if (seedSong != null) {
          await _fetchAndQueueRadioTracks(seedSong, isRefill: true);
        }
      }
    } catch (e) {
      debugPrint('[Player] _checkAndRefillAutoQueue error: $e');
    } finally {
      _isRefillingQueue = false;
    }
  }

  Future<void> _check50SongsMilestone() async {
    final count = await _storageService.incrementListenedSongsCount();
    final alreadyShown = await _storageService.is50SongsMilestoneShown();

    if (count >= 50 && !alreadyShown) {
      final isForeground =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (isForeground) {
        await _storageService.set50SongsMilestoneShown(true);
        await _storageService.set50SongsMilestonePending(false);
        await pause();
        onMilestone50Triggered?.call();
      } else {
        await _storageService.set50SongsMilestonePending(true);
      }
    }
  }

  Future<void> checkPending50Milestone() async {
    final isPending = await _storageService.is50SongsMilestonePending();
    final isShown = await _storageService.is50SongsMilestoneShown();
    final isForeground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

    if (isPending && !isShown && isForeground) {
      await _storageService.set50SongsMilestoneShown(true);
      await _storageService.set50SongsMilestonePending(false);
      await pause();
      onMilestone50Triggered?.call();
    }
  }

  Future<void> playSongWithRadio(Song song) async {
    _isRadioQueue = true;
    await playSong(song);

    _fetchAndQueueRadioTracks(song).catchError((e) {
      debugPrint('[Player] _fetchAndQueueRadioTracks error: $e');
    });
  }

  Future<void> _fetchAndQueueRadioTracks(Song song,
      {bool isRefill = false}) async {
    if (!isRefill && _currentSong?.id != song.id) return;
    try {
      List<Song> similar =
          await _subsonicService.getSimilarSongs(song.id, count: 25);

      if (similar.isEmpty &&
          song.genre != null &&
          song.genre!.trim().isNotEmpty) {
        try {
          similar = await _subsonicService.getRandomSongs(
              size: 25, genre: song.genre!.trim());
        } catch (_) {}
      }

      if (similar.isEmpty &&
          song.artistId != null &&
          song.artistId!.trim().isNotEmpty) {
        try {
          similar = await _subsonicService.getArtistTopSongs(song.artistId!,
              count: 25);
        } catch (_) {}
      }
      if (similar.isEmpty &&
          song.artist != null &&
          song.artist!.trim().isNotEmpty) {
        try {
          final res = await _subsonicService.search(song.artist!);
          similar = res.songs.where((s) => s.id != song.id).toList();
        } catch (_) {}
      }

      if (similar.isEmpty) {
        try {
          similar = await _subsonicService.getRandomSongs(size: 25);
        } catch (_) {}
      }

      if (similar.isNotEmpty) {
        final existingIds = _queue.map((s) => s.id).toSet();
        final toAdd =
            similar.where((s) => !existingIds.contains(s.id)).toList();
        if (toAdd.isNotEmpty) {
          _queue.addAll(toAdd);
          if (_concatenatingSource != null && !_isRenderingRemotely) {
            for (final s in toAdd) {
              try {
                final source = await _buildAudioSourceForSong(s);
                _concatenatingSource!.add(source);
              } catch (e) {
                debugPrint(
                    'Error adding radio song to concatenating source: $e');
              }
            }
          }
          if (_upnpService.isConnected && _currentIndex + 1 < _queue.length) {
            _queueNextSongForUpnp(_queue[_currentIndex + 1]).catchError((_) {});
          }
          notifyListeners();
          _saveQueueState();
          debugPrint(
              '[Player] Auto queue refilled with ${toAdd.length} similar songs based on "${song.title}"');
        }
      }
    } catch (e) {
      debugPrint('[Player] _fetchAndQueueRadioTracks failed: $e');
    }
  }

  Future<void> playSong(
    Song song, {
    List<Song>? playlist,
    int? startIndex,
    Duration? initialPosition,
    // v182: Name der neuen Warteschlange (z. B. Name der Wiedergabeliste).
    String? queueName,
    // v182: false = gespeicherte Warteschlange laden (keine neue anlegen,
    // nicht neu mischen).
    bool registerQueue = true,
    bool openPlayer = true,
    bool forceQueue = false,
    // v183: auch bei gleicher Liste eine neue Warteschlange anlegen, und
    // die ursprüngliche Reihenfolge (IDs) dafür.
    bool forceNewQueue = false,
    List<String>? queueOrigin,
    // 1.35.0: schon gemischte Liste auch bei Zufallswiedergabe so lassen.
    bool keepOrder = false,
  }) async {
    // Jedes Antippen eines Songs zum Abspielen schickt auf den
    // Now-Playing-Tab (Position 2 in der Navigationsleiste),
    // analog zu Musicolet.
    if (openPlayer) NavigationHelper.switchToTab(1);

    if (_currentSong?.id == song.id && !_isPlayingRadio && !forceQueue) {
      if (initialPosition != null && initialPosition > Duration.zero) {
        await seek(initialPosition);
      }
      if (!_isPlaying) {
        await play();
      }
      return;
    }

    // 1.38.0: Kommt man vom Radio, gilt die Stelle von vorher.
    final leftAt = _isPlayingRadio ? _radioReturnPosition : null;
    _isPlayingRadio = false;
    _currentRadioStation = null;
    _radioConnecting = false;

    if (_jukeboxService.enabled) {
      final targetPlaylist = (playlist ?? [song]).toList();
      final targetIndex = startIndex ??
          targetPlaylist
              .indexWhere((s) => s.id == song.id)
              .clamp(0, targetPlaylist.length - 1);
      await _jukeboxService.setQueue(
        _subsonicService,
        targetPlaylist,
        startIndex: targetIndex,
      );
      _isPlaying = true;
      _isLoading = false;
      notifyListeners();
      _updateAllServices();
      _updateAndroidAuto();
      return;
    }

    debugPrint(
        '[Player] ▶ playSong: "${song.title}" by ${song.artist ?? 'unknown'} (id=${song.id} local=${song.isLocal})');
    _isLoading = true;
    notifyListeners();

    try {
      if (playlist != null) {
        bool isSameQueue = _queue.length == playlist.length;
        if (isSameQueue) {
          for (int i = 0; i < _queue.length; i++) {
            if (_queue[i].id != playlist[i].id) {
              isSameQueue = false;
              break;
            }
          }
        }

        if (isSameQueue &&
            !forceNewQueue &&
            _concatenatingSource != null &&
            !_isRenderingRemotely) {
          final targetIndex =
              startIndex ?? playlist.indexWhere((s) => s.id == song.id);
          if (targetIndex != -1 && targetIndex != _currentIndex) {
            _userSkipAt = DateTime.now(); // v182
            await _audioPlayer.seek(Duration.zero, index: targetIndex);
            // Wer einen Song antippt, will ihn hören - auch wenn die
            // Wiedergabe vorher pausiert war.
            if (!_isPlaying) {
              await play();
            }
            return;
          } else if (targetIndex == _currentIndex && !_isPlaying) {
            await play();
            return;
          }
        }

        // v178: Bei eingeschalteter Zufallswiedergabe die Liste gleich
        // gemischt in die Warteschlange legen (angetippter Song zuerst).
        // Vorher lag sie in Listenreihenfolge darin: Überspringen wählte
        // zwar zufällig, aber am Songende spielte der Player einfach den
        // nächsten Titel der Liste.
        final tapped =
            startIndex ?? playlist.indexWhere((s) => s.id == song.id);
        // v182: neue Liste = neue Warteschlange; die bisherige wird
        // abgelegt.
        final startsNewQueue = (!isSameQueue || forceNewQueue) && registerQueue;
        // 1.35.0: Gibt es schon eine Warteschlange mit diesem Namen?
        var sameName = SameNameQueue.keepBoth;
        final twin = startsNewQueue && !forceNewQueue && queueName != null
            ? _queueMgr.byName(queueName)
            : null;
        if (twin != null) {
          sameName = AdvancedSettings.instance.sameNameQueue;
          if (sameName == SameNameQueue.ask) {
            sameName =
                await onAskSameName?.call(twin.name) ?? SameNameQueue.keepBoth;
          }
        }
        final replaceId =
            sameName == SameNameQueue.keepBoth ? null : twin?.id;
        final kept = sameName != SameNameQueue.merge || twin == null
            ? const <Song>[]
            : _queueMgr.isActive(twin) && _queue.isNotEmpty
                ? List<Song>.of(_queue)
                : await _queueMgr.ensureLoaded(twin);
        if (startsNewQueue &&
            _queue.isNotEmpty &&
            replaceId != _queueMgr.activeId) {
          _queueMgr.archiveActive(_queue, _currentIndex, leftAt ?? _position);
        }
        final shuffleNow = startsNewQueue &&
            _shuffleEnabled &&
            !keepOrder &&
            playlist.length > 1;
        if (shuffleNow) {
          final rest = <Song>[
            for (var i = 0; i < playlist.length; i++)
              if (i != tapped) playlist[i],
          ]..shuffle();
          _queue = [song, ...rest];
          _currentIndex = 0;
        } else {
          _queue = List.from(playlist);
          _currentIndex = tapped;
          if (_currentIndex == -1) _currentIndex = 0;
        }
        if (kept.isNotEmpty) {
          // Zusammenführen: die neuen Titel hinten anhängen.
          final known = {for (final s in kept) s.id};
          _queue = [...kept, ..._queue.where((s) => !known.contains(s.id))];
          _currentIndex = _queue.indexWhere((s) => s.id == song.id);
        }
        _shuffleHistory.clear();
        if (startsNewQueue) {
          _queueMgr.createActive(
            queueName ?? 'Warteschlange',
            originIds: queueOrigin ??
                (shuffleNow && kept.isEmpty
                    ? playlist.map((s) => s.id).toList()
                    : null),
            replaceId: replaceId,
          );
        }
      } else if (_queue.isEmpty || !_queue.any((s) => s.id == song.id)) {
        if (registerQueue && _queue.isNotEmpty) {
          _queueMgr.archiveActive(_queue, _currentIndex, leftAt ?? _position);
        }
        _queue = [song];
        _currentIndex = 0;
        _shuffleHistory.clear();
        if (registerQueue) _queueMgr.createActive(queueName ?? song.title);
      } else {
        _currentIndex = startIndex ?? _queue.indexWhere((s) => s.id == song.id);
      }
      _currentSong = song;
      _lastPreloadedSongId = null;
      _resolvedArtworkUrl = _resolveInitialArtworkUrl(song);
      _position = Duration.zero;

      _resetScrobbleTracking(song);
      if (initialPosition == null || initialPosition == Duration.zero) {
        initialPosition = _resumePosition(song);
      }
      notifyListeners();
      _saveQueueState();

      _updateAndroidAuto();

      _refreshArtworkUrl().catchError((_) {});

      Timer(const Duration(milliseconds: 1200), () {
        final next = _getNextSongToPreload();
        if (next != null && next.id != song.id) {
          _preloadSong(next).catchError((_) {});
        }
      });

      if (_castService.isConnected) {
        _castWasPlaying = false;
        if (_audioPlayer.playing) await _audioPlayer.stop();

        final playUrl = song.isLocal == true && song.path != null
            ? Uri.file(song.path!).toString()
            : SubsonicAuth.forExternalDevice(
                await _subsonicService.resolveStreamUrlAsync(song));
        final coverUrl = song.isLocal == true && song.coverArt != null
            ? song.coverArt!
            : SubsonicAuth.forExternalDevice(_subsonicService
                .getCoverArtUrl(song.coverArt ?? song.id, size: 800));
        final mimeType =
            song.contentType ?? UpnpService.mimeTypeFromSuffix(song.suffix);

        final success = await _castService.loadMedia(
          url: playUrl,
          title: song.title,
          artist: song.artist ?? 'Unknown Artist',
          imageUrl: coverUrl,
          albumName: song.album,
          trackNumber: song.track,
          duration:
              song.duration != null ? Duration(seconds: song.duration!) : null,
          playPosition: initialPosition ?? Duration.zero,
          contentType: mimeType,
          autoPlay: true,
        );

        if (song.isLocal != true) {
          if (_offlineService.isOfflineMode) {
            _offlineService.queueScrobble(song.id, submission: false);
          } else {
            _subsonicService
                .scrobble(song.id, submission: false)
                .catchError((e) {
              _offlineService.queueScrobble(song.id, submission: false);
            });
          }
        }

        _isPlaying = success;
        _isLoading = false;
        if (initialPosition != null && initialPosition > Duration.zero) {
          _position = initialPosition;
          _positionController.add(initialPosition);
        }
        notifyListeners();
        _updateAllServices();
        _updateAndroidAuto();
        return;
      } else if (_upnpService.isConnected) {
        // Claim this switch. Each await below lets another press start a
        // second pipeline; without a token an older one's Stop can land after
        // a newer one's Play, leaving the renderer on a track nobody asked for.
        final switchGeneration = ++_remoteSwitchGeneration;
        bool superseded() {
          if (switchGeneration == _remoteSwitchGeneration) return false;
          debugPrint('UPnP: switch #$switchGeneration superseded by '
              '#$_remoteSwitchGeneration — abandoning "${song.title}"');
          return true;
        }

        _upnpWasPlaying = false;
        debugPrint(
          'UPnP: playSong() taking UPnP branch, isConnected=${_upnpService.isConnected}',
        );
        if (_audioPlayer.playing) await _audioPlayer.stop();
        if (superseded()) return;

        final playUrl = song.isLocal == true && song.path != null
            ? Uri.file(song.path!).toString()
            : SubsonicAuth.forExternalDevice(
                await _subsonicService.resolveStreamUrlAsync(song));
        if (superseded()) return;

        try {
          final mimeType =
              song.contentType ?? UpnpService.mimeTypeFromSuffix(song.suffix);
          final success = await _upnpService.loadAndPlay(
            url: playUrl,
            title: song.title,
            artist: song.artist ?? 'Unknown Artist',
            album: song.album,
            albumArtUrl: song.coverArt != null
                ? SubsonicAuth.forExternalDevice(_subsonicService
                    .getCoverArtUrl(song.coverArt, size: 800))
                : null,
            durationSecs: song.duration,
            contentType: mimeType,
          );
          if (superseded()) return;
          if (!success) {
            _upnpService.disconnect();
            debugPrint(
                'UPnP playback failed (retries exhausted), disconnected');
            return;
          }
        } catch (e) {
          // A superseded switch must not tear down the connection a newer one
          // is using.
          if (superseded()) return;
          _upnpService.disconnect();
          debugPrint('UPnP playback failed, disconnected: $e');
          rethrow;
        }
        _currentUpnpTrackUrl = UpnpService.canonicalUri(playUrl);
        // Anything pre-queued belonged to the track we just replaced.
        _nextUpnpTrackUrl = null;
        _isPlaying = true;
        _isLoading = false;
        if (initialPosition != null && initialPosition > Duration.zero) {
          _position = initialPosition;
          _positionController.add(initialPosition);
          await _upnpService.seek(initialPosition);
        }
        notifyListeners();
        _updateAllServices();
        _updateAndroidAuto();

        if (_currentIndex + 1 < _queue.length) {
          _queueNextSongForUpnp(_queue[_currentIndex + 1]).catchError((_) {});
        }
        return;
      } else {

        final youtubeSource = song.isLocal != true
            ? await _subsonicService.getYoutubeAudioSource(song)
            : null;

        if (youtubeSource != null) {
          _concatenatingSource = null;
          await _audioPlayer.setAudioSource(youtubeSource);
          _applyReplayGain(song).catchError((_) {});
          await _startPlayback(initialPosition);
        } else if (_subsonicService.isYoutube) {
          _concatenatingSource = null;
          final String playUrl;
          if (song.isLocal == true && song.path != null) {
            playUrl = Uri.file(song.path!).toString();
          } else {
            final offlinePath = _offlineService.getLocalPath(song.id);
            if (offlinePath != null) {
              playUrl = 'file://$offlinePath';
            } else {
              playUrl = await _subsonicService.resolveStreamUrlAsync(song);
            }
          }
          await _audioPlayer.setUrl(playUrl);
          _applyReplayGain(song).catchError((_) {});
          await _startPlayback(initialPosition);
        } else if (_gaplessEnabled) {
          try {
            await _buildAndSetConcatenatingSource(initialIndex: _currentIndex);
          } catch (e) {
            if (!_hasPlayedOnce) {
              debugPrint(
                'First playback failed (Android 16 Media3 issue), retrying: $e',
              );
              await Future.delayed(const Duration(milliseconds: 100));
              await _buildAndSetConcatenatingSource(
                  initialIndex: _currentIndex);
              _hasPlayedOnce = true;
            } else {
              rethrow;
            }
          }
          _applyReplayGain(song).catchError((_) {});
          await _startPlayback(initialPosition);
        } else {
          final String playUrl;
          if (song.isLocal == true && song.path != null) {
            playUrl = Uri.file(song.path!).toString();
          } else {
            final offlinePath = _offlineService.getLocalPath(song.id);
            if (offlinePath != null) {
              playUrl = 'file://$offlinePath';
            } else {
              playUrl = _streamUrl(song);
            }
          }

          if (song.isLocal == true ||
              _offlineService.getLocalPath(song.id) != null) {
            await _audioPlayer.setUrl(playUrl);
          } else {
            await _audioPlayer.setAudioSource(await _streamSource(song));
          }
          await _applyReplayGain(song);
          await _startPlayback(initialPosition);
        }
      }

      if (song.isLocal != true) {
        if (_offlineService.isOfflineMode) {
          _offlineService.queueScrobble(song.id, submission: false);
        } else {
          _subsonicService.scrobble(song.id, submission: false).catchError((e) {
            _offlineService.queueScrobble(song.id, submission: false);
          });

          _offlineService
              .flushPendingScrobbles(_subsonicService)
              .catchError((e) {
            debugPrint('Scrobble flush failed: $e');
          });
        }
      }

      if (_recommendationService != null) {
        _recommendationService!.trackSongPlay(
          song,
          durationPlayed: 0,
          completed: false,
        );
      }

      _updateAndroidAuto();
    } catch (e) {
      debugPrint('[Player] ✗ Error playing song "${song.title}": $e');
      _isPlaying = false;
      _position = Duration.zero;
      _updateAndroidAuto();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Startet die geladene Quelle, auf Wunsch mitten im Titel.
  Future<void> _startPlayback(Duration? from) async {
    if (from != null && from > Duration.zero) await _audioPlayer.seek(from);
    await _ensureAudioFocus(() async {
      // Nicht abwarten: play() ist erst fertig, wenn wieder pausiert wird.
      unawaited(_audioPlayer.play().catchError((Object e) {
        debugPrint('[Player] play: $e');
      }));
    });
  }

  // ── 1.35.0: Position einzelner Titel ──────────────────────────────────

  /// Fragt, ob [song] an der gemerkten Stelle weitergehen soll. Setzt der
  /// Hauptbildschirm.
  void Function(Song song, Duration position)? onAskResume;

  /// Fragt, was mit der vorhandenen Warteschlange gleichen Namens geschieht.
  Future<SameNameQueue?> Function(String name)? onAskSameName;

  /// Stelle, an der [song] sofort weitergehen soll. Soll erst gefragt werden,
  /// kommt null und die Frage erscheint.
  Duration? _resumePosition(Song song) {
    final saved = TrackPositions.instance.of(song);
    if (saved == null) return null;
    if (!AdvancedSettings.instance.askToResume) return saved;
    if (!_inBackground) onAskResume?.call(song, saved);
    return null;
  }

  // ── Internetradio ───────────────────────────────────────────────────────

  Future<void> playRadioStation(RadioStation station) async {
    if (_isPlayingRadio && _currentRadioStation?.id == station.id) {
      await togglePlayPause();
      return;
    }
    NavigationHelper.switchToTab(1);

    if (!_isPlayingRadio) {
      // 1.38.0: Die Warteschlange bleibt samt Titel und Stelle erhalten.
      _radioReturnPosition = _position;
      if (_queue.isNotEmpty) {
        _queueMgr.persistActive(_queue, _currentIndex, _position);
      }
      TrackPositions.instance.commit();
    }
    _stopFade();
    _currentSong = null;
    _concatenatingSource = null;
    _resolvedArtworkUrl = null;
    _isPlayingRadio = true;
    _currentRadioStation = station;
    _position = Duration.zero;
    _duration = Duration.zero;
    _saveQueueState();
    await play();
  }

  /// Verbindet neu, statt dort weiterzuspielen, wo pausiert wurde: Radio ist
  /// live, und viele Sender trennen die Verbindung während der Pause.
  Future<void> _connectRadio(RadioStation station) async {
    final attempt = ++_radioAttempt;
    bool outdated() =>
        attempt != _radioAttempt ||
        !_isPlayingRadio ||
        _currentRadioStation?.id != station.id;

    _radioConnecting = true;
    notifyListeners();
    _updateAndroidAuto();
    try {
      try {
        await _audioPlayer.setUrl(station.streamUrl);
      } catch (e) {
        if (outdated() || _hasPlayedOnce) rethrow;
        debugPrint(
          'First radio playback failed (Android 16 Media3 issue), retrying: $e',
        );
        await Future.delayed(const Duration(milliseconds: 100));
        if (outdated()) return;
        await _audioPlayer.setUrl(station.streamUrl);
        _hasPlayedOnce = true;
      }
      // Während des Verbindens pausiert oder etwas anderes gestartet?
      if (outdated() || _isManuallyPaused) return;
      await _audioPlayer.setVolume(_targetVolume(null));
      await _ensureAudioFocus(() async {
        // Nicht abwarten: play() ist erst fertig, wenn wieder pausiert wird.
        unawaited(_audioPlayer.play().catchError((Object e) {
          debugPrint('[Player] Radio: $e');
        }));
      });
    } catch (e) {
      debugPrint('Error playing radio station: $e');
      if (outdated() || _isManuallyPaused) return;
      await _audioPlayer.pause();
      _isPlaying = false;
      onNotice?.call('„${station.name}“ ist nicht erreichbar.');
    } finally {
      if (!outdated()) {
        _radioConnecting = false;
        notifyListeners();
        _updateAndroidAuto();
      }
    }
  }

  /// Zurück zur Warteschlange, beim Titel von vorher an derselben Stelle.
  Future<void> _returnFromRadio({int? index, required bool play}) async {
    if (_queue.isEmpty) return;
    final at = (index ?? _currentIndex).clamp(0, _queue.length - 1);
    final from = at == _currentIndex ? _radioReturnPosition : Duration.zero;
    if (play) {
      await playSong(
        _queue[at],
        playlist: _queue,
        startIndex: at,
        initialPosition: from > Duration.zero ? from : null,
        registerQueue: false,
        openPlayer: false,
      );
    } else {
      await _loadQueuePaused(_queue, at, from);
    }
  }

  /// Beendet das Radio. Der Titel von vorher ist wieder da, aber pausiert.
  Future<void> stopRadio() async {
    if (!_isPlayingRadio) return;
    if (_queue.isNotEmpty) return _returnFromRadio(play: false);
    _isPlayingRadio = false;
    _currentRadioStation = null;
    _radioConnecting = false;
    _isPlaying = false;
    _audioHandler.clearNowPlaying();
    notifyListeners();
    await _audioPlayer.stop();
  }

  void _updateSystemServicesForRadio() {
    _windowsService.updatePlaybackState(
      song: null,
      isPlaying: _isPlaying,
      position: Duration.zero,
      duration: Duration.zero,
      artworkUrl: null,
    );
  }

  Future<void> play() async {
    _isManuallyPaused = false;
    _wasPlayingBeforeInterruption = false;
    _pausedByDisconnect = false;
    _pausedByCall = false;
    HeadsetSettings.instance.markAppOpened();

    final station = _currentRadioStation;
    if (_isPlayingRadio && station != null) return _connectRadio(station);

    if (_jukeboxService.enabled) {
      _isPlaying = true;
      notifyListeners();
      _updateAndroidAuto();
      await _jukeboxService.play(_subsonicService);
      return;
    }
    if (_castService.isConnected) {
      _isPlaying = true;
      notifyListeners();
      _updateAndroidAuto();
      if (_currentSong != null && _castService.mediaState.title == null) {
        await playSong(_currentSong!, initialPosition: _position);
      } else {
        await _castService.play();
      }
      return;
    } else if (_upnpService.isConnected) {
      _isPlaying = true;
      notifyListeners();
      _updateAndroidAuto();
      await _upnpService.play();
      return;
    } else {
      _isPlaying = true;
      notifyListeners();
      _updateAndroidAuto();

      if (_currentSong != null &&
          (_audioPlayer.audioSource == null ||
              _audioPlayer.processingState == ProcessingState.idle ||
              _audioPlayer.processingState == ProcessingState.completed)) {
        await _prepareCurrentSong();
      }
      await _ensureAudioFocus(() async {
        try {
          // Zusammen starten: play() ist erst fertig, wenn pausiert wird.
          await Future.wait([_fadeIn(), _audioPlayer.play()]);
        } catch (e) {
          debugPrint('Error playing audio: $e, attempting recovery...');
          if (_currentSong != null) {
            await _prepareCurrentSong();
            await Future.wait([_fadeIn(), _audioPlayer.play()]);
          }
        }
      });
      _isPlaying = _audioPlayer.playing;
      notifyListeners();
      _updateAndroidAuto();
    }
  }

  Future<void> pause() async {
    _isManuallyPaused = true;
    _wasPlayingBeforeInterruption = false;
    _pausedByDisconnect = false;
    _pausedByCall = false;
    _connectTimer?.cancel();
    _radioConnecting = false;

    if (_jukeboxService.enabled && !_isPlayingRadio) {
      _isPlaying = false;
      notifyListeners();
      _updateAndroidAuto();
      await _jukeboxService.pause(_subsonicService);
      return;
    }
    if (_castService.isConnected && !_isPlayingRadio) {
      _isPlaying = false;
      notifyListeners();
      _updateAndroidAuto();
      await _castService.pause();
      return;
    } else if (_upnpService.isConnected && !_isPlayingRadio) {
      _isPlaying = false;
      notifyListeners();
      _updateAndroidAuto();
      await _upnpService.pause();
      return;
    } else {
      _isPlaying = false;
      notifyListeners();
      _updateAndroidAuto();

      try {
        await _fadeOut(onComplete: () async {
          await _audioPlayer.pause();
        });
      } catch (e) {
        await _audioPlayer.pause();
      }

      _isPlaying = false;
      notifyListeners();
      _updateAndroidAuto();
    }
  }

  Future<void> pauseLocal() async {
    try {
      await _audioPlayer.pause();
    } catch (_) {}
    _isPlaying = false;
    notifyListeners();
  }

  Future<void> stop() async {
    _radioConnecting = false;
    if (_isPlayingRadio) {
      _isManuallyPaused = true;
      await _audioPlayer.stop();
    } else if (_castService.isConnected) {
      await _castService.stop();
    } else if (_upnpService.isConnected) {
      _upnpWasPlaying = false;
      await _upnpService.stop();
    } else {
      await _audioPlayer.stop();
    }

    _isPlaying = false;
    _position = Duration.zero;
    notifyListeners();
    _updateAndroidAuto();
  }

  void _stopFade() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _isFading = false;
  }

  Future<void> _fadeIn() async {
    _stopFade();
    final target = _targetVolume(_currentSong);

    if (!_fadeSettingsService.getFadeEnabled() ||
        UsbDacService.instance.direct) {
      await _audioPlayer.setVolume(target);
      return;
    }

    final fadeDurationMs = _fadeSettingsService.getFadeDurationMs();
    final steps = 20;
    final stepDurationMs = fadeDurationMs ~/ steps;
    final volumeStep = target / steps;

    _isFading = true;
    await _audioPlayer.setVolume(0.0);

    var currentStep = 0;
    _fadeTimer =
        Timer.periodic(Duration(milliseconds: stepDurationMs), (timer) async {
      if (!_isFading || currentStep >= steps) {
        timer.cancel();
        _isFading = false;
        return;
      }
      currentStep++;
      final newVolume = volumeStep * currentStep;
      await _audioPlayer.setVolume(newVolume.clamp(0.0, target));
    });
  }

  Future<void> _fadeOut({Future<void> Function()? onComplete}) async {
    _stopFade();

    if (!_fadeSettingsService.getFadeEnabled() ||
        UsbDacService.instance.direct) {
      if (onComplete != null) await onComplete();
      return;
    }

    final fadeDurationMs = _fadeSettingsService.getFadeDurationMs();
    final steps = 10;
    final stepDurationMs = fadeDurationMs ~/ steps;
    final currentVolume = _audioPlayer.volume;
    final volumeStep = currentVolume / steps;

    _isFading = true;
    final completer = Completer<void>();

    var currentStep = 0;
    _fadeTimer =
        Timer.periodic(Duration(milliseconds: stepDurationMs), (timer) async {
      if (!_isFading || currentStep >= steps) {
        timer.cancel();
        _isFading = false;
        if (onComplete != null) await onComplete();
        if (!completer.isCompleted) completer.complete();
        return;
      }
      currentStep++;
      final newVolume = currentVolume - (volumeStep * currentStep);
      await _audioPlayer.setVolume(newVolume.clamp(0.0, 1.0));
    });

    await completer.future.timeout(
      Duration(milliseconds: fadeDurationMs + 200),
      onTimeout: () {
        _stopFade();
        if (onComplete != null) onComplete();
      },
    );
  }

  Future<void> togglePlayPause() async {
    if (_isPlaying || radioConnecting) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> seek(Duration position) async {
    if (_isPlayingRadio) return;
    // v139: Wird vor A gespult, wird A zurückgesetzt.
    if (!_abJumping && _abA != null && position < _abA!) {
      _abA = null;
    }
    _position = position;
    notifyListeners();

    if (_jukeboxService.enabled) {
      return;
    }
    if (_castService.isConnected) {
      _position = position;
      _positionController.add(position);
      notifyListeners();
      await _castService.seek(position);
      return;
    } else if (_upnpService.isConnected) {
      _position = position;
      _positionController.add(position);
      notifyListeners();
      await _upnpService.seek(position);
      return;
    } else {
      await _audioPlayer.seek(position);
    }
  }

  Future<void> seekToProgress(double progress) async {
    final position = Duration(
      milliseconds: (progress * _duration.inMilliseconds).round(),
    );
    await seek(position);
  }

  Future<void> skipNext({bool manual = true}) async {
    if (_isPlayingRadio) return;
    if (_currentSong != null && _recommendationService != null) {
      final played = _position.inSeconds;
      final total = _duration.inSeconds;
      if (total > 0 && played < total * 0.8) {
        _recommendationService!.trackSkip(_currentSong!);
      } else if (played > 0) {
        _recommendationService!.trackSongPlay(
          _currentSong!,
          durationPlayed: played,
          completed: played >= total * 0.8,
        );
      }
    }

    if (_jukeboxService.enabled) {
      await _jukeboxService.skipNext(_subsonicService);
      return;
    }

    if (_autoDjService.shouldAddSongs(_currentIndex, _queue.length) ||
        (_isRadioQueue && _queue.length - _currentIndex <= 3)) {
      _checkAndRefillAutoQueue().catchError((_) {});
    }

    // v183: Am Ende der Warteschlange (manuell "Weiter") geht es in die
    // nächste Warteschlange bzw. wird eine neue aus derselben Liste gebaut.
    if (manual &&
        !_isRadioQueue &&
        !_autoDjService.isEnabled &&
        _queue.isNotEmpty &&
        _currentIndex >= _queue.length - 1 &&
        await _hopQueue(next: true)) {
      return;
    }

    // v183: Die Warteschlange ist bei Zufallswiedergabe bereits gemischt
    // – daher der Reihe nach weiter (vorher zufälliger Sprung, der nicht
    // zur angezeigten Reihenfolge passte).
    if (_concatenatingSource != null && !_isRenderingRemotely) {
      if (_currentIndex < _queue.length - 1) {
        _userSkipAt = DateTime.now(); // v182
        await _audioPlayer.seek(Duration.zero, index: _currentIndex + 1);
      } else if (_isRadioQueue || _autoDjService.isEnabled) {
        await _checkAndRefillAutoQueue();
        if (_currentIndex < _queue.length - 1) {
          _userSkipAt = DateTime.now(); // v182
          await _audioPlayer.seek(Duration.zero, index: _currentIndex + 1);
        }
      } else if (_repeatMode == RepeatMode.all) {
        _userSkipAt = DateTime.now(); // v182
        await _audioPlayer.seek(Duration.zero, index: 0);
      }
      return;
    }

    if (_currentIndex < _queue.length - 1) {
      _checkAndRefillAutoQueue().catchError((_) {});
      await skipToIndex(_currentIndex + 1);
    } else if (_isRadioQueue || _autoDjService.isEnabled) {
      await _checkAndRefillAutoQueue();
      if (_currentIndex < _queue.length - 1) {
        await skipToIndex(_currentIndex + 1);
      }
    } else if (_subsonicService.isYoutube && _currentSong != null) {
      final moreSimilar =
          await _subsonicService.getSimilarSongs(_currentSong!.id, count: 20);
      final existingIds = _queue.map((s) => s.id).toSet();
      final toAdd =
          moreSimilar.where((s) => !existingIds.contains(s.id)).toList();
      if (toAdd.isNotEmpty) {
        _queue.addAll(toAdd);
        notifyListeners();
        _saveQueueState();
        await skipToIndex(_currentIndex + 1);
      }
    } else if (_repeatMode == RepeatMode.all) {
      if (_queue.length == 1) {
        await seek(Duration.zero);
        await play();
      } else {
        await skipToIndex(0);
      }
    }
  }

  Future<void> _addAutoDjSongs() async {
    if (!_autoDjService.isEnabled) return;

    try {
      final songsToAdd = await _autoDjService.getSongsToQueue(
        currentSong: _currentSong,
        currentQueue: _queue,
        availableSongs: _libraryProvider?.cachedAllSongs,
      );

      if (songsToAdd.isNotEmpty) {
        _queue.addAll(songsToAdd);
        if (_concatenatingSource != null && !_isRenderingRemotely) {
          for (final song in songsToAdd) {
            try {
              final source = await _buildAudioSourceForSong(song);
              _concatenatingSource!.add(source);
            } catch (e) {
              debugPrint(
                  'Error adding AutoDJ song to concatenating source: $e');
            }
          }
        }
        if (_upnpService.isConnected && _currentIndex + 1 < _queue.length) {
          _queueNextSongForUpnp(_queue[_currentIndex + 1]).catchError((_) {});
        }
        notifyListeners();
        _saveQueueState();
        debugPrint('Auto DJ added ${songsToAdd.length} songs to queue');
      }
    } catch (e) {
      debugPrint('Auto DJ error: $e');
    }
  }

  /// Weiter/Zurück über ein Widget: wie von der Benachrichtigung aus.
  Future<void> skipFromOutside({required bool next}) =>
      next ? _audioHandler.skipToNext() : _audioHandler.skipToPrevious();

  Future<void> skipPrevious() async {
    if (_isPlayingRadio) return;
    if (_jukeboxService.enabled) {
      await _jukeboxService.skipPrevious(_subsonicService);
      return;
    }
    final restartAfter = AdvancedSettings.instance.restartAfterSeconds;
    if (restartAfter > 0 && _position.inSeconds > restartAfter) {
      await seek(Duration.zero);
      return;
    }

    // v183: Am Anfang der Warteschlange geht "Zurück" in die vorherige.
    if (!_isRadioQueue &&
        _queue.isNotEmpty &&
        _currentIndex <= 0 &&
        await _hopQueue(next: false)) {
      return;
    }

    if (_concatenatingSource != null && !_isRenderingRemotely) {
      if (_shuffleEnabled && _shuffleHistory.isNotEmpty) {
        final prevId = _shuffleHistory.removeLast();
        final prev = _queue.indexWhere((s) => s.id == prevId);
        if (prev != -1) {
          _userSkipAt = DateTime.now(); // v182
          await _audioPlayer.seek(Duration.zero, index: prev);
          return;
        }
      }
      if (_currentIndex > 0) {
        _userSkipAt = DateTime.now(); // v182
        await _audioPlayer.seek(Duration.zero, index: _currentIndex - 1);
      } else if (_repeatMode == RepeatMode.all && _queue.isNotEmpty) {
        _userSkipAt = DateTime.now(); // v182
        await _audioPlayer.seek(Duration.zero, index: _queue.length - 1);
      } else {
        await seek(Duration.zero);
      }
      return;
    }

    if (_shuffleEnabled && _shuffleHistory.isNotEmpty) {
      final prevId = _shuffleHistory.removeLast();
      final prev = _queue.indexWhere((s) => s.id == prevId);
      if (prev != -1) await skipToIndex(prev);
    } else if (_currentIndex > 0) {
      await skipToIndex(_currentIndex - 1);
    } else if (_repeatMode == RepeatMode.all && _queue.isNotEmpty) {
      if (_queue.length == 1) {
        await seek(Duration.zero);
        await play();
      } else {
        await skipToIndex(_queue.length - 1);
      }
    } else {
      await seek(Duration.zero);
    }
  }

  Future<void> skipToIndex(int index, {bool openPlayer = true}) async {
    if (index >= 0 && index < _queue.length) {
      if (_concatenatingSource != null && !_isRenderingRemotely) {
        _userSkipAt = DateTime.now(); // v182
        await _audioPlayer.seek(Duration.zero, index: index);
      } else {
        await playSong(_queue[index],
            playlist: _queue, startIndex: index, openPlayer: openPlayer);
      }
      _checkAndRefillAutoQueue().catchError((_) {});
    }
  }

  void toggleShuffle({bool? forceValue}) {
    _shuffleEnabled = forceValue ?? !_shuffleEnabled;
    _shuffleHistory.clear();
    if (_shuffleEnabled && _queue.length > 1 && _currentSong != null) {
      _shuffleQueue(all: AdvancedSettings.instance.shuffleAll);
    }
    _storageService.saveShuffleMode(_shuffleEnabled);
    notifyListeners();
    _updateAllServices();
  }

  /// Sortieren nach "Zufällig" (1.35.0).
  void randomizeQueue() {
    if (_queue.length < 2) return;
    _shuffleQueue(all: AdvancedSettings.instance.randomizeAll);
    notifyListeners();
  }

  /// Mischt nur die Titel NACH dem aktuellen; der laufende Song und alles
  /// davor bleiben unberührt. Bei [all] kommt der laufende Titel nach vorn und
  /// alle anderen gemischt dahinter. Die Wiedergabe läuft ohne Unterbrechung
  /// weiter (ein kompletter Neuaufbau der Quelle ließ sie hörbar stocken).
  void _shuffleQueue({required bool all}) {
    final cur = _currentIndex.clamp(0, _queue.length - 1);
    final before = _queue.sublist(0, cur);
    final tail = [if (all) ...before, ..._queue.sublist(cur + 1)]..shuffle();
    _queue = [if (!all) ...before, _queue[cur], ...tail];
    _currentIndex = all ? 0 : cur;
    final src = _concatenatingSource;
    if (src != null && tail.isNotEmpty) {
      _replaceSourceTail(src, cur, tail, dropBefore: all);
    }
    _saveQueueState();
  }

  /// Ersetzt in der laufenden Quelle nur den Teil nach dem aktuellen Titel.
  Future<void> _replaceSourceTail(
    ConcatenatingAudioSource src,
    int cur,
    List<Song> tail, {
    bool dropBefore = false,
  }) async {
    try {
      if (dropBefore && cur > 0) {
        await src.removeRange(0, cur);
        cur = 0;
      }
      // Erst bauen, dann tauschen: so ist die Lücke minimal.
      final children = await Future.wait(tail.map(_buildAudioSourceForSong));
      if (src.length > cur + 1) {
        await src.removeRange(cur + 1, src.length);
      }
      await src.addAll(children);
    } catch (e) {
      debugPrint('Error reordering queue after shuffle: $e');
    }
  }

  void setRepeatModeIndex(int? idx) {
    if (idx != null && idx >= 0 && idx < RepeatMode.values.length) {
      setRepeatMode(RepeatMode.values[idx]);
    }
  }

  void setRepeatMode(RepeatMode mode) {
    leaveSimpleMode();
    if (mode != RepeatMode.one) {
      _queueRepeat = mode == RepeatMode.all;
      _prefs?.setBool('queueRepeat', _queueRepeat);
    }
    _applyRepeatMode(mode);
  }

  /// Setzt den Wiederholmodus am Player, ohne die Erweitert-Werte
  /// (Warteschlange wiederholen) anzufassen.
  void _applyRepeatMode(RepeatMode mode) {
    _repeatMode = mode;
    switch (_repeatMode) {
      case RepeatMode.off:
        _audioPlayer.setLoopMode(LoopMode.off);
        break;
      case RepeatMode.all:
        _audioPlayer.setLoopMode(LoopMode.all);
        break;
      case RepeatMode.one:
        _audioPlayer.setLoopMode(LoopMode.one);
        break;
    }
    _storageService.saveRepeatMode(_repeatMode.index);

    notifyListeners();
    _updateAllServices();
  }

  void toggleRepeat() {
    final nextMode = switch (_repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };

    setRepeatMode(nextMode);
  }

  void toggleGaplessPlayback() {
    _gaplessEnabled = !_gaplessEnabled;
    _storageService.saveGaplessPlayback(_gaplessEnabled);
    notifyListeners();
  }

  void addToQueue(Song song) {
    _queue.add(song);
    notifyListeners();
  }

  Future<void> addToQueueNext(Song song) async {
    final insertIndex = _currentIndex + 1;
    if (insertIndex < _queue.length) {
      _queue.insert(insertIndex, song);
    } else {
      _queue.add(song);
    }
    if (_concatenatingSource != null) {
      try {
        final audioSource = await _buildAudioSourceForSong(song);
        if (insertIndex < _concatenatingSource!.length) {
          _concatenatingSource!.insert(insertIndex, audioSource);
        } else {
          _concatenatingSource!.add(audioSource);
        }
      } catch (e) {
        debugPrint('Error adding to concatenating source: $e');
      }
    }
    notifyListeners();
  }

  Future<void> addAllToQueue(Iterable<Song> songs) async {
    final newSongs = songs.toList();
    _queue.addAll(newSongs);
    if (_concatenatingSource != null) {
      for (final song in newSongs) {
        try {
          final source = await _buildAudioSourceForSong(song);
          _concatenatingSource!.add(source);
        } catch (e) {
          debugPrint('Error adding to concatenating source: $e');
        }
      }
    }
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (index >= 0 && index < _queue.length) {
      _queue.removeAt(index);
      if (_concatenatingSource != null &&
          index < _concatenatingSource!.length) {
        try {
          _concatenatingSource!.removeAt(index);
        } catch (e) {
          debugPrint('Error removing from concatenating source: $e');
        }
      }
      if (index < _currentIndex) {
        _currentIndex--;
      } else if (index == _currentIndex && _queue.isNotEmpty) {
        if (_currentIndex >= _queue.length) {
          _currentIndex = _queue.length - 1;
        }
        if (_isPlayingRadio) {
          _radioReturnPosition = Duration.zero;
        } else if (_queue.isNotEmpty) {
          playSong(
            _queue[_currentIndex],
            playlist: _queue,
            startIndex: _currentIndex,
            openPlayer: false, // v182
            forceQueue: true,
          );
        }
      }
      _saveQueueState();
      notifyListeners();
    }
  }

  void clearQueue() {
    _queue.clear();
    _currentIndex = -1;
    _currentSong = null;
    _concatenatingSource = null;
    try {
      _discordRpcService.clearPresence();
    } catch (_) {}
    _clearPersistedQueue();
    if (_isPlayingRadio) {
      _radioReturnPosition = Duration.zero;
      notifyListeners();
      return;
    }
    _audioPlayer.stop();
    _isPlaying = false;
    _position = Duration.zero;
    notifyListeners();
    _updateAndroidAuto();
  }

  Future<void> resetForServerSwitch() async {
    _stopFade();
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _jukeboxPollTimer?.cancel();
    _jukeboxPollTimer = null;

    if (_castService.isConnected) {
      try {
        await _castService.stop();
      } catch (_) {}
    }
    if (_upnpService.isConnected) {
      try {
        await _upnpService.stop();
      } catch (_) {}
    }

    try {
      await _audioPlayer.stop();
    } catch (_) {}

    _queue.clear();
    _currentIndex = -1;
    _currentSong = null;
    _concatenatingSource = null;
    _resolvedArtworkUrl = null;
    _currentRadioStation = null;
    _isPlayingRadio = false;
    _isPlaying = false;
    _position = Duration.zero;
    _duration = Duration.zero;

    try {
      _discordRpcService.clearPresence();
    } catch (_) {}

    _clearPersistedQueue();
    _queueMgr.clearAll(); // v182: Warteschlangen gehören zum alten Server
    notifyListeners();
    _updateAndroidAuto();
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }

    final song = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, song);

    if (_concatenatingSource != null) {
      try {
        _concatenatingSource!.move(oldIndex, newIndex);
      } catch (e) {
        debugPrint('Error moving in concatenating source: $e');
      }
    }

    if (oldIndex == _currentIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex -= 1;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex += 1;
    }

    notifyListeners();
    _saveQueueState();
  }

  double get lastNonZeroVolume => _lastNonZeroVolume;

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    if (clamped > 0.0) {
      _lastNonZeroVolume = clamped;
    }
    _volume = clamped;
    await _storageService.saveVolume(_volume);

    if (_castService.isConnected) {
      await _castService.setVolume(_volume);
    } else if (_upnpService.isConnected) {
      await _upnpService.setVolume((_volume * 100).round());
    } else {
      await _applyReplayGain(_currentSong);
    }
    notifyListeners();
  }

  Future<void> toggleMute() async {
    if (_volume > 0.0) {
      _lastNonZeroVolume = _volume;
      await setVolume(0.0);
    } else {
      await setVolume(_lastNonZeroVolume > 0.0 ? _lastNonZeroVolume : 1.0);
    }
  }

  bool _upnpVolumeWriteInProgress = false;

  void _onRemoteVolumeChange(int volume) {
    if (_castService.isConnected) {
      _castService.setVolume(volume / 100.0);
    } else if (_upnpService.isConnected) {
      if (_upnpVolumeWriteInProgress) return;
      _applyUpnpVolume(volume);
    }
  }

  Future<void> _applyUpnpVolume(int volume) async {
    _upnpVolumeWriteInProgress = true;
    _volume = (volume / 100.0).clamp(0.0, 1.0);
    notifyListeners();
    try {
      await _upnpService.setVolume(volume);
      final actual = await _upnpService.getVolume();
      if (actual >= 0) {
        _volume = actual / 100.0;
        _audioHandler.updateRemoteVolume(actual);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('UPnP setVolume error: $e');
    } finally {
      _upnpVolumeWriteInProgress = false;
    }
  }

  bool _previewHold = false;
  StreamSubscription<bool>? _previewHoldSub;

  /// Hält die Hauptwiedergabe an, solange die Song-Vorschau offen ist.
  /// Jeder Versuch, die Hauptwiedergabe in dieser Zeit zu starten (auch
  /// durch Audiofokus-Ereignisse oder Medientasten), wird sofort wieder
  /// pausiert. Gibt zurück, ob gerade etwas gespielt hat - dann sollte die
  /// Wiedergabe mit [endPreviewHold] fortgesetzt werden.
  Future<bool> beginPreviewHold() async {
    final wasPlaying = _isPlaying || _audioPlayer.playing;
    _previewHold = true;
    await _previewHoldSub?.cancel();
    _previewHoldSub = _audioPlayer.playingStream.listen((playing) {
      if (_previewHold && playing) {
        _audioPlayer.pause();
      }
    });
    if (wasPlaying) {
      await _audioPlayer.pause();
    }
    return wasPlaying;
  }

  /// Beendet den Haltemodus; mit [resume] läuft die Hauptwiedergabe weiter.
  Future<void> endPreviewHold({required bool resume}) async {
    _previewHold = false;
    await _previewHoldSub?.cancel();
    _previewHoldSub = null;
    if (resume) {
      unawaited(play());
    }
  }

  /// Öffentlicher Zugriff auf [_buildAudioSourceForSong] für Dinge wie die
  /// Song-Vorschau, die eine eigene, vom Haupt-Player unabhängige
  /// AudioSource brauchen (lokal/offline/Stream/Transcoding-Logik bleibt
  /// identisch zur normalen Wiedergabe).
  Future<AudioSource> buildAudioSourceForSong(Song song) =>
      _buildAudioSourceForSong(song);

  Future<AudioSource> _buildAudioSourceForSong(Song song) async {
    if (song.isLocal == true && song.path != null) {
      return AudioSource.uri(Uri.file(song.path!));
    }
    final offlinePath = _offlineService.getLocalPath(song.id);
    if (offlinePath != null) {
      return AudioSource.uri(Uri.file(offlinePath));
    }
    if (_subsonicService.isYoutube) {
      final ytSource = await _subsonicService.getYoutubeAudioSource(song);
      if (ytSource != null) return ytSource;
    }

    return _streamSource(song);
  }

  /// 1.26.2: Bitrate der Transcoding-Einstellungen; null = Originaldatei.
  /// "Original (No Transcoding)" gilt auch dann, wenn darunter noch ein
  /// Format wie MP3 gewählt ist.
  int? get _streamBitRate {
    if (!_transcodingService.enabled) return null;
    final rate = _transcodingService.currentBitRate;
    return rate == TranscodeBitrate.original ? null : rate;
  }

  String _streamUrl(Song song) {
    final rate = _streamBitRate;
    return _subsonicService.getStreamUrl(song.id,
        maxBitRate: rate,
        format: rate == null ? null : _transcodingService.format);
  }

  /// 1.26.2: Lädt immer über Musly statt über Androids Player. Nur Musly
  /// kennt die eigene Root-CA; der Player bricht bei selbst signierten
  /// Zertifikaten ab.
  Future<Directory>? _streamCacheDir;

  Future<AudioSource> _streamSource(Song song) async {
    // 1.40.2: einmal nachsehen, nicht für jeden Titel der Warteschlange
    final cacheDir = await (_streamCacheDir ??= getTemporaryDirectory());
    _removeOldStreamCache(cacheDir);
    final rate = _streamBitRate;
    // Qualität und Dateigröße gehören zum Namen: Sonst käme ein früher als
    // MP3 geladener oder inzwischen geschnittener Titel weiter von hier.
    final quality =
        rate == null ? 'original' : '${_transcodingService.format}_$rate';
    final cacheFile = File(
      '${cacheDir.path}/musly_stream_${song.id.hashCode}'
      '_${song.size ?? 0}_$quality.tmp',
    );
    return LockCachingAudioSource(
      Uri.parse(_streamUrl(song)),
      cacheFile: cacheFile,
      tag: song.id,
    );
  }

  bool _oldStreamCacheChecked = false;

  /// Zwischengespeicherte Titel aus Versionen vor 1.26.2: Bei ihnen ist
  /// nicht bekannt, in welcher Qualität sie geladen wurden.
  void _removeOldStreamCache(Directory dir) {
    if (_oldStreamCacheChecked) return;
    _oldStreamCacheChecked = true;
    () async {
      final old = RegExp(r'musly_stream_-?\d+\.tmp(\.mime|\.part)?$');
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File && old.hasMatch(entity.path)) {
            await entity.delete();
          }
        }
      } catch (e) {
        debugPrint('[Player] Alter Zwischenspeicher: $e');
      }
    }();
  }

  Future<void> _buildAndSetConcatenatingSource(
      {required int initialIndex, Duration? initialPosition}) async {
    final children = await Future.wait(_queue.map(_buildAudioSourceForSong));
    _concatenatingSource = ConcatenatingAudioSource(children: children);
    await _audioPlayer.setAudioSource(
      _concatenatingSource!,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      preload: true,
    );
  }

  Future<void> _prepareCurrentSong() async {
    if (_currentSong == null) return;

    if (_jukeboxService.enabled) return;
    try {
      if (_subsonicService.isYoutube && _currentSong!.isLocal != true) {
        final ytSource =
            await _subsonicService.getYoutubeAudioSource(_currentSong!);
        if (ytSource != null) {
          await _audioPlayer.setAudioSource(ytSource);
          if (_position.inMilliseconds > 0) {
            await _audioPlayer.seek(_position);
          }
          return;
        }
      }
      if (_gaplessEnabled && _queue.isNotEmpty) {
        await _buildAndSetConcatenatingSource(initialIndex: _currentIndex);
      } else {
        final String playUrl;
        if (_currentSong!.isLocal == true && _currentSong!.path != null) {
          playUrl = Uri.file(_currentSong!.path!).toString();
        } else {
          final offlinePath = _offlineService.getLocalPath(_currentSong!.id);
          if (offlinePath != null) {
            playUrl = 'file://$offlinePath';
          } else {
            playUrl = _streamUrl(_currentSong!);
          }
        }
        if (_currentSong!.isLocal == true ||
            _offlineService.getLocalPath(_currentSong!.id) != null) {
          await _audioPlayer.setUrl(playUrl);
        } else {
          await _audioPlayer
              .setAudioSource(await _streamSource(_currentSong!));
        }
      }

      if (_position.inMilliseconds > 0) {
        await _audioPlayer.seek(_position);
      }
    } catch (e) {
      debugPrint('Error preparing current song after restore: $e');
    }
  }

  Future<void> _onCurrentIndexChanged(int newIndex) async {
    if (newIndex < 0 || newIndex >= _queue.length) return;
    if (newIndex == _currentIndex) return;

    debugPrint(
        '[Player] ⏭ Track changed by index: $newIndex "${_queue[newIndex].title}"');

    if (_sleepTimerEndCurrentSong) {
      _doSleepTimerStop();
      return;
    }

    // v182: "Hören Sie nach diesem Lied auf" – nur wenn der Titel wirklich
    // zu Ende lief (nicht beim manuellen Überspringen).
    if (_stopAfterSongId != null &&
        _stopAfterSongId == _currentSong?.id &&
        DateTime.now().difference(_userSkipAt) >
            const Duration(milliseconds: 1500)) {
      _stopAfterSongId = null;
      pause();
    }

    if (_currentSong != null) {
      if (_currentSong!.isLocal != true) {
        if (_canScrobble(_currentSong!)) {
          _subsonicService
              .scrobble(_currentSong!.id, submission: true)
              .catchError(
            (e) {
              _offlineService.queueScrobble(_currentSong!.id, submission: true);
            },
          );
        } else {
          debugPrint('[Player] Skipped scrobble for "${_currentSong!.title}" '
              '(not played long enough)');
        }
      }
      if (_recommendationService != null) {
        _recommendationService!.trackSongPlay(
          _currentSong!,
          durationPlayed: _duration.inSeconds,
          completed: true,
        );
      }
    }

    if (_autoDjService.shouldAddSongs(newIndex, _queue.length)) {
      await _addAutoDjSongs();
    }

    _currentIndex = newIndex;
    _currentSong = _queue[_currentIndex];
    _lastPreloadedSongId = null;
    _position = Duration.zero;
    _resolvedArtworkUrl = null;

    _resetScrobbleTracking(_currentSong!);
    notifyListeners();
    _saveQueueState();
    final resumeAt = _resumePosition(_currentSong!);
    if (resumeAt != null) unawaited(_audioPlayer.seek(resumeAt));

    if (_currentSong!.isLocal != true) {
      if (_offlineService.isOfflineMode) {
        _offlineService.queueScrobble(_currentSong!.id, submission: false);
      } else {
        _subsonicService
            .scrobble(_currentSong!.id, submission: false)
            .catchError((e) {
          _offlineService.queueScrobble(_currentSong!.id, submission: false);
        });
      }
    }

    await _refreshArtworkUrl();
    if (_currentSong != null) {
      await _applyReplayGain(_currentSong);
    }

    _updateAllServices();
    _updateAndroidAuto();
  }

  /// Lautstärke des Players samt Angleichung (ReplayGain).
  double _targetVolume(Song? song) {
    final gain = _replayGainService.calculateVolumeMultiplier(
      trackGain: song?.replayGainTrackGain,
      albumGain: song?.replayGainAlbumGain,
      trackPeak: song?.replayGainTrackPeak,
      albumPeak: song?.replayGainAlbumPeak,
    );
    return _volume * gain * (_ducked ? 0.3 : 1.0);
  }

  Future<void> _applyReplayGain(Song? song) async {
    await _replayGainService.initialize();
    await _audioPlayer.setVolume(_targetVolume(song));
  }

  Future<void> refreshReplayGain() async {
    await _applyReplayGain(_currentSong);
    notifyListeners();
  }

  ReplayGainService get replayGainService => _replayGainService;
  CrossfadeService get crossfadeService => _crossfadeService;

  bool _isCrossfadingOut = false;

  void _checkCrossfade(Duration position) {
    if (!_crossfadeService.isEnabled ||
        UsbDacService.instance.direct ||
        _duration == Duration.zero ||
        _isRenderingRemotely) {
      return;
    }
    final crossfadeSec = _crossfadeService.getCrossfadeSeconds();
    if (crossfadeSec <= 0) {
      return;
    }
    final threshold = _duration - Duration(seconds: crossfadeSec);
    if (position >= threshold && !_isCrossfadingOut && _isPlaying && hasNext) {
      _startCrossfadeAttenuation(crossfadeSec);
    }
  }

  void _startCrossfadeAttenuation(int crossfadeSec) {
    _isCrossfadingOut = true;
    final steps = (crossfadeSec * 4).clamp(4, 40);
    final stepDurationMs = (crossfadeSec * 1000) ~/ steps;
    final currentVol = _audioPlayer.volume;
    final volStep = currentVol / steps;
    var step = 0;

    Timer.periodic(Duration(milliseconds: stepDurationMs), (timer) {
      if (!_isCrossfadingOut || !_isPlaying || step >= steps) {
        timer.cancel();
        return;
      }
      step++;
      final newVol = (currentVol - (volStep * step)).clamp(0.0, 1.0);
      _audioPlayer.setVolume(newVol).catchError((_) {});
    });
  }

  Future<void> toggleFavorite() async {
    if (_currentSong == null) return;

    final isStarred = _currentSong!.starred == true;

    final newSong = _currentSong!.copyWith(starred: !isStarred);
    _currentSong = newSong;
    notifyListeners();

    try {
      if (isStarred) {
        await _subsonicService.unstar(id: newSong.id);
      } else {
        await _subsonicService.star(id: newSong.id);
      }
      _libraryProvider?.loadStarred();
    } catch (e) {
      debugPrint('Error toggling favorite: $e');
      _currentSong = _currentSong!.copyWith(starred: isStarred);
      notifyListeners();
    }
  }

  Future<void> toggleFavoriteForSong(Song song) async {
    final isStarred = song.starred == true;
    try {
      if (isStarred) {
        await _subsonicService.unstar(id: song.id);
      } else {
        await _subsonicService.star(id: song.id);
      }
      _libraryProvider?.loadStarred();

      if (_currentSong?.id == song.id) {
        _currentSong = _currentSong!.copyWith(starred: !isStarred);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Error toggling favorite for song: $e');
    }
  }

  Future<void> setRating(String songId, int rating) async {
    if (_currentSong?.id != songId) return;

    final previousRating = _currentSong?.userRating;
    _currentSong = _currentSong?.copyWith(userRating: rating);
    notifyListeners();

    try {
      await _subsonicService.setRating(songId, rating);
    } catch (e) {
      _currentSong = _currentSong?.copyWith(userRating: previousRating);
      notifyListeners();
      rethrow;
    }
  }

  Future<void> reactivateAudioSession() async {
    if (_currentSong != null) {
      _updateAllServices();
    }

    if (Platform.isIOS) {
      try {
        final session = await AudioSession.instance;
        await session.setActive(true);

        await Future.delayed(const Duration(milliseconds: 100));

        if (_currentSong != null && !_audioPlayer.playing) {
          debugPrint(
              '[Player] iOS: Resuming playback after audio session reactivation (song: ${_currentSong!.title})');
          await _audioPlayer.play();
          _isPlaying = true;
          notifyListeners();
          _updateAllServices();
        }
      } catch (e) {
        debugPrint('[Player] iOS: Error reactivating audio session: $e');
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sleepTimer?.cancel();
    _sleepTimerFadeTimer?.cancel();
    _sleepTimerFadePeriodicTimer?.cancel();

    _saveQueueStateImmediate();
    _persistDebounceTimer?.cancel();
    _jukeboxPollTimer?.cancel();
    _connectTimer?.cancel();
    _callTimer?.cancel();
    _muteTimer?.cancel();
    _autoCloseTimer?.cancel();
    _volumeSub?.cancel();
    AudioFocusSettings.instance.removeListener(_onFocusSettingsChanged);
    _jukeboxService.removeListener(_onJukeboxEnabledChanged);

    _windowsPositionTimer?.cancel();
    _castService.removeListener(_onCastStateChanged);
    _upnpService.removeListener(_onUpnpStateChanged);
    if (_upnpService.onRendererLost == _onUpnpRendererLost) {
      _upnpService.onRendererLost = null;
    }

    _audioPlayer.stop().catchError((_) {});

    _audioHandler.customAction('dispose').catchError((e) {
      debugPrint('Error disposing audio handler: $e');
    });

    try {
      _windowsService.dispose();
    } catch (_) {}
    _disposed = true;
    _linuxMedia?.dispose().catchError((_) {});

    try {
      _discordRpcService.shutdown();
    } catch (_) {}
    _playerStateSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _currentIndexSub?.cancel();
    _positionController.close();

    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String _discordStateText() {
    switch (_discordRpcStateStyle) {
      case 'song_title':
        return _currentSong?.title ?? 'Unknown Song';
      case 'app_name':
        return 'Musly';
      case 'artist':
      default:
        return _currentSong?.artist ?? 'Unknown Artist';
    }
  }

  String? _lastDiscordSongId;
  bool? _lastDiscordIsPlaying;
  String? _lastDiscordStateText;
  int _lastDiscordSeekPosMs = -1;

  void _updateDiscordRpc({bool force = false}) {
    try {
      if (_currentSong == null) {
        if (_lastDiscordSongId != null) {
          _discordRpcService.clearPresence();
          _lastDiscordSongId = null;
          _lastDiscordIsPlaying = null;
          _lastDiscordStateText = null;
          _lastDiscordSeekPosMs = -1;
        }
        return;
      }

      final stateText = _discordStateText();
      final posMs = _position.inMilliseconds;
      final bool seekJumped = (_lastDiscordSeekPosMs - posMs).abs() > 3000;

      if (!force &&
          _lastDiscordSongId == _currentSong!.id &&
          _lastDiscordIsPlaying == _isPlaying &&
          _lastDiscordStateText == stateText &&
          !seekJumped) {
        return;
      }

      _lastDiscordSongId = _currentSong!.id;
      _lastDiscordIsPlaying = _isPlaying;
      _lastDiscordStateText = stateText;
      _lastDiscordSeekPosMs = posMs;

      if (!_isPlaying) {
        _discordRpcService.updatePresence(
          state: stateText,
          details: _currentSong!.title,
          largeImageKey: 'musly_logo',
          largeImageText: _currentSong!.album ?? 'Musly',
          smallImageKey: 'musly_logo',
          smallImageText: 'Paused',
          startTime: null,
          endTime: null,
        );
      } else {
        final int now = DateTime.now().millisecondsSinceEpoch;
        final int startTimestamp = now - posMs;
        final int? endTimestamp = _duration.inMilliseconds > 0
            ? startTimestamp + _duration.inMilliseconds
            : null;

        _discordRpcService.updatePresence(
          state: stateText,
          details: _currentSong!.title,
          largeImageKey: 'musly_logo',
          largeImageText: _currentSong!.album ?? 'Musly',
          smallImageKey: 'musly_logo',
          smallImageText: 'Playing',
          startTime: startTimestamp,
          endTime: endTimestamp,
        );
      }
    } catch (_) {}
  }

  Future<void> setDiscordRpcEnabled(bool enabled) async {
    try {
      await _discordRpcService.setEnabled(enabled);
      if (enabled) {
        _updateDiscordRpc();
      }
    } catch (_) {}
  }

  bool get discordRpcEnabled => _discordRpcService.enabled;

  String _discordRpcStateStyle = 'artist';

  Future<void> loadDiscordRpcStateStyle() async {
    _discordRpcStateStyle = await _storageService.getDiscordRpcStateStyle();
  }

  Future<void> setDiscordRpcStateStyle(String style) async {
    _discordRpcStateStyle = style;
    await _storageService.saveDiscordRpcStateStyle(style);
    _updateDiscordRpc();
    notifyListeners();
  }

  String get discordRpcStateStyle => _discordRpcStateStyle;

  bool _castWasConnected = false;
  bool _castWasPlaying = false;

  void _onCastStateChanged() {
    final connected = _castService.isConnected;

    if (connected && !_castWasConnected) {
      _castWasConnected = true;
      _castWasPlaying = false;
      if (_audioPlayer.playing) _audioPlayer.pause();
      final vol = _castService.mediaState.volume;
      if (vol >= 0) {
        _volume = vol.clamp(0.0, 1.0);
      }
      _audioHandler.setRemotePlayback(
        isRemote: true,
        volume: (_volume * 100).round().clamp(0, 100),
      );
      if (_currentSong != null) {
        final song = _currentSong!;
        final currentPos = _position;
        _currentSong = null;
        playSong(song, initialPosition: currentPos);
      }
      return;
    }

    if (!connected && _castWasConnected) {
      _castWasConnected = false;
      _castWasPlaying = false;
      _isPlaying = false;
      _audioHandler.setRemotePlayback(isRemote: false);
      notifyListeners();
      _updateAndroidAuto();
      return;
    }

    if (!connected) return;

    final pos = _castService.mediaState.position;
    final dur = _castService.mediaState.duration;
    final playing = _castService.mediaState.isPlaying;
    final isIdleFinished =
        _castService.mediaState.playerState == CastMediaPlayerState.idle &&
            _castService.mediaState.idleReason ==
                GoogleCastMediaIdleReason.finished;

    if (_castWasPlaying && isIdleFinished) {
      debugPrint(
        'Cast: Track ended naturally (pos=${pos.inSeconds}s, dur=${dur.inSeconds}s) — advancing',
      );
      _castWasPlaying = false;
      _onSongComplete()
          .catchError((e) => debugPrint('[Player] _onSongComplete error: $e'));
      return;
    }

    _castWasPlaying = playing;

    bool changed = false;

    if ((_position - pos).abs() > const Duration(milliseconds: 500)) {
      _position = pos;
      changed = true;
    }
    if (dur != Duration.zero && dur != _duration) {
      _duration = dur;
      changed = true;
    }
    if (playing != _isPlaying) {
      _isPlaying = playing;
      changed = true;
    }

    final vol = _castService.mediaState.volume;
    if ((_volume - vol).abs() > 0.005) {
      _volume = vol.clamp(0.0, 1.0);
      changed = true;
      _audioHandler.updateRemoteVolume((_volume * 100).round().clamp(0, 100));
    }

    if (changed) {
      _positionController.add(_position);
      notifyListeners();
      _updateAndroidAuto();
    }
  }

  bool _upnpWasConnected = false;
  bool _upnpWasPlaying = false;
  /// Canonical URIs of the track the renderer is playing and the one pre-queued
  /// via SetNextAVTransportURI. Canonical because renderers echo URIs back with
  /// different escaping than we sent — see [UpnpService.canonicalUri].
  /// Identifies the most recent remote switch so slower in-flight ones can
  /// detect they were overtaken.
  int _remoteSwitchGeneration = 0;

  String? _currentUpnpTrackUrl;
  String? _nextUpnpTrackUrl;

  final bool _isA2dpAudioActive = false;

  Future<void> _queueNextSongForUpnp(Song nextSong) async {
    if (!_upnpService.isConnected) return;
    try {
      final nextUrl = nextSong.isLocal == true && nextSong.path != null
          ? Uri.file(nextSong.path!).toString()
          : SubsonicAuth.forExternalDevice(
              await _subsonicService.resolveStreamUrlAsync(nextSong));
      final mimeType = nextSong.contentType ??
          UpnpService.mimeTypeFromSuffix(nextSong.suffix);
      await _upnpService.setNextUri(
        url: nextUrl,
        title: nextSong.title,
        artist: nextSong.artist ?? 'Unknown Artist',
        album: nextSong.album,
        albumArtUrl: nextSong.coverArt != null
            ? SubsonicAuth.forExternalDevice(_subsonicService
                .getCoverArtUrl(nextSong.coverArt, size: 800))
            : null,
        durationSecs: nextSong.duration,
        contentType: mimeType,
      );
      // Lets the poll recognise a genuine gapless auto-advance.
      _nextUpnpTrackUrl = UpnpService.canonicalUri(nextUrl);
    } catch (e) {
      debugPrint('UPnP: Failed to set next URI: $e');
    }
  }

  void _onUpnpStateChanged() {
    final connected = _upnpService.isConnected;

    if (connected && !_upnpWasConnected) {
      _upnpWasConnected = true;
      _upnpWasPlaying = false;
      if (_audioPlayer.playing) _audioPlayer.pause();
      final vol = _upnpService.volume;

      if (vol >= 0) _volume = vol / 100.0;
      _audioHandler.setRemotePlayback(
        isRemote: true,
        volume: vol >= 0 ? vol : 50,
      );
      if (_currentSong != null) {
        final song = _currentSong!;
        _currentSong = null;
        playSong(song);
      }
      return;
    }

    if (!connected && _upnpWasConnected) {
      _upnpWasConnected = false;
      _upnpWasPlaying = false;
      _currentUpnpTrackUrl = null;
      _nextUpnpTrackUrl = null;
      _isPlaying = false;

      _audioHandler.setRemotePlayback(isRemote: false);
      notifyListeners();
      _updateAndroidAuto();
      return;
    }

    if (!connected) return;

    final pos = _upnpService.rendererPosition;
    final dur = _upnpService.rendererDuration;
    final playing = _upnpService.isRendererPlaying;
    final rendererState = _upnpService.rendererState;

    final isStoppedOrNoMedia =
        rendererState == 'STOPPED' || rendererState == 'NO_MEDIA_PRESENT';
    if (_upnpWasPlaying && isStoppedOrNoMedia) {
      debugPrint(
          'UPnP: Track ended/stopped on renderer (pos=${pos.inSeconds}s, dur=${dur.inSeconds}s, state=$rendererState) — advancing');
      _upnpWasPlaying = false;
      _onSongComplete()
          .catchError((e) => debugPrint('[Player] _onSongComplete error: $e'));
      return;
    }

    // Follow a gapless auto-advance on the renderer.
    //
    // This used to compare a decoded URI against an undecoded one — never equal
    // — and respond to any difference with a blind `_currentIndex++`, which
    // walked the UI up the queue a track per second while the speaker stayed
    // put. Now only the transition we actually queued via
    // SetNextAVTransportURI is accepted; anything else is left alone.
    final rendererUri = _upnpService.currentTrackUri;
    if (rendererUri != null && rendererUri.isNotEmpty) {
      final canonical = UpnpService.canonicalUri(rendererUri);
      final isNext = _nextUpnpTrackUrl != null &&
          canonical == _nextUpnpTrackUrl &&
          _currentIndex + 1 < _queue.length;

      if (isNext) {
        debugPrint('UPnP: renderer auto-advanced to queued next track '
            '— following to index ${_currentIndex + 1}');
        _upnpWasPlaying = playing;
        _currentIndex++;
        _currentSong = _queue[_currentIndex];
        _currentUpnpTrackUrl = canonical;
        _nextUpnpTrackUrl = null;
        _position = Duration.zero;
        notifyListeners();
        _updateAndroidAuto();
        _saveQueueState();
        if (_currentIndex + 1 < _queue.length) {
          _queueNextSongForUpnp(_queue[_currentIndex + 1]).catchError((_) {});
        }
        _checkAndRefillAutoQueue().catchError((_) {});
        return;
      }

      if (_currentUpnpTrackUrl != null && canonical != _currentUpnpTrackUrl) {
        // Another controller, or a switch of ours still in flight. Never guess.
        debugPrint('UPnP: renderer on an unrecognised track — leaving queue '
            'position alone (was index $_currentIndex)');
      }
    }

    _upnpWasPlaying = playing;

    bool changed = false;

    if ((_position - pos).abs() > const Duration(milliseconds: 500)) {
      _position = pos;
      changed = true;
    }
    if (dur != Duration.zero && dur != _duration) {
      _duration = dur;
      changed = true;
    }
    if (playing != _isPlaying) {
      _isPlaying = playing;
      changed = true;
    }

    final vol = _upnpService.volume;
    if (vol >= 0 && !_upnpVolumeWriteInProgress) {
      final normalized = vol / 100.0;
      if ((_volume - normalized).abs() > 0.005) {
        _volume = normalized;
        changed = true;
        _audioHandler.updateRemoteVolume(vol);
      }
    }

    if (changed) {
      _positionController.add(_position);
      notifyListeners();
      _updateAndroidAuto();
    }
  }

  Future<void> _onUpnpRendererLost() async {
    final lastPosition = _position;
    final lastSong = _currentSong;

    debugPrint(
      'UPnP: renderer lost — A2DP audio active: $_isA2dpAudioActive, '
      'last position: ${lastPosition.inSeconds}s, song: "${lastSong?.title}"',
    );

    if (lastSong == null) return;

    _isLoading = true;
    notifyListeners();

    try {
      // 1.39.0: Androids Player kennt weder die Root-CA noch die Anmeldung.
      final offlinePath = _offlineService.getLocalPath(lastSong.id);
      if (lastSong.isLocal == true && lastSong.path != null) {
        await _audioPlayer.setUrl(Uri.file(lastSong.path!).toString());
      } else if (offlinePath != null) {
        await _audioPlayer.setUrl('file://$offlinePath');
      } else {
        await _audioPlayer.setAudioSource(await _streamSource(lastSong));
      }
      _position = lastPosition;
      await _audioPlayer.seek(lastPosition);
    } catch (e) {
      debugPrint('UPnP fallback: failed to reload local player: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
      _updateAndroidAuto();
    }
  }
}
