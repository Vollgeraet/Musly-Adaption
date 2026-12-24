import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AccentColor {
  red,
  pink,
  orange,
  yellow,
  green,
  blue,
  purple,
  dynamicColor,
}

extension AccentColorExt on AccentColor {
  Color get color {
    switch (this) {
      case AccentColor.red:
        return const Color(0xFFFA243C);
      case AccentColor.pink:
        return const Color(0xFFFC5C65);
      case AccentColor.orange:
        return const Color(0xFFFF9500);
      case AccentColor.yellow:
        return const Color(0xFFFFCC00);
      case AccentColor.green:
        return const Color(0xFF1DB954);
      case AccentColor.blue:
        return const Color(0xFF007AFF);
      case AccentColor.purple:
        return const Color(0xFF8B5CF6);
      case AccentColor.dynamicColor:
        return const Color(0xFF6750A4);
    }
  }

  String get persistKey {
    switch (this) {
      case AccentColor.red:
        return 'red';
      case AccentColor.pink:
        return 'pink';
      case AccentColor.orange:
        return 'orange';
      case AccentColor.yellow:
        return 'yellow';
      case AccentColor.green:
        return 'green';
      case AccentColor.blue:
        return 'blue';
      case AccentColor.purple:
        return 'purple';
      case AccentColor.dynamicColor:
        return 'dynamic';
    }
  }

  bool get isDynamic => this == AccentColor.dynamicColor;

  static AccentColor fromKey(String key) {
    switch (key) {
      case 'pink':
        return AccentColor.pink;
      case 'orange':
        return AccentColor.orange;
      case 'yellow':
        return AccentColor.yellow;
      case 'green':
        return AccentColor.green;
      case 'blue':
        return AccentColor.blue;
      case 'purple':
        return AccentColor.purple;
      case 'dynamic':
        return AccentColor.dynamicColor;
      default:
        return AccentColor.red;
    }
  }
}

class ThemeService extends ChangeNotifier {
  static const String _keyThemeMode = 'app_theme_mode';
  static const String _keyAccentColor = 'app_accent_color';
  static const String _keyLiquidGlass = 'app_liquid_glass';

  ThemeMode _themeMode = ThemeMode.system;
  AccentColor _accentColor = AccentColor.red;
  Color? _customAccent;
  bool _liquidGlass = false;

  ThemeMode get themeMode => _themeMode;
  AccentColor get accentColor => _accentColor;

  /// 1.27.0: Farbe aus der Musicolet-Palette oder dem Farbkreis. Hat Vorrang
  /// vor [accentColor]; null = eine der ursprünglichen Musly-Farben.
  Color? get customAccent => _customAccent;
  Color get accentValue => _customAccent ?? _accentColor.color;
  bool get accentIsDynamic => _customAccent == null && _accentColor.isDynamic;

  /// Akzentfarben aus Musicolet, in derselben Reihenfolge.
  static const List<Color> accentPalette = [
    Color(0xFF65FFA0),
    Color(0xFFFF5252),
    Color(0xFFD50000),
    Color(0xFFFF4081),
    Color(0xFFC51162),
    Color(0xFFE040FB),
    Color(0xFFAA00FF),
    Color(0xFF7C4DFF),
    Color(0xFF6200EA),
    Color(0xFF536DFE),
    Color(0xFF304FFE),
    Color(0xFF448AFF),
    Color(0xFF2962FF),
    Color(0xFF40C4FF),
    Color(0xFF18FFFF),
    Color(0xFF64FFDA),
    Color(0xFF76FF03),
    Color(0xFFAEEA00),
    Color(0xFFFFFF00),
    Color(0xFFFFD740),
    Color(0xFFFF8C40),
    Color(0xFFFF6D00),
    Color(0xFFFF5D2A),
    Color(0xFFDD2C00),
  ];

  /// '#RRGGBB'
  static String accentToKey(Color color) =>
      '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static Color? accentFromKey(String key) {
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(key)) return null;
    return Color(0xFF000000 | int.parse(key.substring(1), radix: 16));
  }

  bool get liquidGlass => _liquidGlass;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();

    final modeKey = prefs.getString(_keyThemeMode) ?? 'system';
    _themeMode = _themeModeFromKey(modeKey);

    final colorKey = prefs.getString(_keyAccentColor) ?? 'red';
    _customAccent = accentFromKey(colorKey);
    _accentColor = AccentColorExt.fromKey(colorKey);

    _liquidGlass = prefs.getBool(_keyLiquidGlass) ?? false;
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyThemeMode, _themeModeToKey(mode));
  }

  Future<void> setAccentColor(AccentColor color) async {
    _accentColor = color;
    _customAccent = null;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAccentColor, color.persistKey);
  }

  Future<void> setCustomAccent(Color color) async {
    _customAccent = color;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAccentColor, accentToKey(color));
  }

  Future<void> setLiquidGlass(bool enabled) async {
    _liquidGlass = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyLiquidGlass, enabled);
  }

  static ThemeMode _themeModeFromKey(String key) {
    switch (key) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  static String _themeModeToKey(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      default:
        return 'system';
    }
  }
}
