import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1.32.0: Wer die Musikdateien entpackt: Android selbst oder der eigene
/// Decoder in packages/just_audio (FFmpeg).
class DecoderService extends ChangeNotifier {
  static final DecoderService instance = DecoderService._();
  DecoderService._();

  /// Dateitypen des Musly-Decoders.
  static const muslyFormats = [
    'aac', 'ac3', 'aif', 'aifc', 'aiff', 'alac', 'amr', 'ape', 'au', 'awb', //
    'caf', 'dff', 'dsf', 'dts', 'ec3', 'flac', 'gsm', 'm4a', 'm4b', 'mka',
    'mlp', 'mp1', 'mp2', 'mp3', 'mp4', 'mpc', 'oga', 'ogg', 'opus', 'ra',
    'tak', 'thd', 'tta', 'voc', 'w64', 'wav', 'weba', 'webm', 'wma', 'wv',
  ];

  // Kanal des Pakets just_audio, dort liegt auch der Decoder.
  static const _channel = MethodChannel('com.ryanheise.just_audio.methods');
  static const _kMusly = 'decoder_musly';

  bool _musly = false;
  bool _available = false;
  List<String> _systemFormats = const [];

  /// Der Musly-Decoder ist gewählt.
  bool get musly => _musly && _available;

  /// Er liegt der App für dieses Gerät bei.
  bool get available => _available;

  /// Dateitypen, die Android auf diesem Gerät selbst abspielt.
  List<String> get systemFormats => _systemFormats;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _musly = prefs.getBool(_kMusly) ?? false;
    await _apply();
  }

  /// Gilt für Titel, die danach geladen werden.
  Future<void> setMusly(bool value) async {
    _musly = value;
    await _apply();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kMusly, value);
  }

  Future<void> _apply() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final state = await _channel.invokeMapMethod<String, Object?>(
        'muslyDecoder',
        {'enabled': _musly},
      );
      _available = state?['available'] == true;
      _systemFormats =
          (state?['systemFormats'] as List?)?.cast<String>() ?? const [];
    } catch (e) {
      debugPrint('[Decoder] $e');
    }
    notifyListeners();
  }
}
