import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';

/// v182: Eine gespeicherte Warteschlange (Musicolet-Stil, max. 20).
class QueueEntry {
  final String id;
  String name;

  /// Titel dieser Warteschlange. Für die aktive Warteschlange ist die
  /// Wahrheit die Warteschlange des Players (PlayerProvider.queue); hier
  /// steht dann nur der letzte Schnappschuss. `null` = noch nicht geladen.
  List<Song>? songs;

  /// Zuletzt gespielter Titel und Position darin.
  int index;
  int positionMs;

  QueueEntry({
    required this.id,
    required this.name,
    this.songs,
    this.index = 0,
    this.positionMs = 0,
  });

  Map<String, dynamic> toMeta() => {
        'id': id,
        'name': name,
        'index': index,
        'pos': positionMs,
      };

  static QueueEntry fromMeta(Map<String, dynamic> j) => QueueEntry(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? 'Warteschlange',
        index: (j['index'] as num?)?.toInt() ?? 0,
        positionMs: (j['pos'] as num?)?.toInt() ?? 0,
      );
}

/// v182: Verwaltet bis zu 20 Warteschlangen. Die aktive (gerade gespielte)
/// Warteschlange lebt im PlayerProvider; beim Wechsel wird sie hier als
/// Schnappschuss abgelegt. Gespeichert wird in Dateien (eine pro
/// Warteschlange + eine Übersicht), damit große Listen nicht in den
/// SharedPreferences landen.
class QueueManager extends ChangeNotifier {
  QueueManager._();
  static final QueueManager instance = QueueManager._();

  static const int maxQueues = 20;

  final List<QueueEntry> _entries = [];
  String? _activeId;
  String? _viewedId;
  bool _loaded = false;
  Directory? _dir;
  Timer? _metaTimer;

  bool get loaded => _loaded;
  List<QueueEntry> get entries => List.unmodifiable(_entries);
  String? get activeId => _activeId;
  QueueEntry? byId(String? id) {
    if (id == null) return null;
    for (final e in _entries) {
      if (e.id == id) return e;
    }
    return null;
  }

  QueueEntry? get active => byId(_activeId);

  /// Die neueste Warteschlange mit diesem Namen.
  QueueEntry? byName(String name) {
    for (final e in _entries.reversed) {
      if (e.name == name.trim()) return e;
    }
    return null;
  }

  /// Die im Warteschlangen-Tab angezeigte Warteschlange (Radio-Knopf).
  QueueEntry? get viewed => byId(_viewedId) ?? active;
  int numberOf(QueueEntry e) => _entries.indexOf(e) + 1;
  int indexOf(String id) => _entries.indexWhere((e) => e.id == id);
  bool isActive(QueueEntry e) => e.id == _activeId;

  // ── Speicher ──────────────────────────────────────────────────────────
  Future<Directory> _queueDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}musly_queues');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  Future<File> _songsFile(String id) async {
    final d = await _queueDir();
    return File('${d.path}${Platform.pathSeparator}$id.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final d = await _queueDir();
      final f = File('${d.path}${Platform.pathSeparator}index.json');
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final list = (j['entries'] as List<dynamic>? ?? const [])
            .map((e) => QueueEntry.fromMeta(e as Map<String, dynamic>))
            .toList();
        // Vor dem Laden schon angelegte Warteschlangen (App-Start-Rennen)
        // bleiben erhalten und hinten angehängt.
        final pre = List<QueueEntry>.of(_entries);
        final preActive = _activeId;
        _entries
          ..clear()
          ..addAll(list)
          ..addAll(pre);
        _activeId = preActive ?? j['active'] as String?;
        _viewedId = preActive ?? j['viewed'] as String?;
        while (_entries.length > maxQueues) {
          final victim = _entries.firstWhere((x) => x.id != _activeId);
          _entries.remove(victim);
          _deleteSongsFile(victim.id);
        }
        if (byId(_activeId) == null) _activeId = null;
        if (byId(_viewedId) == null) _viewedId = _activeId;
      }
    } catch (e) {
      debugPrint('[Queues] load failed: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  void _saveMeta() {
    _metaTimer?.cancel();
    _metaTimer = Timer(const Duration(milliseconds: 300), () async {
      try {
        final d = await _queueDir();
        final f = File('${d.path}${Platform.pathSeparator}index.json');
        await f.writeAsString(jsonEncode({
          'active': _activeId,
          'viewed': _viewedId,
          'entries': _entries.map((e) => e.toMeta()).toList(),
        }));
      } catch (e) {
        debugPrint('[Queues] save meta failed: $e');
      }
    });
  }

  Future<void> _saveSongs(QueueEntry e) async {
    final songs = e.songs;
    if (songs == null) return;
    try {
      final f = await _songsFile(e.id);
      await f.writeAsString(jsonEncode(songs.map((s) => s.toJson()).toList()));
    } catch (err) {
      debugPrint('[Queues] save songs failed: $err');
    }
  }

  Future<void> _deleteSongsFile(String id) async {
    try {
      final f = await _songsFile(id);
      if (await f.exists()) await f.delete();
      final o = await _originFile(id);
      if (await o.exists()) await o.delete();
    } catch (_) {}
  }

  // v183: Ursprüngliche Reihenfolge der Liste (nur gespeichert, wenn die
  // Warteschlange beim Anlegen gemischt wurde).
  Future<File> _originFile(String id) async {
    final d = await _queueDir();
    return File('${d.path}${Platform.pathSeparator}$id.origin.json');
  }

  Future<void> _saveOrigin(String id, List<String> ids) async {
    try {
      final f = await _originFile(id);
      await f.writeAsString(jsonEncode(ids));
    } catch (_) {}
  }

  /// Ursprüngliche Reihenfolge (IDs) oder null = Reihenfolge der
  /// Warteschlange selbst.
  Future<List<String>?> originIds(QueueEntry e) async {
    try {
      final f = await _originFile(e.id);
      if (!await f.exists()) return null;
      return (jsonDecode(await f.readAsString()) as List<dynamic>)
          .cast<String>();
    } catch (_) {
      return null;
    }
  }

  /// Lädt die Titel einer (nicht aktiven) Warteschlange bei Bedarf.
  Future<List<Song>> ensureLoaded(QueueEntry e) async {
    if (e.songs != null) return e.songs!;
    var list = <Song>[];
    try {
      final f = await _songsFile(e.id);
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString()) as List<dynamic>;
        list = raw
            .map((j) => Song.fromJson(j as Map<String, dynamic>))
            .toList();
      }
    } catch (err) {
      debugPrint('[Queues] load songs failed: $err');
    }
    e.songs = list;
    notifyListeners();
    return list;
  }

  String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

  // ── Aktive Warteschlange ──────────────────────────────────────────────

  /// Legt die bisher aktive Warteschlange als Schnappschuss ab.
  void archiveActive(List<Song> songs, int index, Duration position) {
    final a = active;
    if (a == null || songs.isEmpty) return;
    a.songs = List<Song>.of(songs);
    a.index = index < 0 ? 0 : index;
    a.positionMs = position.inMilliseconds;
    _saveSongs(a);
    _saveMeta();
  }

  /// Schnappschuss der aktiven Warteschlange schreiben (App pausiert).
  void persistActive(List<Song> songs, int index, Duration position) =>
      archiveActive(songs, index, position);

  /// Neue Warteschlange aus einer frisch gestarteten Liste; wird aktiv und
  /// angezeigt. Bei mehr als 20 fällt die älteste (nicht aktive) weg.
  /// Mit [replaceId] tritt sie an die Stelle einer vorhandenen.
  void createActive(String name, {List<String>? originIds, String? replaceId}) {
    final e = QueueEntry(id: _newId(), name: name.trim().isEmpty
        ? 'Warteschlange'
        : name.trim());
    if (originIds != null && originIds.isNotEmpty) _saveOrigin(e.id, originIds);
    final old = replaceId == null ? -1 : indexOf(replaceId);
    if (old >= 0) {
      _entries[old] = e;
      _deleteSongsFile(replaceId!);
    } else {
      _entries.add(e);
    }
    _activeId = e.id;
    _viewedId = e.id;
    while (_entries.length > maxQueues) {
      final victim = _entries.firstWhere((x) => x.id != _activeId);
      _entries.remove(victim);
      _deleteSongsFile(victim.id);
    }
    _saveMeta();
    notifyListeners();
  }

  /// 1.25.0: Neue Warteschlange, ohne die laufende Wiedergabe oder die
  /// Anzeige zu wechseln.
  QueueEntry createInactive(String name, List<Song> songs) {
    final e = QueueEntry(
      id: _newId(),
      name: name.trim().isEmpty ? 'Warteschlange' : name.trim(),
      songs: List<Song>.of(songs),
    );
    _entries.add(e);
    while (_entries.length > maxQueues) {
      final victim =
          _entries.firstWhere((x) => x.id != _activeId && x.id != e.id);
      _entries.remove(victim);
      _deleteSongsFile(victim.id);
    }
    _saveSongs(e);
    _saveMeta();
    notifyListeners();
    return e;
  }

  /// Macht [id] zur aktiven Warteschlange. Die bisher aktive wird vorher
  /// abgelegt (falls [currentSongs] übergeben). Liefert die Ziel-Einträge
  /// mit geladenen Titeln.
  Future<QueueEntry?> switchActive(
    String id, {
    List<Song>? currentSongs,
    int currentIndex = 0,
    Duration currentPosition = Duration.zero,
  }) async {
    final target = byId(id);
    if (target == null) return null;
    if (currentSongs != null && _activeId != id) {
      archiveActive(currentSongs, currentIndex, currentPosition);
    }
    await ensureLoaded(target);
    _activeId = id;
    _viewedId = id;
    _saveMeta();
    notifyListeners();
    return target;
  }

  // ── Verwaltung ────────────────────────────────────────────────────────
  void setViewed(String id) {
    if (byId(id) == null) return;
    _viewedId = id;
    final e = byId(id)!;
    if (!isActive(e)) ensureLoaded(e);
    _saveMeta();
    notifyListeners();
  }

  void rename(String id, String name) {
    final e = byId(id);
    if (e == null || name.trim().isEmpty) return;
    e.name = name.trim();
    _saveMeta();
    notifyListeners();
  }

  void reorder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    final e = _entries.removeAt(oldIndex);
    _entries.insert(newIndex, e);
    _saveMeta();
    notifyListeners();
  }

  /// Entfernt eine Warteschlange. War sie aktiv, gibt es danach keine
  /// aktive mehr (der PlayerProvider wählt eine neue).
  void remove(String id) {
    final e = byId(id);
    if (e == null) return;
    _entries.remove(e);
    _deleteSongsFile(id);
    if (_activeId == id) _activeId = null;
    if (_viewedId == id) _viewedId = _activeId;
    _saveMeta();
    notifyListeners();
  }

  void removeAllExcept(String keepId) {
    for (final e in List<QueueEntry>.of(_entries)) {
      if (e.id != keepId) {
        _entries.remove(e);
        _deleteSongsFile(e.id);
      }
    }
    if (_activeId != keepId) _activeId = null;
    _viewedId = keepId;
    _saveMeta();
    notifyListeners();
  }

  void clearAll() {
    for (final e in _entries) {
      _deleteSongsFile(e.id);
    }
    _entries.clear();
    _activeId = null;
    _viewedId = null;
    _saveMeta();
    notifyListeners();
  }

  /// Änderungen an einer nicht aktiven Warteschlange (Titel entfernt,
  /// verschoben, sortiert).
  void updateSongs(QueueEntry e, List<Song> songs, {int? index}) {
    e.songs = List<Song>.of(songs);
    if (index != null) e.index = index;
    if (e.index >= songs.length) e.index = songs.isEmpty ? 0 : songs.length - 1;
    _saveSongs(e);
    _saveMeta();
    notifyListeners();
  }
}
