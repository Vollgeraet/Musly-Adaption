import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';

import 'headset_button.dart';
import 'headset_settings.dart';
import 'advanced_settings.dart';

class MuslyAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer(
    handleAudioSessionActivation: false,
    handleInterruptions: false,
  );
  static const _pitchChannel = MethodChannel('com.devid.musly/pitch');

  static const mediaIdRecent = 'RECENT';
  static const mediaIdAlbums = 'ALBUMS';
  static const mediaIdArtists = 'ARTISTS';
  static const mediaIdPlaylists = 'PLAYLISTS';
  static const _albumPrefix = 'album_';
  static const _artistPrefix = 'artist_';
  static const _playlistPrefix = 'playlist_';

  AudioPlayer get player => _player;

  Future<void> Function()? onPlay;
  Future<void> Function()? onPause;
  Future<void> Function()? onStop;
  Future<void> Function()? onSkipNext;
  Future<void> Function()? onSkipPrevious;
  Future<void> Function(Duration)? onSeekTo;
  Future<void> Function(Duration)? onSeekBy;
  Future<void> Function()? onTogglePlayPause;

  Future<List<Map<String, dynamic>>> Function()? onGetRecentSongs;
  Future<List<Map<String, dynamic>>> Function()? onGetLibraryAlbums;
  Future<List<Map<String, dynamic>>> Function()? onGetLibraryArtists;
  Future<List<Map<String, dynamic>>> Function()? onGetLibraryPlaylists;
  Future<List<Map<String, String>>> Function(String albumId)? onGetAlbumSongs;
  Future<List<Map<String, String>>> Function(String artistId)?
      onGetArtistAlbums;
  Future<List<Map<String, String>>> Function(String playlistId)?
      onGetPlaylistSongs;
  Future<List<Map<String, String>>> Function(String query)? onSearch;
  Future<void> Function(String mediaId)? onPlayFromMediaId;
  Future<void> Function(String query)? onPlayFromSearch;

  void Function(int volumePercent)? onSetRemoteVolume;

  bool Function()? onIsYoutubeMode;

  final Map<String, BehaviorSubject<Map<String, dynamic>>> _childrenSubjects =
      {};

  bool _remotePlayback = false;
  int _remoteVolume = 50;
  static const _remoteMaxVolume = 100;
  static const _remoteVolumeStep = 5;

  StreamSubscription<PlaybackEvent>? _localStateSub;

  /// v178: Benachrichtigung wurde weggewischt. Bis zur nächsten Wiedergabe
  /// werden keine Status-/Titel-Updates mehr gesendet, sonst postet
  /// audio_service die Benachrichtigung sofort wieder.
  bool _notificationDismissed = false;
  MediaItem? _pendingMediaItem;
  StreamSubscription<bool>? _playingSub;

  MuslyAudioHandler() {
    // listen()+add() rather than pipe(): pipe() is addStream() on the rxdart
    // Subject, which makes every other playbackState.add() in this class throw
    // "You cannot add items while items are being added from addStream". That
    // silently broke updateRemotePlaybackState(), so the media session could
    // never follow Cast/DLNA — notification, lock screen and head-unit controls
    // stayed pinned to the idle local player and pause did nothing. The gate
    // stops that idle player from overwriting remote state.
    _localStateSub = _player.playbackEventStream.listen((event) {
      if (_remotePlayback || _notificationDismissed) return;
      playbackState.add(_buildPlaybackState(event));
    });

    // v178: Sobald wieder abgespielt wird (egal von wo aus), kommt die
    // Benachrichtigung zurück.
    _playingSub = _player.playingStream.listen((playing) {
      if (playing && _notificationDismissed) _restoreAfterDismiss();
    });

    if (!kIsWeb && Platform.isAndroid) {
      androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
    }
  }

  /// True while local player events are still being mirrored into the session.
  bool get isMirroringLocalState => _localStateSub != null;

  /// Stop mirroring the local player into the media session.
  Future<void> cancelLocalStateMirror() async {
    await _localStateSub?.cancel();
    _localStateSub = null;
  }

  /// v178: Weggewischte Benachrichtigung – pausieren, Sitzung auf "idle"
  /// setzen (audio_service entfernt dann Benachrichtigung und Dienst) und
  /// bis zur nächsten Wiedergabe nichts mehr senden. Die Warteschlange und
  /// die Position bleiben erhalten.
  @override
  Future<void> onNotificationDeleted() async {
    if (_remotePlayback) return;
    _notificationDismissed = true;
    HeadsetSettings.instance.markAppClosed();
    if (_player.playing) {
      await (onPause?.call() ?? _player.pause());
    }
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
  }

  void _restoreAfterDismiss() {
    _notificationDismissed = false;
    final item = _pendingMediaItem;
    _pendingMediaItem = null;
    if (item != null) mediaItem.add(item);
    if (!_remotePlayback) {
      playbackState.add(_buildPlaybackState(_player.playbackEvent));
    }
  }

  // ── Kopfhörertaste ─────────────────────────────────────────────────────
  // Zählung und Zeiten stehen seit 1.30.0 in HeadsetButton.
  late final HeadsetButton _button = HeadsetButton(
    isPlaying: () => _player.playing,
    play: _doPlay,
    pause: _doPause,
    perform: (action) =>
        action == HeadsetAction.next ? _doSkipNext() : _doSkipPrevious(),
    seekForward: (step) => onSeekBy?.call(step) ?? Future.value(),
    actionFor: (clicks) => clicks == 2
        ? HeadsetSettings.instance.doublePress
        : HeadsetSettings.instance.triplePress,
  );

  static const Duration _sameEventGap = HeadsetButton.sameEvent;

  Future<void> _doPlay() {
    if (_notificationDismissed) _restoreAfterDismiss();
    return onPlay?.call() ?? _player.play();
  }

  Future<void> _doPause() => onPause?.call() ?? _player.pause();

  Future<void> _doToggle() =>
      onTogglePlayPause?.call() ??
      (_player.playing ? _player.pause() : _player.play());

  Future<void> _onMediaPress(Future<void> Function() firstAction) =>
      _button.press(firstAction);

  @override
  Future<void> play() async {
    if (HeadsetSettings.instance.blocksPlay) return;
    await _onMediaPress(_doPlay);
  }

  @override
  Future<void> pause() => _onMediaPress(_doPause);

  @override
  Future<void> stop() async {
    await (onStop?.call() ?? _player.stop());
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    if (AdvancedSettings.instance.stopOnSwipe) {
      HeadsetSettings.instance.markAppClosed();
      await stop();
    } else if (!playbackState.value.playing) {
      HeadsetSettings.instance.markAppClosed();
    }
    await super.onTaskRemoved();
  }

  // v183: Manche Kopfhörer schicken bei 2×/3× Drücken die Play/Pause-
  // Befehle UND danach selbst noch "Weiter"/"Zurück". Dann wurde doppelt
  // gesprungen (ein Titel übersprungen). Kommt ein Weiter/Zurück während
  // der Zählung, gilt nur dieser Befehl; kommt er kurz nachdem die Zählung
  // schon gesprungen ist, wird er ignoriert.
  static const Duration _echoWindow = Duration(milliseconds: 1500);

  Future<void> _doSkipNext() => onSkipNext?.call() ?? Future.value();
  Future<void> _doSkipPrevious() => onSkipPrevious?.call() ?? Future.value();

  // v185: Auch "Weiter"/"Zurück" kommen doppelt an (Medientaste UND
  // Befehl der Mediensitzung, wenige ms auseinander) – das gab die zwei
  // Sprünge. Gleiche Richtung kurz hintereinander = derselbe Befehl.
  DateTime _lastExtSkipAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _lastExtSkipNext = true;

  Future<void> _externalSkip(bool next) async {
    final now = DateTime.now();
    if (_lastExtSkipNext == next &&
        now.difference(_lastExtSkipAt) < _sameEventGap) {
      return;
    }
    _lastExtSkipAt = now;
    _lastExtSkipNext = next;
    if (_button.isCounting) {
      // Zählung läuft noch: abbrechen, nur diesen Befehl ausführen.
      await _button.replaceWith(next ? _doSkipNext : _doSkipPrevious);
      return;
    }
    if (_button.sinceFinished.isRunning &&
        _button.sinceFinished.elapsed < _echoWindow &&
        (_button.lastClicks == 2) == next) {
      return; // Echo des schon ausgewerteten Mehrfachklicks
    }
    await _skipOrSeek(next);
  }

  // ── Weiter/Zurück als Spulen (1.35.0) ──────────────────────────────────
  static const _twiceWindow = Duration(seconds: 2);
  Timer? _delayedSkip;
  bool _delayedNext = true;
  final Stopwatch _sinceSeek = Stopwatch();

  Future<void> _skipOrSeek(bool next) async {
    final waiting = _delayedSkip?.isActive ?? false;
    _delayedSkip?.cancel();
    final settings = AdvancedSettings.instance;
    Future<void> skip() => next ? _doSkipNext() : _doSkipPrevious();
    Future<void> seek() async => onSeekBy
        ?.call(next ? settings.forwardStep : -settings.rewindStep);

    switch (settings.outsideSkip) {
      case OutsideSkip.skip:
        await skip();
      case OutsideSkip.seek:
        await seek();
      case OutsideSkip.seekWhenTwice:
        // Nach dem zweiten Druck spult jeder weitere sofort.
        final seeking =
            _sinceSeek.isRunning && _sinceSeek.elapsed < _twiceWindow;
        if (seeking || (waiting && _delayedNext == next)) {
          _sinceSeek
            ..reset()
            ..start();
          await seek();
        } else {
          _delayedNext = next;
          _delayedSkip = Timer(_twiceWindow, skip);
        }
    }
  }

  @override
  Future<void> skipToNext() => _externalSkip(true);

  @override
  Future<void> skipToPrevious() => _externalSkip(false);

  @override
  Future<void> seek(Duration position) =>
      onSeekTo?.call(position) ?? _player.seek(position);

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.next:
        await skipToNext();
      case MediaButton.previous:
        await skipToPrevious();
      case MediaButton.media:
        if (HeadsetSettings.instance.blocksPlay) return; // 1.30.0
        await _onMediaPress(_doToggle); // v181
    }
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    try {
      switch (parentMediaId) {
        case AudioService.browsableRootId:
          return _rootItems();
        case AudioService.recentRootId:
        case mediaIdRecent:
          return _songItems(await onGetRecentSongs?.call() ?? const []);
        case mediaIdAlbums:
          return _albumItems(await onGetLibraryAlbums?.call() ?? const []);
        case mediaIdArtists:
          return _artistItems(await onGetLibraryArtists?.call() ?? const []);
        case mediaIdPlaylists:
          return _playlistItems(
            await onGetLibraryPlaylists?.call() ?? const [],
          );
      }
      if (parentMediaId.startsWith(_albumPrefix)) {
        final albumId = parentMediaId.substring(_albumPrefix.length);
        return _songItems(await onGetAlbumSongs?.call(albumId) ?? const []);
      }
      if (parentMediaId.startsWith(_artistPrefix)) {
        final artistId = parentMediaId.substring(_artistPrefix.length);
        return _albumItems(
          await onGetArtistAlbums?.call(artistId) ?? const [],
        );
      }
      if (parentMediaId.startsWith(_playlistPrefix)) {
        final playlistId = parentMediaId.substring(_playlistPrefix.length);
        return _songItems(
          await onGetPlaylistSongs?.call(playlistId) ?? const [],
        );
      }
    } catch (e, st) {
      debugPrint('AudioHandler: getChildren($parentMediaId) failed: $e\n$st');
    }
    return const [];
  }

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    return _childrenSubjects.putIfAbsent(
      parentMediaId,
      () => BehaviorSubject.seeded(<String, dynamic>{}),
    );
  }

  void notifyAutoChildrenChanged([List<String>? parents]) {
    final targets = parents ??
        const [mediaIdRecent, mediaIdAlbums, mediaIdArtists, mediaIdPlaylists];
    for (final parent in targets) {
      _childrenSubjects[parent]?.add(<String, dynamic>{});
    }
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    try {
      final results = await onSearch?.call(query) ?? const [];
      return _songItems(results);
    } catch (e, st) {
      debugPrint('AudioHandler: search("$query") failed: $e\n$st');
      return const [];
    }
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    _pushLoadingState();
    try {
      await onPlayFromMediaId?.call(mediaId);
    } catch (e, st) {
      debugPrint('AudioHandler: playFromMediaId($mediaId) failed: $e\n$st');

      _pushIdleState();
    }
  }

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    _pushLoadingState();
    try {
      await onPlayFromSearch?.call(query.trim());
    } catch (e, st) {
      debugPrint('AudioHandler: playFromSearch("$query") failed: $e\n$st');
      _pushIdleState();
    }
  }

  void _pushLoadingState() {
    if (_notificationDismissed) _restoreAfterDismiss();
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.loading,
        playing: false,
        controls: const [
          MediaControl.skipToPrevious,
          MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.playFromMediaId,
          MediaAction.playFromSearch,
        },
        androidCompactActionIndices: const [0, 1, 2],
      ),
    );
  }

  void _pushIdleState() {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
  }

  List<MediaItem> _rootItems() {
    final isYoutube = onIsYoutubeMode?.call() ?? false;

    if (isYoutube) {
      return const [
        MediaItem(
          id: mediaIdRecent,
          title: 'Recent',
          playable: false,
        ),
        MediaItem(
          id: mediaIdPlaylists,
          title: 'Playlists',
          playable: false,
        ),
      ];
    }
    return const [
      MediaItem(
        id: mediaIdRecent,
        title: 'Recent',
        playable: false,
      ),
      MediaItem(
        id: mediaIdAlbums,
        title: 'Albums',
        playable: false,
      ),
      MediaItem(
        id: mediaIdArtists,
        title: 'Artists',
        playable: false,
      ),
      MediaItem(
        id: mediaIdPlaylists,
        title: 'Playlists',
        playable: false,
      ),
    ];
  }

  List<MediaItem> _songItems(List<Map<String, dynamic>> songs) {
    return songs
        .map(
          (song) => MediaItem(
            id: (song['id'] as String?) ?? '',
            title: (song['title'] as String?) ?? '',
            artist: song['artist'] as String?,
            album: song['album'] as String?,
            artUri: _tryParseUri(song['artworkUrl'] as String?),
            duration: _parseDurationSeconds(song['duration']),
          ),
        )
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  List<MediaItem> _albumItems(List<Map<String, dynamic>> albums) {
    return albums
        .map(
          (album) => MediaItem(
            id: '$_albumPrefix${album['id']}',
            title: (album['name'] as String?) ?? '',
            artist: album['artist'] as String?,
            artUri: _tryParseUri(album['artworkUrl'] as String?),
            playable: false,
          ),
        )
        .toList();
  }

  List<MediaItem> _artistItems(List<Map<String, dynamic>> artists) {
    return artists
        .map(
          (artist) => MediaItem(
            id: '$_artistPrefix${artist['id']}',
            title: (artist['name'] as String?) ?? '',
            displaySubtitle: '${artist['albumCount'] ?? 0} albums',
            playable: false,
          ),
        )
        .toList();
  }

  List<MediaItem> _playlistItems(List<Map<String, dynamic>> playlists) {
    return playlists
        .map(
          (playlist) => MediaItem(
            id: '$_playlistPrefix${playlist['id']}',
            title: (playlist['name'] as String?) ?? '',
            displaySubtitle: '${playlist['songCount'] ?? 0} songs',
            artUri: _tryParseUri(playlist['artworkUrl'] as String?),
            playable: false,
          ),
        )
        .toList();
  }

  static Uri? _tryParseUri(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('file://')) return Uri.parse(url);
    if (url.startsWith('/') || (url.length > 2 && url[1] == ':')) {
      return Uri.file(url);
    }
    return Uri.tryParse(url);
  }

  static Duration? _parseDurationSeconds(dynamic value) {
    final seconds = switch (value) {
      int v => v,
      String v => int.tryParse(v),
      _ => null,
    };
    if (seconds == null || seconds <= 0) return null;
    return Duration(seconds: seconds);
  }

  void setRemotePlayback({required bool isRemote, int volume = 50}) {
    if (kIsWeb || !Platform.isAndroid) return;
    _remotePlayback = isRemote;
    if (isRemote) {
      _remoteVolume = volume.clamp(0, _remoteMaxVolume);
      androidPlaybackInfo.add(
        RemoteAndroidPlaybackInfo(
          volumeControlType: AndroidVolumeControlType.absolute,
          maxVolume: _remoteMaxVolume,
          volume: _remoteVolume,
        ),
      );
    } else {
      androidPlaybackInfo.add(LocalAndroidPlaybackInfo());

      playbackState.add(_buildPlaybackState(_player.playbackEvent));
    }
  }

  void updateRemoteVolume(int volume) {
    if (kIsWeb || !Platform.isAndroid || !_remotePlayback) return;
    _remoteVolume = volume.clamp(0, _remoteMaxVolume);
    androidPlaybackInfo.add(
      RemoteAndroidPlaybackInfo(
        volumeControlType: AndroidVolumeControlType.absolute,
        maxVolume: _remoteMaxVolume,
        volume: _remoteVolume,
      ),
    );
  }

  @override
  Future<void> androidSetRemoteVolume(int volumeIndex) async {
    if (!_remotePlayback) return;
    _remoteVolume = volumeIndex.clamp(0, _remoteMaxVolume);
    onSetRemoteVolume?.call(_remoteVolume);
  }

  @override
  Future<void> androidAdjustRemoteVolume(
    AndroidVolumeDirection direction,
  ) async {
    if (!_remotePlayback || direction.index == 0) return;
    _remoteVolume = (_remoteVolume + direction.index * _remoteVolumeStep)
        .clamp(0, _remoteMaxVolume);
    updateRemoteVolume(_remoteVolume);
    onSetRemoteVolume?.call(_remoteVolume);
  }

  void updateNowPlaying({
    required String id,
    required String title,
    String? artist,
    String? album,
    String? artworkUrl,
    Duration? duration,
  }) {
    final artUri = _tryParseUri(artworkUrl);
    final item = MediaItem(
      id: id,
      title: title,
      artist: artist,
      album: album,
      artUri: artUri,
      duration: duration,
    );
    // v178: Nach dem Wegwischen erst bei der nächsten Wiedergabe senden.
    if (_notificationDismissed) {
      _pendingMediaItem = item;
      return;
    }
    mediaItem.add(item);
  }

  void clearNowPlaying() {
    _pendingMediaItem = null;
    if (_notificationDismissed) return; // v178
    mediaItem.add(const MediaItem(id: '', title: ''));
  }

  void updateRemotePlaybackState({
    required bool playing,
    required Duration position,
  }) {
    if (_notificationDismissed && !playing) return; // v178
    if (_notificationDismissed) _restoreAfterDismiss();
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.playFromMediaId,
          MediaAction.playFromSearch,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
      ),
    );
  }

  PlaybackState _buildPlaybackState(PlaybackEvent event) {
    final processingStateMap = {
      ProcessingState.idle: AudioProcessingState.idle,
      ProcessingState.loading: AudioProcessingState.loading,
      ProcessingState.buffering: AudioProcessingState.buffering,
      ProcessingState.ready: AudioProcessingState.ready,
      ProcessingState.completed: AudioProcessingState.completed,
    };

    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (_player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.playFromMediaId,
        MediaAction.playFromSearch,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: processingStateMap[_player.processingState] ??
          AudioProcessingState.idle,
      playing: _player.playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: event.currentIndex,
    );
  }

  Future<bool> setPlaybackParameters(double speed, double pitch) async {
    try {
      // 1.40.0: Den Kanal gibt es nur unter Android.
      if (!kIsWeb && Platform.isLinux) {
        await _player.setSpeed(speed);
        await _player.setPitch(pitch);
        return true;
      }
      final result = await _pitchChannel.invokeMethod('setPlaybackParameters', {
        'speed': speed,
        'pitch': pitch,
      });
      final success = (result?['success'] as bool?) ?? false;
      return success;
    } catch (e) {
      debugPrint('PitchPlugin error: $e');
      return false;
    }
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'dispose') {
      // Before _player.dispose(): AudioPlayer.dispose() does not cancel our
      // own subscription to its event stream.
      await cancelLocalStateMirror();
      await _playingSub?.cancel();
      _playingSub = null;
      for (final sub in _childrenSubjects.values) {
        await sub.close();
      }
      _childrenSubjects.clear();
      await _player.dispose();
    }
  }
}

Future<MuslyAudioHandler> initAudioService() async {
  if (!kIsWeb && (Platform.isIOS || Platform.isAndroid || Platform.isMacOS)) {
    return AudioService.init(
      builder: () => MuslyAudioHandler(),
      config: AudioServiceConfig(
        // Strenger Schutz vor ungewollter Wiedergabe: Tasten starten Musly
        // nicht, solange es geschlossen ist.
        androidResumeOnClick: !(HeadsetSettings.instance.preventAutoplay &&
            HeadsetSettings.instance.preventStrict),
        androidNotificationChannelId: 'com.devid.musly.channel.audio',
        androidNotificationChannelName: 'Musly',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
        androidNotificationIcon: 'mipmap/ic_launcher',
        notificationColor: const Color(0xFF1DB954),
        preloadArtwork: true,
        androidBrowsableRootExtras: const {
          'android.media.browse.SEARCH_SUPPORTED': true,
        },
      ),
    );
  }

  return MuslyAudioHandler();
}
