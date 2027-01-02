import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';

/// Momentaufnahme der Wiedergabe für [LinuxMediaService].
class MediaSnapshot {
  final String id;
  final String title;
  final String? artist;
  final String? album;

  /// Pfad einer Bilddatei. Keine Server-Adresse: Plasma kennt weder die
  /// Anmeldung noch die eigene Root-CA.
  final String? coverFile;
  final Duration duration;
  final Duration position;
  final bool playing;
  final bool hasNext;
  final bool hasPrevious;
  final bool canSeek;
  final bool shuffle;

  /// 'None', 'Track' oder 'Playlist'
  final String loop;
  final double volume;
  final double speed;

  const MediaSnapshot({
    required this.id,
    required this.title,
    this.artist,
    this.album,
    this.coverFile,
    this.duration = Duration.zero,
    this.position = Duration.zero,
    this.playing = false,
    this.hasNext = false,
    this.hasPrevious = false,
    this.canSeek = true,
    this.shuffle = false,
    this.loop = 'None',
    this.volume = 1,
    this.speed = 1,
  });
}

/// Was der Desktop bei Musly auslösen kann.
class MediaCommands {
  final Future<void> Function() play;
  final Future<void> Function() pause;
  final Future<void> Function() toggle;
  final Future<void> Function() stop;
  final Future<void> Function() next;
  final Future<void> Function() previous;
  final Future<void> Function(Duration position) seek;
  final Future<void> Function(double volume) setVolume;
  final Future<void> Function(double speed) setSpeed;
  final void Function(bool on) setShuffle;
  final void Function(String loop) setLoop;
  final Future<void> Function() raise;
  final Future<void> Function() quit;

  const MediaCommands({
    required this.play,
    required this.pause,
    required this.toggle,
    required this.stop,
    required this.next,
    required this.previous,
    required this.seek,
    required this.setVolume,
    required this.setSpeed,
    required this.setShuffle,
    required this.setLoop,
    required this.raise,
    required this.quit,
  });
}

/// 1.40.0: Meldet Musly beim Linux-Desktop als Mediaplayer an (MPRIS über
/// D-Bus). Damit gehen Medientasten, Kopfhörertasten, die Mediensteuerung in
/// der Kontrollleiste und die am Sperrbildschirm.
///
/// MPRIS besteht aus zwei Schnittstellen mit Eigenschaften, die der Desktop
/// abfragt. Ändert sich eine, muss Musly das selbst melden. Ausnahme ist die
/// Position: Der Desktop rechnet sie weiter und erfährt nur von Sprüngen.
class LinuxMediaService {
  LinuxMediaService._(this._client, this._object);

  static const _name = 'org.mpris.MediaPlayer2.musly';

  final DBusClient _client;
  final _MprisObject _object;

  /// null, wenn es keinen D-Bus gibt. Musly läuft dann ohne Medientasten.
  static Future<LinuxMediaService?> start(MediaCommands commands) async {
    final client = DBusClient.session();
    try {
      final object = _MprisObject(commands);
      await client.registerObject(object);
      final reply = await client
          .requestName(_name, flags: {DBusRequestNameFlag.doNotQueue});
      if (reply == DBusRequestNameReply.exists) {
        // Musly läuft schon einmal.
        await client.requestName('$_name.instance$pid');
      }
      return LinuxMediaService._(client, object);
    } catch (_) {
      unawaited(client.close().catchError((_) {}));
      return null;
    }
  }

  /// null = es ist nichts geladen.
  void update(MediaSnapshot? snapshot) => _object.update(snapshot);

  Future<void> dispose() => _client.close();
}

class _MprisObject extends DBusObject {
  _MprisObject(this._commands)
      : super(DBusObjectPath('/org/mpris/MediaPlayer2'));

  static const _root = 'org.mpris.MediaPlayer2';
  static const _player = 'org.mpris.MediaPlayer2.Player';
  static const _noTrack = '/org/mpris/MediaPlayer2/TrackList/NoTrack';

  final MediaCommands _commands;
  MediaSnapshot? _now;
  late Map<String, DBusValue> _sent = _playerProperties();

  /// Läuft seit der letzten bekannten Position mit.
  final _since = Stopwatch()..start();

  Duration get _position {
    final now = _now;
    if (now == null) return Duration.zero;
    if (!now.playing) return now.position;
    final position = now.position + _since.elapsed * now.speed;
    return now.duration > Duration.zero && position > now.duration
        ? now.duration
        : position;
  }

  void update(MediaSnapshot? next) {
    final expected = _position;
    final sameTrack = next?.id == _now?.id;
    _now = next;
    _since.reset();

    final properties = _playerProperties();
    final changed = {
      for (final e in properties.entries)
        if (_sent[e.key] != e.value) e.key: e.value,
    };
    _sent = properties;
    if (changed.isNotEmpty) {
      _ignore(emitPropertiesChanged(_player, changedProperties: changed));
    }
    if (next == null) return;
    final jump = (next.position - expected).inMilliseconds.abs() > 1500;
    if (!sameTrack || jump) _emitSeeked(next.position);
  }

  void _emitSeeked(Duration position) => _ignore(emitSignal(
      _player, 'Seeked', [DBusInt64(position.inMicroseconds)]));

  void _ignore(Future<void> future) => unawaited(future.catchError((_) {}));

  // ── Eigenschaften ───────────────────────────────────────────────────────

  static final Map<String, DBusValue> _rootProperties = {
    'CanQuit': const DBusBoolean(true),
    'CanRaise': const DBusBoolean(true),
    'HasTrackList': const DBusBoolean(false),
    'Identity': const DBusString('Musly'),
    // Name der .desktop-Datei, davon nimmt Plasma das Symbol.
    'DesktopEntry': const DBusString('com.devid.musly'),
    'SupportedUriSchemes': DBusArray.string(const []),
    'SupportedMimeTypes': DBusArray.string(const []),
  };

  Map<String, DBusValue> _playerProperties() {
    final now = _now;
    final loaded = now != null;
    return {
      'PlaybackStatus': DBusString(!loaded
          ? 'Stopped'
          : now.playing
              ? 'Playing'
              : 'Paused'),
      'LoopStatus': DBusString(now?.loop ?? 'None'),
      'Rate': DBusDouble(now?.speed ?? 1),
      'Shuffle': DBusBoolean(now?.shuffle ?? false),
      'Metadata': DBusDict.stringVariant(_metadata(now)),
      'Volume': DBusDouble(now?.volume ?? 1),
      'MinimumRate': const DBusDouble(0.25),
      'MaximumRate': const DBusDouble(4),
      'CanGoNext': DBusBoolean(now?.hasNext ?? false),
      'CanGoPrevious': DBusBoolean(now?.hasPrevious ?? false),
      'CanPlay': DBusBoolean(loaded),
      'CanPause': DBusBoolean(loaded),
      'CanSeek': DBusBoolean(now?.canSeek ?? false),
      'CanControl': const DBusBoolean(true),
    };
  }

  /// Objektpfade erlauben nur Buchstaben, Ziffern und "_".
  static String _trackPath(String id) =>
      '/com/devid/musly/track/${utf8.encode(id).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

  static Map<String, DBusValue> _metadata(MediaSnapshot? now) {
    if (now == null || now.id.isEmpty) {
      return {'mpris:trackid': DBusObjectPath(_noTrack)};
    }
    final artist = now.artist, album = now.album, cover = now.coverFile;
    return {
      'mpris:trackid': DBusObjectPath(_trackPath(now.id)),
      'xesam:title': DBusString(now.title),
      if (artist != null && artist.isNotEmpty)
        'xesam:artist': DBusArray.string([artist]),
      if (album != null && album.isNotEmpty) 'xesam:album': DBusString(album),
      if (cover != null) 'mpris:artUrl': DBusString(Uri.file(cover).toString()),
      if (now.duration > Duration.zero)
        'mpris:length': DBusInt64(now.duration.inMicroseconds),
    };
  }

  Map<String, DBusValue>? _all(String interface) => switch (interface) {
        _root => _rootProperties,
        _player => {
            ..._playerProperties(),
            'Position': DBusInt64(_position.inMicroseconds),
          },
        _ => null,
      };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final value = _all(interface)?[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(_all(interface) ?? const {});

  @override
  Future<DBusMethodResponse> setProperty(
      String interface, String name, DBusValue value) async {
    if (interface != _player) {
      return _all(interface)?.containsKey(name) ?? false
          ? DBusMethodErrorResponse.propertyReadOnly()
          : DBusMethodErrorResponse.unknownProperty();
    }
    switch (name) {
      case 'LoopStatus' when value is DBusString:
        final loop = value.asString();
        if (!const {'None', 'Track', 'Playlist'}.contains(loop)) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        _commands.setLoop(loop);
      case 'Shuffle' when value is DBusBoolean:
        _commands.setShuffle(value.asBoolean());
      case 'Volume' when value is DBusDouble:
        _ignore(_commands.setVolume(value.asDouble().clamp(0.0, 1.0)));
      case 'Rate' when value is DBusDouble:
        // Laut MPRIS bedeutet 0 dasselbe wie Pause.
        _ignore(value.asDouble() == 0
            ? _commands.pause()
            : _commands.setSpeed(value.asDouble().clamp(0.25, 4.0)));
      case 'LoopStatus' || 'Shuffle' || 'Volume' || 'Rate':
        return DBusMethodErrorResponse.invalidArgs();
      default:
        return _all(_player)!.containsKey(name)
            ? DBusMethodErrorResponse.propertyReadOnly()
            : DBusMethodErrorResponse.unknownProperty();
    }
    return DBusMethodSuccessResponse();
  }

  // ── Befehle ─────────────────────────────────────────────────────────────

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _root && call.interface != _player) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final now = _now;
    final action = switch ((call.interface, call.name)) {
      (_root, 'Raise') => _commands.raise,
      (_root, 'Quit') => _commands.quit,
      (_player, 'Play') => _commands.play,
      (_player, 'Pause') => _commands.pause,
      (_player, 'PlayPause') => _commands.toggle,
      (_player, 'Stop') => _commands.stop,
      (_player, 'Next') => _commands.next,
      (_player, 'Previous') => _commands.previous,
      _ => null,
    };
    if (action != null) {
      if (call.values.isNotEmpty) return DBusMethodErrorResponse.invalidArgs();
      // Nicht abwarten: Der Desktop braucht die Antwort sofort.
      _ignore(action());
      return DBusMethodSuccessResponse();
    }

    switch ((call.interface, call.name)) {
      case (_player, 'Seek'):
        if (call.signature != DBusSignature('x')) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        if (now == null || !now.canSeek) return DBusMethodSuccessResponse();
        final target =
            _position + Duration(microseconds: call.values[0].asInt64());
        if (now.duration > Duration.zero && target > now.duration) {
          _ignore(_commands.next());
        } else {
          _ignore(
              _commands.seek(target < Duration.zero ? Duration.zero : target));
        }
        return DBusMethodSuccessResponse();
      case (_player, 'SetPosition'):
        if (call.signature != DBusSignature('ox')) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final target = Duration(microseconds: call.values[1].asInt64());
        // Gehört die Angabe zu einem anderen Titel, ist sie veraltet.
        if (now != null &&
            now.canSeek &&
            call.values[0].asObjectPath().value == _trackPath(now.id) &&
            target >= Duration.zero &&
            target <= now.duration) {
          _ignore(_commands.seek(target));
        }
        return DBusMethodSuccessResponse();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectProperty property(String name, DBusValue value) =>
        DBusIntrospectProperty(name, value.signature,
            access: const {'LoopStatus', 'Shuffle', 'Volume', 'Rate'}
                    .contains(name)
                ? DBusPropertyAccess.readwrite
                : DBusPropertyAccess.read);
    DBusIntrospectArgument argument(String type, String name) =>
        DBusIntrospectArgument(DBusSignature(type), DBusArgumentDirection.in_,
            name: name);
    return [
      DBusIntrospectInterface(_root, methods: [
        DBusIntrospectMethod('Raise'),
        DBusIntrospectMethod('Quit'),
      ], properties: [
        for (final e in _all(_root)!.entries) property(e.key, e.value),
      ]),
      DBusIntrospectInterface(_player, methods: [
        for (final name in const [
          'Next',
          'Previous',
          'Pause',
          'PlayPause',
          'Stop',
          'Play',
        ])
          DBusIntrospectMethod(name),
        DBusIntrospectMethod('Seek', args: [argument('x', 'Offset')]),
        DBusIntrospectMethod('SetPosition',
            args: [argument('o', 'TrackId'), argument('x', 'Position')]),
      ], signals: [
        DBusIntrospectSignal('Seeked', args: [
          DBusIntrospectArgument(
              DBusSignature('x'), DBusArgumentDirection.out,
              name: 'Position'),
        ]),
      ], properties: [
        for (final e in _all(_player)!.entries) property(e.key, e.value),
      ]),
    ];
  }
}
