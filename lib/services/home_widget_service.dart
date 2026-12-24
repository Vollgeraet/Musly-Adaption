import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/auth_provider.dart';
import '../providers/player_provider.dart';
import 'queue_manager.dart';

/// Farben der Widgets. Die Reihenfolge kennt auch WidgetStore.java.
enum WidgetTheme {
  light('Hell'),
  dark('Dunkel'),
  system('Wie das System'),
  cover('Farbe vom Albumcover'),
  wallpaper('Farbe vom Hintergrundbild');

  final String label;
  const WidgetTheme(this.label);
}

/// Die drei Widgets, wie in Musicolet.
enum WidgetKind {
  simple('Einfach'),
  advanced('Erweitert'),
  queue('Aktuelle Warteschlange');

  final String label;
  const WidgetKind(this.label);
}

/// Was sich je Widget ein- und ausblenden lässt.
enum WidgetPart {
  art('Albumcover'),
  favorite('Favorit'),
  playlist('Zu Playlist hinzufügen'),
  seek('Vor- und Zurückspulen');

  final String label;
  const WidgetPart(this.label);
}

/// 1.33.0: Hält die Homescreen-Widgets aktuell und führt ihre Tasten aus.
/// Gezeichnet werden sie in packages/musly_widgets.
class HomeWidgetService extends ChangeNotifier {
  static final HomeWidgetService instance = HomeWidgetService._();
  HomeWidgetService._();

  static const _channel = MethodChannel('com.devid.musly/widgets');
  static const _prefix = 'home_widget_';

  /// So weit springen die Tasten zum Spulen.
  static const _seekStep = Duration(seconds: 10);

  static bool get supported => !kIsWeb && Platform.isAndroid;

  late PlayerProvider _player;
  late AuthProvider _auth;
  SharedPreferences? _prefs;
  final Stopwatch _sinceStart = Stopwatch();
  bool _attached = false;
  bool _hasWidgets = false;

  /// Öffnet eine Seite der App. Setzt der Hauptbildschirm.
  void Function(String page)? _onPage;

  // ---- Einstellungen ------------------------------------------------------

  WidgetTheme get theme {
    final i = _prefs?.getInt('${_prefix}theme') ?? WidgetTheme.system.index;
    return WidgetTheme.values[i.clamp(0, WidgetTheme.values.length - 1)];
  }

  /// In Prozent.
  int get transparency => _prefs?.getInt('${_prefix}transparency') ?? 0;

  bool shows(WidgetKind kind, WidgetPart part) =>
      _prefs?.getBool('$_prefix${kind.name}_${part.name}') ??
      _default(kind, part);

  static bool _default(WidgetKind kind, WidgetPart part) {
    switch (part) {
      case WidgetPart.art:
        return true;
      case WidgetPart.favorite:
      case WidgetPart.playlist:
        return kind != WidgetKind.simple;
      case WidgetPart.seek:
        return false;
    }
  }

  static bool hasPart(WidgetKind kind, WidgetPart part) =>
      part != WidgetPart.seek || kind != WidgetKind.simple;

  Future<void> setTheme(WidgetTheme value) =>
      _change((p) => p.setInt('${_prefix}theme', value.index));

  Future<void> setTransparency(int value) =>
      _change((p) => p.setInt('${_prefix}transparency', value));

  Future<void> setShows(WidgetKind kind, WidgetPart part, bool value) =>
      _change((p) => p.setBool('$_prefix${kind.name}_${part.name}', value));

  Future<void> _change(Future<bool> Function(SharedPreferences p) save) async {
    await save(_prefs ??= await SharedPreferences.getInstance());
    notifyListeners();
    await _sendSettings();
  }

  Future<void> _sendSettings() => _call('settings', {
    'theme': theme.index,
    'transparency': transparency,
    for (final kind in WidgetKind.values)
      for (final part in WidgetPart.values)
        if (hasPart(kind, part)) '${kind.name}_${part.name}': shows(kind, part),
  });

  /// Farben, die nur Android kennt, für die Vorschau.
  Future<({Color cover, Color wallpaper})?> colors() async {
    final c = await _call('colors');
    if (c is! Map) return null;
    return (
      cover: Color(c['cover'] as int),
      wallpaper: Color(c['wallpaper'] as int),
    );
  }

  /// Bittet den Startbildschirm, das Widget abzulegen. false = kann er nicht.
  Future<bool> pin(WidgetKind kind) async =>
      await _call('pin', kind.name) == true;

  // ---- Verbindung ---------------------------------------------------------

  Future<void> attach(PlayerProvider player, AuthProvider auth) async {
    if (!supported || _attached) return;
    _attached = true;
    _player = player;
    _auth = auth;
    _sinceStart.start();
    _channel.setMethodCallHandler(_onCall);
    try {
      _prefs = await SharedPreferences.getInstance();
      await _sendSettings();
      _hasWidgets = (await _call('count') as int? ?? 0) > 0;
      _player.addListener(_schedule);
      // Erst jetzt kommen Tasten an, die Musly gerade gestartet haben.
      await _call('ready');
      await _player.restored;
      await _sync();
    } catch (e) {
      debugPrint('[HomeWidget] $e');
    }
  }

  Future<Object?> _call(String method, [Object? args]) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('[HomeWidget] $method: $e');
      return null;
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'action':
        final args = call.arguments as Map;
        await _onAction(args['name'] as String, args['index'] as int);
      case 'page':
        await _openRequestedPage();
      case 'widgetsChanged':
        _hasWidgets = (await _call('count') as int? ?? 0) > 0;
        // Bei einem neuen Widget alles schicken.
        _sentCover = _unknown;
        await _sync();
    }
    return null;
  }

  // ---- Anzeige ------------------------------------------------------------

  static const _unknown = '?';

  Timer? _timer;
  bool? _sentPlaying;
  Map<String, Object?>? _sentState;
  int? _sentQueue;
  String? _sentCover = _unknown;
  String? _coverSongId;
  Timer? _coverTimer;

  /// Der Player meldet sich mehrmals je Sekunde. Play und Pause sollen sofort
  /// zu sehen sein, alles andere wird gesammelt.
  void _schedule() {
    if (_player.isPlaying != _sentPlaying) {
      _timer?.cancel();
      _timer = null;
      unawaited(_sync());
      return;
    }
    _timer ??= Timer(const Duration(milliseconds: 300), () {
      _timer = null;
      unawaited(_sync());
    });
  }

  Future<void> _sync() async {
    final song = _player.currentSong;
    final queue = _player.queue;
    _sentPlaying = _player.isPlaying;

    final queueHash = Object.hashAll(
      queue.map((s) => Object.hash(s.id, s.title, s.artist)),
    );
    if (queueHash != _sentQueue) {
      _sentQueue = queueHash;
      await _call('queue', [
        for (final s in queue) ...[s.title, s.artist ?? ''],
      ]);
    }

    final state = <String, Object?>{
      'title': song?.title,
      'artist': song?.artist,
      'starred': song?.starred == true,
      'playing': _player.isPlaying,
      'index': _player.currentIndex,
      'total': queue.length,
    };
    if (!mapEquals(state, _sentState)) {
      _sentState = state;
      await _call('state', state);
    }

    if (_hasWidgets) await _syncCover(song?.id);
  }

  Future<void> _syncCover(String? songId) async {
    final path = _player.artworkFile;
    if (path == null && songId != null) {
      // Das Cover lädt noch. Bleibt es aus, kommt ein leeres Bild.
      if (_coverSongId != songId) {
        _coverSongId = songId;
        _coverTimer?.cancel();
        _coverTimer = Timer(const Duration(seconds: 2), () async {
          if (_player.currentSong?.id == songId) {
            await _sendCover(_player.artworkFile);
          }
        });
      }
      return;
    }
    _coverSongId = songId;
    _coverTimer?.cancel();
    await _sendCover(path);
  }

  Future<void> _sendCover(String? path) async {
    if (path == _sentCover) return;
    _sentCover = path;
    await _call('cover', path);
  }

  // ---- Tasten -------------------------------------------------------------

  Future<void> _onAction(String name, int index) async {
    // Hat der Tipp Musly erst gestartet, fehlen noch Warteschlange und Server.
    await _player.restored.timeout(
      const Duration(seconds: 4),
      onTimeout: () {},
    );
    for (var i = 0; i < 30 && _auth.state == AuthState.unknown; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    // Nichts davon abwarten: Manche dieser Aufrufe enden erst, wenn wieder
    // pausiert wird.
    switch (name) {
      case 'playPause':
        unawaited(_player.togglePlayPause());
      case 'next':
        unawaited(_player.skipNext());
      case 'previous':
        unawaited(_player.skipPrevious());
      case 'forward':
        unawaited(_player.seekBy(_seekStep));
      case 'rewind':
        unawaited(_player.seekBy(-_seekStep));
      case 'favorite':
        unawaited(_player.toggleFavorite());
      case 'jump':
        final queue = QueueManager.instance.activeId;
        if (queue != null && index >= 0 && index < _player.queue.length) {
          unawaited(_player.activateQueue(queue, index: index));
        }
    }
    // Android hält Musly nur wach, bis das hier fertig ist. Beim Kaltstart
    // muss bis dahin die Wiedergabe mit ihrer Benachrichtigung laufen.
    if (_sinceStart.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 2500));
    }
  }

  // ---- Seiten -------------------------------------------------------------

  void listenForPages(void Function(String page) onPage) {
    if (!supported) return;
    _onPage = onPage;
    unawaited(_openRequestedPage());
  }

  void stopListeningForPages() => _onPage = null;

  Future<void> _openRequestedPage() async {
    final open = _onPage;
    if (open == null) return;
    final page = await _call('takePage');
    if (page is String) open(page);
  }
}
