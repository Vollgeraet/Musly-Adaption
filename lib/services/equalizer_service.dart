import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Vorverstärkung im Rad-Tab.
enum EqPreamp { headroom, off, boost }

/// Größter Ausschlag eines Schiebereglers in dB (nach oben und unten).
const double kEqMaxGain = 12;
const double kEqMaxHeadroom = 12;
const double kEqMaxBoost = 10;

/// Mittenfrequenzen je Auswahl unter "Anzahl der Frequenzbänder".
const Map<String, List<double>> kEqBands = {
  '3': [100, 1000, 10000],
  '5': [62.5, 250, 1000, 4000, 16000],
  '5 (old)': [60, 230, 910, 3600, 14000],
  '10': [31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000],
  '15': [
    25, 40, 63, 100, 160, 250, 400, 630, 1000, 1600, 2500, 4000, 6300, //
    10000, 16000
  ],
  '31': [
    20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, //
    630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, //
    10000, 12500, 16000, 20000
  ],
};

const String kEqCustomPreset = 'Individuell';

/// Voreinstellungen, angegeben für die zehn Bänder von [kEqBands]['10'];
/// für andere Bandzahlen wird dazwischen umgerechnet.
const Map<String, List<double>> kEqPresets = {
  'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Bass': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  'Mids': [0, 0, 1, 3, 4, 4, 3, 1, 0, 0],
  'Treble': [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
  'Bass and Treble': [6, 5, 3, 1, 0, 0, 1, 3, 5, 6],
  'Full Bass': [10, 9, 8, 5, 2, 0, 0, 0, 0, 0],
  'Full Mids': [0, 0, 2, 6, 8, 8, 6, 2, 0, 0],
  'Full Treble': [0, 0, 0, 0, 0, 2, 5, 8, 9, 10],
  'Reduced Bass': [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0],
  'Reduced Mids': [0, 0, -1, -3, -4, -4, -3, -1, 0, 0],
  'Reduced Treble': [0, 0, 0, 0, 0, -1, -2, -4, -5, -6],
  'No Bass': [-12, -12, -10, -5, 0, 0, 0, 0, 0, 0],
  'No Mids': [0, 0, -4, -10, -12, -12, -10, -4, 0, 0],
  'No Treble': [0, 0, 0, 0, 0, -4, -9, -12, -12, -12],
  'Classic': [4, 3, 2, 1, -1, -1, 0, 2, 3, 4],
  'Dance': [5, 6, 4, 0, 1, 3, 4, 3, 2, 0],
  'Live': [-3, 0, 2, 3, 3, 3, 2, 1, 1, 1],
  'Speaker': [-4, -1, 2, 4, 3, 1, 1, 2, 2, 0],
  'Pop': [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2],
  'Rock': [5, 4, 2, -1, -2, 0, 2, 3, 4, 4],
  'Soft': [2, 1, 0, -1, -1, 0, -1, -2, -3, -4],
  'Techno': [5, 5, 3, 0, -3, -2, 0, 3, 5, 5],
};

/// Verstärkung bei [f] Hz aus Stützpunkten, linear über der Tonhöhe
/// (log. Frequenz); außerhalb gilt der jeweils äußerste Wert.
double eqSample(List<double> freqs, List<double> gains, double f) {
  if (f <= freqs.first) return gains.first;
  if (f >= freqs.last) return gains.last;
  var i = 1;
  while (freqs[i] < f) {
    i++;
  }
  final t = math.log(f / freqs[i - 1]) / math.log(freqs[i] / freqs[i - 1]);
  return gains[i - 1] + (gains[i] - gains[i - 1]) * t;
}

/// Einstellungen für ein Ausgabegerät.
class EqProfile {
  bool enabled = false;
  String bandMode = '10';
  String preset = 'Flat';

  /// Eigene Kurve ("Individuell") samt der Bandzahl, für die sie gilt. So
  /// geht beim Umschalten der Bandzahl hin und zurück nichts verloren.
  String customMode = '10';
  List<double> customGains = List.filled(10, 0);

  double bass = 0; // 0..1
  double surround = 0; // 0..1
  EqPreamp preamp = EqPreamp.off;
  double headroomDb = 6; // wirkt als -6 dB
  double boostDb = 2;
  double balance = 0; // -100 (nur links) .. 100 (nur rechts)

  EqProfile();

  List<double> get freqs => kEqBands[bandMode]!;

  /// Angezeigte Werte der Schieberegler.
  List<double> get gains {
    final custom = preset == kEqCustomPreset;
    if (custom && customMode == bandMode) return customGains;
    final srcFreqs = kEqBands[custom ? customMode : '10']!;
    final src = custom ? customGains : kEqPresets[preset]!;
    return [for (final f in freqs) eqSample(srcFreqs, src, f)];
  }

  void setGain(int band, double value) {
    final g = List<double>.of(gains);
    g[band] = value.clamp(-kEqMaxGain, kEqMaxGain).toDouble();
    customGains = g;
    customMode = bandMode;
    preset = kEqCustomPreset;
  }

  double get preampDb => switch (preamp) {
        EqPreamp.headroom => -headroomDb,
        EqPreamp.off => 0,
        EqPreamp.boost => boostDb,
      };

  double get leftPercent => balance > 0 ? 100 - balance : 100;
  double get rightPercent => balance < 0 ? 100 + balance : 100;

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'bandMode': bandMode,
        'preset': preset,
        'customMode': customMode,
        'customGains': customGains,
        'bass': bass,
        'surround': surround,
        'preamp': preamp.name,
        'headroomDb': headroomDb,
        'boostDb': boostDb,
        'balance': balance,
      };

  factory EqProfile.fromJson(Map<String, dynamic> j) {
    final p = EqProfile();
    double num_(String k, double fallback, double min, double max) {
      final v = j[k];
      return v is num ? v.toDouble().clamp(min, max).toDouble() : fallback;
    }

    p.enabled = j['enabled'] == true;
    if (kEqBands.containsKey(j['bandMode'])) p.bandMode = j['bandMode'];
    if (kEqPresets.containsKey(j['preset']) ||
        j['preset'] == kEqCustomPreset) {
      p.preset = j['preset'];
    }
    final gains = j['customGains'];
    final mode = j['customMode'];
    if (gains is List && kEqBands[mode]?.length == gains.length) {
      p.customMode = mode;
      p.customGains = [
        for (final g in gains)
          g is num
              ? g.toDouble().clamp(-kEqMaxGain, kEqMaxGain).toDouble()
              : 0.0
      ];
    }
    p.bass = num_('bass', 0, 0, 1);
    p.surround = num_('surround', 0, 0, 1);
    p.preamp = EqPreamp.values
        .firstWhere((e) => e.name == j['preamp'], orElse: () => EqPreamp.off);
    p.headroomDb = num_('headroomDb', 6, 0, kEqMaxHeadroom);
    p.boostDb = num_('boostDb', 2, 0, kEqMaxBoost);
    p.balance = num_('balance', 0, -100, 100);
    return p;
  }
}

/// 1.24.0: Equalizer mit eigenen Einstellungen je Ausgabegerät. Berechnet
/// die Kurve und schickt sie an den Android-Teil (EqualizerPlugin.kt).
class EqualizerService extends ChangeNotifier {
  static final EqualizerService instance = EqualizerService._();
  EqualizerService._();

  static const _channel = MethodChannel('com.devid.musly/equalizer');
  static const _prefKey = 'equalizer_profiles_v1';

  static const speaker = 'speaker';
  static const headphones = 'headphones';
  static const headset = 'headset';
  static const usb = 'usb';
  static const _btPrefix = 'bt:';

  static bool isBluetooth(String key) => key.startsWith(_btPrefix);
  static String bluetoothName(String key) => key.substring(_btPrefix.length);

  final Map<String, EqProfile> _profiles = {};
  final Set<String> _bluetooth = {};

  /// Gerät, über das die Musik gerade läuft.
  String _activeKey = speaker;
  String get activeKey => _activeKey;

  int _session = 0;
  bool _attached = false;
  bool _loaded = false;

  /// Warum der Equalizer nicht wirkt; null = alles in Ordnung.
  String? _problem;
  String? get problem => _problem;
  bool _dspFailed = false;

  bool _surroundAvailable = true;
  bool get surroundAvailable => _surroundAvailable;

  /// 1.24.1: Mono-Schalter der Android-Bedienungshilfen; null = nicht
  /// lesbar. Er gilt für das ganze Handy, nicht je Gerät.
  bool? _systemMono;
  bool? get systemMono => _systemMono;

  Timer? _applyTimer;
  bool _applyPending = false;
  Timer? _saveTimer;

  List<String> get deviceKeys {
    final bt = _bluetooth.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [speaker, headphones, headset, ...bt, usb];
  }

  EqProfile profile(String key) => _profiles[key] ?? EqProfile();

  /// Ändert das Profil eines Geräts, speichert und wendet es an, falls es
  /// das gerade benutzte Gerät ist.
  void edit(String key, void Function(EqProfile p) change) {
    change(_profiles.putIfAbsent(key, EqProfile.new));
    notifyListeners();
    _scheduleSave();
    if (key == _activeKey) _scheduleApply();
  }

  /// Entfernt ein Bluetooth-Gerät aus der Liste, samt seinen Einstellungen.
  /// Das gerade benutzte Gerät bleibt stehen und wird nur zurückgesetzt.
  void removeDevice(String key) {
    _profiles.remove(key);
    if (key != _activeKey) _bluetooth.remove(key);
    notifyListeners();
    _scheduleSave();
    if (key == _activeKey) _scheduleApply();
  }

  /// Einmal beim Start mit dem Haupt-Player aufrufen.
  Future<void> attach(AudioPlayer player) async {
    if (_attached) return;
    _attached = true;
    await _load();

    if (kIsWeb || !Platform.isAndroid) {
      _problem = 'Der Equalizer wirkt nur auf Android.';
      notifyListeners();
      return;
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'routeChanged') _onRoute(call.arguments);
      if (call.method == 'monoChanged') _setMono(call.arguments as bool?);
      // 1.26.0: Ausgabe gewechselt (USB-DAC bitgenau an oder aus).
      if (call.method == 'reapply') _scheduleApply();
    });
    try {
      final ok = await _channel.invokeMethod<bool>('supported') ?? false;
      if (!ok) _problem = 'Der Equalizer braucht Android 9 oder neuer.';
    } on MissingPluginException {
      _problem = 'Der Android-Teil des Equalizers fehlt in dieser App.';
    } catch (e) {
      debugPrint('[Equalizer] supported: $e');
    }
    if (_problem != null) {
      notifyListeners();
      return;
    }

    await refreshRoute();
    player.androidAudioSessionIdStream.listen((id) {
      _session = id ?? 0;
      _scheduleApply();
    });
    // Beim Start der Wiedergabe steht das Ausgabegerät sicher fest.
    player.playingStream.distinct().listen((playing) {
      if (playing) refreshRoute();
    });
  }

  Future<void> refreshRoute() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      _onRoute(await _channel.invokeMethod<Object?>('route'));
    } catch (e) {
      debugPrint('[Equalizer] route: $e');
    }
  }

  Future<void> refreshMono() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      _setMono(await _channel.invokeMethod<bool>('mono'));
    } catch (e) {
      debugPrint('[Equalizer] mono: $e');
    }
  }

  void _setMono(bool? mono) {
    if (mono == _systemMono) return;
    _systemMono = mono;
    notifyListeners();
  }

  /// Öffnet die Bedienungshilfen; false = ging nicht.
  Future<bool> openMonoSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openMonoSettings') ?? false;
    } catch (e) {
      debugPrint('[Equalizer] openMonoSettings: $e');
      return false;
    }
  }

  static String? _keyOf(Object? device) {
    if (device is! Map) return null;
    final kind = device['kind'];
    if (kind == 'bluetooth') {
      final name = '${device['name'] ?? ''}'.trim();
      return '$_btPrefix${name.isEmpty ? 'Bluetooth' : name}';
    }
    return kind is String ? kind : null;
  }

  void _onRoute(Object? data) {
    if (data is! Map) return;
    var changed = false;
    final connected = data['connected'];
    final active = _keyOf(data['active']);
    for (final key in [
      if (connected is List) ...connected.map(_keyOf),
      active,
    ]) {
      if (key != null && isBluetooth(key) && _bluetooth.add(key)) {
        changed = true;
      }
    }
    if (changed) _scheduleSave();
    if (active != null && active != _activeKey) {
      _activeKey = active;
      changed = true;
      _scheduleApply();
    }
    if (changed) notifyListeners();
  }

  // ── Anwenden ────────────────────────────────────────────────────────────
  static const int _nativeBands = 64;

  /// Mitten der 64 festen Bänder im Android-Teil (20 Hz bis 20 kHz).
  static final List<double> _centers = [
    for (var i = 0; i < _nativeBands; i++)
      20 * math.pow(1000, i / (_nativeBands - 1)).toDouble()
  ];

  /// Obergrenzen dieser Bänder.
  static final Float64List _cutoffs = Float64List.fromList([
    for (var i = 0; i < _nativeBands - 1; i++)
      math.sqrt(_centers[i] * _centers[i + 1]),
    22000,
  ]);

  /// Bassverstärkung: bis +12 dB, unter etwa 120 Hz.
  static double _bassGain(double amount, double f) =>
      12 * amount / (1 + math.pow(f / 120, 4));

  static double _percentToDb(double percent) => percent <= 0
      ? -100
      : math.max(-100, 20 * math.log(percent / 100) / math.ln10);

  /// Beim Ziehen höchstens alle 60 ms, der letzte Stand kommt immer an.
  void _scheduleApply() {
    if (_applyTimer != null) {
      _applyPending = true;
      return;
    }
    _apply();
    _applyTimer = Timer(const Duration(milliseconds: 60), () {
      _applyTimer = null;
      if (_applyPending) {
        _applyPending = false;
        _scheduleApply();
      }
    });
  }

  Future<void> _apply() async {
    if (_session == 0 || (_problem != null && !_dspFailed)) return;
    final p = profile(_activeKey);
    final on = p.enabled;
    final freqs = p.freqs;
    final gains = p.gains;
    final curve = Float64List.fromList([
      for (final f in _centers)
        on ? eqSample(freqs, gains, f) + _bassGain(p.bass, f) : 0.0
    ]);
    final pre = on ? p.preampDb : 0.0;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('apply', {
        'session': _session,
        // Balance wirkt auch bei ausgeschaltetem Equalizer.
        'dsp': on || p.balance != 0,
        'cutoffs': _cutoffs,
        'gains': curve,
        'left': pre + _percentToDb(p.leftPercent),
        'right': pre + _percentToDb(p.rightPercent),
        // Begrenzer nur, wenn etwas lauter wird als das Original.
        'limiter': on && curve.reduce(math.max) + pre > 0.01,
        'surround': on ? (p.surround * 1000).round() : 0,
      });
      final failed = res?['dsp'] == false;
      final surround = res?['surround'] != false;
      if (failed != _dspFailed || surround != _surroundAvailable) {
        _dspFailed = failed;
        _surroundAvailable = surround;
        _problem = failed ? 'Das Handy hat den Equalizer abgelehnt.' : null;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[Equalizer] apply: $e');
    }
  }

  // ── Speichern ───────────────────────────────────────────────────────────
  Future<void> _load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        (j['profiles'] as Map<String, dynamic>? ?? {}).forEach((key, value) {
          _profiles[key] = EqProfile.fromJson(value as Map<String, dynamic>);
        });
        _bluetooth.addAll((j['bluetooth'] as List? ?? []).cast<String>());
      }
    } catch (e) {
      debugPrint('[Equalizer] load: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefKey,
        jsonEncode({
          'profiles': {
            for (final e in _profiles.entries) e.key: e.value.toJson()
          },
          'bluetooth': _bluetooth.toList(),
        }),
      );
    } catch (e) {
      debugPrint('[Equalizer] save: $e');
    }
  }
}
