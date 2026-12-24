import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Wer bei bitgenauer Ausgabe die Lautstärke regelt.
enum DacVolume { software, hardware, none }

/// 1.26.0: Bitgenaue Audiowiedergabe über einen USB-DAC. Hält die
/// Einstellungen und den Zustand; die Ausgabe selbst steckt im Player
/// (packages/just_audio) und braucht Android 14.
class UsbDacService extends ChangeNotifier {
  static final UsbDacService instance = UsbDacService._();
  UsbDacService._();

  static const _channel = MethodChannel('com.devid.musly/usb_dac');
  static const _kEnabled = 'usb_dac_enabled';
  static const _kNoProcessing = 'usb_dac_no_processing';
  static const _kVolume = 'usb_dac_volume';
  static const _kBits = 'usb_dac_bits';

  bool _enabled = false;
  bool get enabled => _enabled;

  /// Auch den eigenen Equalizer abschalten.
  bool _noProcessing = false;
  bool get noProcessing => _noProcessing;

  DacVolume _volume = DacVolume.software;
  DacVolume get volume => _volume;

  /// 0 = automatisch.
  int _bits = 0;
  int get bits => _bits;

  // Zustand von der Android-Seite.
  bool _supported = false;
  String? _device;
  bool _bitPerfect = false;
  bool _routed = false;
  bool _direct = false;
  bool _failed = false;
  int _sampleRate = 0;
  int _outputBits = 0;

  String? get device => _device;

  /// Die laufende Wiedergabe geht gerade bitgenau an den DAC.
  bool get direct => _direct;

  bool _attached = false;

  /// Beschreibt den Zustand für die Einstellungsseite.
  String get status {
    if (!_supported) return 'Dafür ist Android 14 oder neuer nötig.';
    final name = _device;
    if (name == null) return 'Es wurde kein USB-DAC-Gerät gefunden.';
    if (!_bitPerfect) {
      return '$name\nDieses Handy bietet dafür keine bitgenaue Ausgabe an.';
    }
    if (!_enabled) return '$name\nBereit.';
    if (!_routed) return '$name\nDie Musik läuft gerade über ein anderes Gerät.';
    if (_direct) {
      final khz = _sampleRate / 1000;
      final rate = khz == khz.roundToDouble()
          ? '${khz.round()}'
          : '$khz'.replaceAll('.', ',');
      return '$name\nBitgenaue Ausgabe: $rate kHz, $_outputBits Bit';
    }
    if (_failed) return '$name\nDas Handy hat die bitgenaue Ausgabe abgelehnt.';
    return '$name\nBereit, startet mit der Wiedergabe.';
  }

  /// Einmal beim Start mit dem Haupt-Player aufrufen.
  Future<void> attach(AudioPlayer player) async {
    if (_attached) return;
    _attached = true;
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_kEnabled) ?? false;
    _noProcessing = prefs.getBool(_kNoProcessing) ?? false;
    _volume = DacVolume.values[(prefs.getInt(_kVolume) ?? 0).clamp(0, 2)];
    _bits = prefs.getInt(_kBits) ?? 0;
    notifyListeners();
    if (kIsWeb || !Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'stateChanged') _onState(call.arguments);
    });
    await _call('setMainPlayer', {'id': player.platformId});
    await _configure();
  }

  Future<void> _call(String method, [Object? args]) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      _onState(await _channel.invokeMethod<Object?>(method, args));
    } catch (e) {
      debugPrint('[UsbDac] $method: $e');
    }
  }

  Future<void> _configure() => _call('configure', {
        'enabled': _enabled,
        'noProcessing': _noProcessing,
        'volume': _volume.index,
        'bits': _bits,
      });

  void _onState(Object? data) {
    if (data is! Map) return;
    _supported = data['android'] == true;
    _device = data['device'] as String?;
    _bitPerfect = data['bitPerfect'] == true;
    _routed = data['routed'] == true;
    _direct = data['direct'] == true;
    _failed = data['failed'] == true;
    _sampleRate = data['sampleRate'] as int? ?? 0;
    _outputBits = data['bits'] as int? ?? 0;
    notifyListeners();
  }

  /// Sucht den DAC neu.
  Future<void> refresh() => _call('refresh');

  Future<void> _changed(Future<void> Function(SharedPreferences p) save) async {
    notifyListeners();
    await _configure();
    await save(await SharedPreferences.getInstance());
  }

  Future<void> setEnabled(bool v) {
    _enabled = v;
    return _changed((p) => p.setBool(_kEnabled, v));
  }

  Future<void> setNoProcessing(bool v) {
    _noProcessing = v;
    return _changed((p) => p.setBool(_kNoProcessing, v));
  }

  Future<void> setVolume(DacVolume v) {
    _volume = v;
    return _changed((p) => p.setInt(_kVolume, v.index));
  }

  Future<void> setBits(int v) {
    _bits = v;
    return _changed((p) => p.setInt(_kBits, v));
  }
}
