import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Wie sehr Musly Rücksicht nimmt, wenn andere Apps Ton abspielen. Jede Stufe
/// enthält die davor (Stufen wie in Musicolet).
enum FocusLevel {
  off('Aus', 'Musly spielt immer weiter, auch bei Anrufen.'),
  calls('Nur Anrufe', 'Musly pausiert bei Anrufen.'),
  longSounds('Anrufe und andere Medien',
      'Musly pausiert auch, wenn eine andere App Musik oder ein Video startet.'),
  duck('Zusätzlich leiser bei kurzen Tönen',
      'Bei Benachrichtigungen und Navigationsansagen wird die Musik leiser.'),
  pauseAlways('Zusätzlich Pause bei kurzen Tönen',
      'Bei Benachrichtigungen und Navigationsansagen pausiert die Musik.');

  final String title;
  final String description;
  const FocusLevel(this.title, this.description);

  /// Meldet Musly sich bei Android überhaupt als Tonquelle an? Ohne Anmeldung
  /// bringt es andere Apps nicht zum Pausieren.
  bool get requestsFocus => index >= longSounds.index;
}

/// 1.31.0: Audiofokus und Verhalten bei Lautstärke 0 (Vorbild Musicolet,
/// gleiche Standardwerte).
class AudioFocusSettings extends ChangeNotifier {
  static final AudioFocusSettings instance = AudioFocusSettings._();
  AudioFocusSettings._();

  static const _kLevel = 'audio_focus_level';
  static const _kResumeAfterCall = 'audio_focus_resume_after_call';
  static const _kPauseWhenMuted = 'pause_when_muted';
  static const _kBlockWhenMuted = 'block_play_when_muted';

  SharedPreferences? _prefs;

  Future<void> initialize() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  FocusLevel get level {
    final index = _prefs?.getInt(_kLevel) ?? FocusLevel.duck.index;
    return FocusLevel.values[index.clamp(0, FocusLevel.values.length - 1)];
  }

  Future<void> setLevel(FocusLevel level) async {
    await initialize();
    await _prefs!.setInt(_kLevel, level.index);
    notifyListeners();
  }

  bool get resumeAfterCall => _prefs?.getBool(_kResumeAfterCall) ?? true;
  Future<void> setResumeAfterCall(bool v) => _setBool(_kResumeAfterCall, v);

  bool get pauseWhenMuted => _prefs?.getBool(_kPauseWhenMuted) ?? true;
  Future<void> setPauseWhenMuted(bool v) => _setBool(_kPauseWhenMuted, v);

  bool get blockWhenMuted => _prefs?.getBool(_kBlockWhenMuted) ?? false;
  Future<void> setBlockWhenMuted(bool v) => _setBool(_kBlockWhenMuted, v);

  Future<void> _setBool(String key, bool value) async {
    await initialize();
    await _prefs!.setBool(key, value);
    notifyListeners();
  }
}
