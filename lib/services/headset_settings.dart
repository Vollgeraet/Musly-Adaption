import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Was ein Mehrfachklick auf die Kopfhörertaste auslöst.
enum HeadsetAction {
  nothing('Nichts tun'),
  next('Nächster Titel'),
  previous('Vorheriger Titel');

  final String label;
  const HeadsetAction(this.label);
}

enum HeadsetConnection { bluetooth, wired }

/// 1.30.0: Einstellungen zu Kopfhörern, Bluetooth und Lautsprechern
/// (Vorbild Musicolet).
class HeadsetSettings extends ChangeNotifier {
  static final HeadsetSettings instance = HeadsetSettings._();
  HeadsetSettings._();

  static const _kPause = 'headset_pause_on_disconnect';
  static const _kOnlyIf = 'headset_resume_only_if_disconnected';
  static const _kBluetooth = 'headset_resume_bluetooth';
  static const _kWired = 'headset_resume_wired';
  static const _kPrevent = 'headset_prevent_autoplay';
  static const _kStrict = 'headset_prevent_autoplay_strict';
  static const _kDouble = 'headset_double_press';
  static const _kTriple = 'headset_triple_press';

  SharedPreferences? _prefs;

  Future<void> initialize() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  bool _get(String key, [bool fallback = false]) =>
      _prefs?.getBool(key) ?? fallback;

  Future<void> _set(String key, bool value) async {
    await initialize();
    await _prefs!.setBool(key, value);
    notifyListeners();
  }

  bool get pauseOnDisconnect => _get(_kPause, true);
  Future<void> setPauseOnDisconnect(bool v) => _set(_kPause, v);

  bool get resumeOnlyIfDisconnected => _get(_kOnlyIf);
  Future<void> setResumeOnlyIfDisconnected(bool v) => _set(_kOnlyIf, v);

  bool get resumeOnBluetooth => _get(_kBluetooth);
  Future<void> setResumeOnBluetooth(bool v) => _set(_kBluetooth, v);

  bool get resumeOnWired => _get(_kWired);
  Future<void> setResumeOnWired(bool v) => _set(_kWired, v);

  bool get preventAutoplay => _get(_kPrevent);
  Future<void> setPreventAutoplay(bool v) => _set(_kPrevent, v);

  bool get preventStrict => _get(_kStrict);
  Future<void> setPreventStrict(bool v) => _set(_kStrict, v);

  HeadsetAction get doublePress => _action(_kDouble, HeadsetAction.next);
  Future<void> setDoublePress(HeadsetAction a) => _setAction(_kDouble, a);

  HeadsetAction get triplePress => _action(_kTriple, HeadsetAction.previous);
  Future<void> setTriplePress(HeadsetAction a) => _setAction(_kTriple, a);

  HeadsetAction _action(String key, HeadsetAction fallback) =>
      HeadsetAction.values.asNameMap()[_prefs?.getString(key)] ?? fallback;

  Future<void> _setAction(String key, HeadsetAction action) async {
    await initialize();
    await _prefs!.setString(key, action.name);
    notifyListeners();
  }

  // ---- Ungewollte automatische Wiedergabe ---------------------------------

  /// So lange nach dem Verbinden oder Trennen zählen Play-Befehle nicht.
  static const guardTime = Duration(seconds: 4);

  final Stopwatch _sinceStart = Stopwatch()..start();
  Stopwatch? _sinceDeviceChange;
  bool _appOpened = false;

  /// Musly läuft: Die Oberfläche war offen oder es wurde etwas abgespielt.
  /// Ohne das hat ein Tastendruck oder Gerät Musly im Hintergrund gestartet.
  void markAppOpened() => _appOpened = true;

  /// Musly wurde weggewischt, der Prozess kann aber noch leben.
  void markAppClosed() => _appOpened = false;

  /// Soll ein Play-Befehl von außen gerade ignoriert werden?
  bool get blocksPlay {
    if (!preventAutoplay) return false;
    if (!_appOpened && (preventStrict || _sinceStart.elapsed < guardTime)) {
      return true;
    }
    final since = _sinceDeviceChange;
    return since != null && since.elapsed < guardTime;
  }

  // ---- Geräte -------------------------------------------------------------

  static HeadsetConnection? _connectionOf(AudioDevice device) {
    if (!device.isOutput) return null;
    switch (device.type) {
      case AudioDeviceType.bluetoothA2dp:
      case AudioDeviceType.bluetoothLe:
      case AudioDeviceType.hearingAid:
      // Bluetooth-LE-Kopfhörer kennt das Paket noch nicht und meldet sie als
      // unbekannt.
      case AudioDeviceType.unknown:
        return HeadsetConnection.bluetooth;
      case AudioDeviceType.wiredHeadset:
      case AudioDeviceType.wiredHeadphones:
      case AudioDeviceType.usbAudio:
      case AudioDeviceType.lineAnalog:
      case AudioDeviceType.auxLine:
        return HeadsetConnection.wired;
      default:
        return null;
    }
  }

  /// Wurde ein Kopfhörer oder Lautsprecher getrennt?
  static bool isDisconnect(AudioDevicesChangedEvent event) =>
      event.devicesRemoved.any((d) => _connectionOf(d) != null);

  /// Wertet eine Geräteänderung aus. Rückgabe: wie ein neues Gerät verbunden
  /// wurde, oder null.
  HeadsetConnection? onDevicesChanged(AudioDevicesChangedEvent event) {
    // Direkt nach dem Anmelden meldet Android einmal alle vorhandenen Geräte,
    // erkennbar am eingebauten Lautsprecher.
    if (event.devicesAdded
        .any((d) => d.type == AudioDeviceType.builtInSpeaker)) {
      return null;
    }
    final added =
        event.devicesAdded.map(_connectionOf).whereType<HeadsetConnection>();
    final removed =
        event.devicesRemoved.map(_connectionOf).whereType<HeadsetConnection>();
    if (added.isEmpty && removed.isEmpty) return null;
    _sinceDeviceChange = Stopwatch()..start();
    return added.isEmpty ? null : added.first;
  }

  bool resumesOn(HeadsetConnection connection,
      {required bool pausedByDisconnect}) {
    final enabled = connection == HeadsetConnection.bluetooth
        ? resumeOnBluetooth
        : resumeOnWired;
    return enabled && (pausedByDisconnect || !resumeOnlyIfDisconnected);
  }
}
