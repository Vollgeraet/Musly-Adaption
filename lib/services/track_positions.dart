import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';
import 'advanced_settings.dart';

/// 1.35.0: Merkt sich, wo man in einem Titel aufgehört hat (für Hörbücher
/// und lange Mixe). Was gemerkt wird, steht in [AdvancedSettings].
class TrackPositions {
  static final TrackPositions instance = TrackPositions._();
  TrackPositions._();

  static const _key = 'track_positions';
  static const _maxEntries = 500;

  /// So nah am Anfang lohnt sich das Merken nicht, so nah am Ende gilt der
  /// Titel als zu Ende gehört.
  static const _edge = Duration(seconds: 10);

  SharedPreferences? _prefs;

  /// Millisekunden je Titel, zuletzt gehörte hinten.
  final Map<String, int> _saved = {};
  Song? _song;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  Future<void> initialize() async {
    _prefs ??= await SharedPreferences.getInstance();
    final raw = _prefs!.getString(_key);
    if (raw == null) return;
    try {
      (jsonDecode(raw) as Map<String, dynamic>)
          .forEach((id, ms) => _saved[id] = ms as int);
    } catch (e) {
      debugPrint('[Positions] $e');
    }
  }

  bool _wants(Song song, Duration duration) {
    final settings = AdvancedSettings.instance;
    switch (settings.rememberPosition) {
      case RememberPosition.off:
        return false;
      case RememberPosition.all:
        return true;
      case RememberPosition.long:
        final length = duration > Duration.zero
            ? duration
            : Duration(seconds: song.duration ?? 0);
        return length >= Duration(minutes: settings.longTrackMinutes);
    }
  }

  /// Laufend vom Player gemeldet, kostet nichts.
  void note(Song song, Duration position, Duration duration) {
    // Beim Titelwechsel meldet der Player kurz schon die Stelle des neuen
    // Titels (0:00), während hier noch der alte steht.
    if (_song?.id == song.id &&
        position < const Duration(seconds: 2) &&
        _position > _edge) {
      return;
    }
    _song = song;
    _position = position;
    _duration = duration;
  }

  /// Bei Titelwechsel, Pause und beim Verlassen der App.
  void commit() {
    final song = _song;
    if (song == null || !_wants(song, _duration) || _position < _edge) return;
    _saved.remove(song.id);
    if (_duration <= Duration.zero || _duration - _position > _edge) {
      _saved[song.id] = _position.inMilliseconds;
      while (_saved.length > _maxEntries) {
        _saved.remove(_saved.keys.first);
      }
    }
    unawaited(_prefs?.setString(_key, jsonEncode(_saved)));
  }

  /// Gemerkte Stelle oder null.
  Duration? of(Song song) {
    final ms = _saved[song.id];
    if (ms == null || !_wants(song, Duration.zero)) return null;
    return Duration(milliseconds: ms);
  }
}
