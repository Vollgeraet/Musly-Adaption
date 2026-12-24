import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';
import '../utils/song_sorting.dart';

/// Zurück-Taste im Hauptbildschirm.
enum BackAction {
  firstTab('Zum ersten Tab, dann beenden'),
  history('Zu den zuletzt geöffneten Tabs, dann beenden'),
  nowPlaying('Zur aktuellen Wiedergabe, dann beenden');

  final String label;
  const BackAction(this.label);
}

/// "Weiter" und "Zurück" von außen (Benachrichtigung, Kopfhörer, Widget).
enum OutsideSkip {
  skip('Aus', 'Wechselt den Titel.'),
  seek('Immer', 'Spult, statt den Titel zu wechseln.'),
  seekWhenTwice('Nur bei zweimal Drücken',
      'Zweimal innerhalb von 2 Sekunden spult. Einmal wechselt den Titel, '
          'aber erst nach 2 Sekunden.');

  final String label;
  final String description;
  const OutsideSkip(this.label, this.description);
}

/// Position einzelner Titel merken.
enum RememberPosition {
  off('Aus'),
  long('Nur lange Titel'),
  all('Alle Titel');

  final String label;
  const RememberPosition(this.label);
}

/// Es gibt schon eine Warteschlange mit dem Namen der gestarteten Liste.
enum SameNameQueue {
  keepBoth('Beide behalten'),
  replace('Vorhandene ersetzen'),
  merge('Mit der vorhandenen zusammenführen'),
  ask('Jedes Mal fragen');

  final String label;
  const SameNameQueue(this.label);
}

/// Wonach gruppiert gemischt wird ("Erweitertes Mischen").
enum ShuffleGroup {
  album('Alben mischen', 'Album'),
  artist('Künstler mischen', 'Interpret'),
  genre('Genres mischen', 'Genre'),
  folder('Ordner mischen', 'Ordner');

  final String label;
  final String unit;
  const ShuffleGroup(this.label, this.unit);
}

/// Felder, bei denen Wörter am Anfang ignoriert werden können.
enum SortField {
  title('Titel'),
  album('Album'),
  artist('Interpret'),
  genre('Genre'),
  folder('Ordner'),

  /// Dateinamen und Namen von Wiedergabelisten, immer vollständig.
  other('');

  final String label;
  const SortField(this.label);

  static const selectable = [title, album, artist, genre, folder];
}

const searchEngines = <String, String>{
  'Google': 'https://www.google.com/search?q=',
  'DuckDuckGo': 'https://duckduckgo.com/?q=',
  'Startpage': 'https://www.startpage.com/do/search?q=',
  'Bing': 'https://www.bing.com/search?q=',
  'Ecosia': 'https://www.ecosia.org/search?q=',
  'Yandex': 'https://yandex.com/search/?text=',
  'Baidu': 'https://www.baidu.com/s?wd=',
  'Kagi': 'https://kagi.com/search?q=',
};

/// 1.35.0: Tab "Erweitert" (Vorbild Musicolet). Die Standardwerte entsprechen
/// dem bisherigen Verhalten von Musly, nicht dem von Musicolet.
class AdvancedSettings extends ChangeNotifier {
  static final AdvancedSettings instance = AdvancedSettings._();
  AdvancedSettings._();

  static const defaultLyricsQuery = '<ar> <t> lyrics';
  static const _prefix = 'advanced_';

  SharedPreferences? _prefs;

  Future<void> initialize() async {
    if (_prefs != null) return;
    _prefs = await SharedPreferences.getInstance();
    Song.showFileNames = showFileNames;
  }

  bool _bool(String key, bool normal) =>
      _prefs?.getBool('$_prefix$key') ?? normal;

  int _int(String key, int normal) => _prefs?.getInt('$_prefix$key') ?? normal;

  T _enum<T extends Enum>(String key, List<T> values) =>
      values.asNameMap()[_prefs?.getString('$_prefix$key')] ?? values.first;

  Future<void> _set(String key, Object? value) async {
    await initialize();
    final k = '$_prefix$key';
    if (value == null) {
      await _prefs!.remove(k);
    } else if (value is bool) {
      await _prefs!.setBool(k, value);
    } else if (value is int) {
      await _prefs!.setInt(k, value);
    } else if (value is List<String>) {
      await _prefs!.setStringList(k, value);
    } else {
      await _prefs!.setString(k, value is Enum ? value.name : '$value');
    }
    notifyListeners();
  }

  // ---- Anzeige ------------------------------------------------------------

  bool get showFileNames => _bool('show_file_names', false);
  Future<void> setShowFileNames(bool v) {
    Song.showFileNames = v;
    return _set('show_file_names', v);
  }

  /// false = nirgends Cover laden, auch nicht aus dem Zwischenspeicher.
  bool get loadCovers => _bool('load_covers', true);
  Future<void> setLoadCovers(bool v) => _set('load_covers', v);

  // ---- App ----------------------------------------------------------------

  /// App aus der Übersicht wischen beendet die Wiedergabe.
  bool get stopOnSwipe => _bool('stop_on_swipe', true);
  Future<void> setStopOnSwipe(bool v) => _set('stop_on_swipe', v);

  /// Minuten ohne Wiedergabe, 0 = nie.
  int get autoCloseMinutes => _int('auto_close_minutes', 0);
  Future<void> setAutoCloseMinutes(int v) => _set('auto_close_minutes', v);

  BackAction get backAction => _enum('back_action', BackAction.values);
  Future<void> setBackAction(BackAction v) => _set('back_action', v);

  bool get confirmExit => _bool('confirm_exit', false);
  Future<void> setConfirmExit(bool v) => _set('confirm_exit', v);

  bool get playOnStart => _bool('play_on_start', false);
  Future<void> setPlayOnStart(bool v) => _set('play_on_start', v);

  // ---- Wiedergabe ---------------------------------------------------------

  /// Ab so vielen Sekunden springt "Zurück" an den Anfang des Titels,
  /// 0 = immer zum vorherigen Titel.
  int get restartAfterSeconds => _int('restart_after_seconds', 3);
  Future<void> setRestartAfterSeconds(int v) =>
      _set('restart_after_seconds', v);

  OutsideSkip get outsideSkip => _enum('outside_skip', OutsideSkip.values);
  Future<void> setOutsideSkip(OutsideSkip v) => _set('outside_skip', v);

  Duration get forwardStep => Duration(seconds: _int('forward_seconds', 10));
  Future<void> setForwardSeconds(int v) => _set('forward_seconds', v);

  Duration get rewindStep => Duration(seconds: _int('rewind_seconds', 10));
  Future<void> setRewindSeconds(int v) => _set('rewind_seconds', v);

  /// Prozent der Laufzeit, 0 = 50 % oder 4 Minuten (Regel von Last.fm).
  int get playedPercent => _int('played_percent', 0);
  Future<void> setPlayedPercent(int v) => _set('played_percent', v);

  RememberPosition get rememberPosition =>
      _enum('remember_position', RememberPosition.values);
  Future<void> setRememberPosition(RememberPosition v) =>
      _set('remember_position', v);

  int get longTrackMinutes => _int('long_track_minutes', 20);
  Future<void> setLongTrackMinutes(int v) => _set('long_track_minutes', v);

  bool get askToResume => _bool('ask_to_resume', true);
  Future<void> setAskToResume(bool v) => _set('ask_to_resume', v);

  // ---- Warteschlangen -----------------------------------------------------

  /// Zufallswiedergabe einschalten: alles mischen statt nur die folgenden.
  bool get shuffleAll => _bool('shuffle_all', false);
  Future<void> setShuffleAll(bool v) => _set('shuffle_all', v);

  /// Sortieren nach "Zufällig": alles mischen statt nur die folgenden.
  bool get randomizeAll => _bool('randomize_all', true);
  Future<void> setRandomizeAll(bool v) => _set('randomize_all', v);

  SameNameQueue get sameNameQueue =>
      _enum('same_name_queue', SameNameQueue.values);
  Future<void> setSameNameQueue(SameNameQueue v) => _set('same_name_queue', v);

  // ---- Suche --------------------------------------------------------------

  /// null = jedes Mal fragen.
  String? get searchEngine {
    final name = _prefs?.getString('${_prefix}search_engine');
    return searchEngines.containsKey(name) ? name : null;
  }

  Future<void> setSearchEngine(String? v) => _set('search_engine', v);

  String get lyricsQuery =>
      _prefs?.getString('${_prefix}lyrics_query') ?? defaultLyricsQuery;
  Future<void> setLyricsQuery(String v) => _set(
      'lyrics_query', v.trim().isEmpty ? null : v.trim());

  // ---- Sortieren ----------------------------------------------------------

  /// Reihenfolge innerhalb einer Gruppe, null = wie in der Liste.
  SongSortOption? groupOrder(ShuffleGroup group) => SongSortOption.values
      .asNameMap()[_prefs?.getString('${_prefix}group_${group.name}')];
  Future<void> setGroupOrder(ShuffleGroup group, SongSortOption? v) =>
      _set('group_${group.name}', v);

  /// In Kleinbuchstaben. Zwischengespeichert, weil das Sortieren sie für
  /// jeden Titel braucht.
  List<String>? _ignoredWords;
  List<String> get ignoredWords => _ignoredWords ??=
      _words(_prefs?.getString('${_prefix}ignored_words') ?? '');

  static List<String> _words(String text) => text
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();

  Future<void> setIgnoredWords(String v) {
    _ignoredWords = _words(v);
    return _set('ignored_words', _ignoredWords!.join(' '));
  }

  Set<SortField>? _ignoreIn;
  Set<SortField> get ignoreIn => _ignoreIn ??=
      switch (_prefs?.getStringList('${_prefix}ignore_in')) {
        null => {SortField.title, SortField.album, SortField.artist},
        final names => {
            for (final f in SortField.selectable)
              if (names.contains(f.name)) f,
          },
      };

  Future<void> setIgnoreIn(Set<SortField> v) {
    _ignoreIn = Set.of(v);
    return _set('ignore_in', [for (final f in v) f.name]);
  }

  /// "Track 2" vor "Track 10".
  bool get naturalSort => _bool('natural_sort', false);
  Future<void> setNaturalSort(bool v) => _set('natural_sort', v);
}
