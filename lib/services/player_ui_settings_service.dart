import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class PlayerUiSettingsService {
  static const String _keyShowVolumeSlider = 'player_show_volume_slider';
  static const String _keyShowStarRatings = 'player_show_star_ratings';
  static const String _keyShowMiniPlayerHeart = 'mini_player_show_heart';
  static const String _keyShowMiniPlayerRepeat = 'mini_player_show_repeat';
  static const String _keyShowMiniPlayerShuffle = 'mini_player_show_shuffle';
  static const String _keyAlbumArtCornerRadius = 'artwork_corner_radius';
  static const String _keyArtworkShape = 'artwork_shape';
  static const String _keyArtworkShadow = 'artwork_shadow';
  static const String _keyArtworkShadowColor = 'artwork_shadow_color';
  static const String _keyLiveSearch = 'search_live_search';
  static const String _keyLyricsBlurUnfocused = 'lyrics_blur_unfocused';
  static const String _keyLyricsAlignment = 'lyrics_alignment';
  static const String _keyLyricsTextSize = 'lyrics_text_size'; // 0 klein, 1 mittel, 2 groß
  static const String _keyLyricsSerif = 'lyrics_serif';
  static const String _keyLyricsGlowEffect = 'lyrics_glow_effect';
  static const String _keyShowLiveLyricUnderArtwork =
      'player_show_live_lyric_under_artwork';
  static const String _keyShowListSearchBar = 'list_show_search_bar';

  static final PlayerUiSettingsService _instance =
      PlayerUiSettingsService._internal();
  factory PlayerUiSettingsService() => _instance;
  PlayerUiSettingsService._internal();

  SharedPreferences? _prefs;

  final ValueNotifier<bool> showVolumeSliderNotifier = ValueNotifier(true);
  final ValueNotifier<bool> showStarRatingsNotifier = ValueNotifier(false);
  final ValueNotifier<bool> showMiniPlayerHeartNotifier = ValueNotifier(false);
  final ValueNotifier<bool> showMiniPlayerRepeatNotifier = ValueNotifier(false);
  final ValueNotifier<bool> showMiniPlayerShuffleNotifier =
      ValueNotifier(false);
  final ValueNotifier<bool> liveSearchNotifier = ValueNotifier(true);
  final ValueNotifier<double> albumArtCornerRadiusNotifier = ValueNotifier(8.0);

  final ValueNotifier<String> artworkShapeNotifier = ValueNotifier('rounded');

  final ValueNotifier<String> artworkShadowNotifier = ValueNotifier('soft');

  final ValueNotifier<String> artworkShadowColorNotifier = ValueNotifier(
    'black',
  );
  final ValueNotifier<bool> lyricsBlurUnfocusedNotifier = ValueNotifier(false);
  final ValueNotifier<String> lyricsAlignmentNotifier = ValueNotifier('left');
  final ValueNotifier<bool> lyricsGlowEffectNotifier = ValueNotifier(true);
  final ValueNotifier<bool> showLiveLyricUnderArtworkNotifier =
      ValueNotifier(false);
  final ValueNotifier<bool> showListSearchBarNotifier = ValueNotifier(true);

  // ---- v146: Einstellungen "Aktuelle Wiedergabe" ----------------------------
  /// Verbleibende statt gespielter Zeit links der Fortschrittsleiste.
  final ValueNotifier<bool> npRemainingTime = ValueNotifier(false);
  /// Hochwischen = nächster, Runterwischen = vorheriger Titel (auf dem Cover).
  final ValueNotifier<bool> npSwipeSkip = ValueNotifier(false);
  /// Unscharfer Hintergrund: 0 = grau, 1..3 = Cover unterschiedlich stark
  /// weichgezeichnet.
  final ValueNotifier<int> npBlurLevel = ValueNotifier(3);
  final ValueNotifier<bool> npKeepOnPlayer = ValueNotifier(false);
  final ValueNotifier<bool> npKeepOnLyrics = ValueNotifier(false);
  /// Tippen aufs Cover: none | lyrics | cover | playpause
  final ValueNotifier<String> npCoverTap = ValueNotifier('lyrics');
  final ValueNotifier<bool> npShowArtist = ValueNotifier(true);
  final ValueNotifier<bool> npShowAlbum = ValueNotifier(true);
  final ValueNotifier<bool> npInfoIcons = ValueNotifier(false);
  final ValueNotifier<bool> npCenterInfo = ValueNotifier(true);
  final ValueNotifier<bool> npMarquee = ValueNotifier(true);
  /// Tasten für schnellen Vor-/Rücklauf: off | long | always
  final ValueNotifier<String> npFastSeek = ValueNotifier('long');

  // Laufzeit-Zustand (nicht gespeichert) für "Display nicht abschalten".
  final ValueNotifier<bool> nowPlayingVisible = ValueNotifier(false);
  final ValueNotifier<bool> lyricsVisible = ValueNotifier(false);

  late final Map<ValueNotifier, (String, Object)> _npKeys = {
    npRemainingTime: ('np_remaining_time', false),
    npSwipeSkip: ('np_swipe_skip', false),
    npBlurLevel: ('np_blur_level', 3),
    npKeepOnPlayer: ('np_keep_on_player', false),
    npKeepOnLyrics: ('np_keep_on_lyrics', false),
    npCoverTap: ('np_cover_tap', 'lyrics'),
    npShowArtist: ('np_show_artist', true),
    npShowAlbum: ('np_show_album', true),
    npInfoIcons: ('np_info_icons', false),
    npCenterInfo: ('np_center_info', true),
    npMarquee: ('np_marquee', true),
    npFastSeek: ('np_fast_seek', 'long'),
  };
  bool _npLoaded = false;
  bool _wakeOn = false;

  void _loadNp() {
    final p = _prefs;
    if (p == null) return;
    for (final e in _npKeys.entries) {
      final key = e.value.$1;
      final def = e.value.$2;
      if (def is bool) {
        (e.key as ValueNotifier<bool>).value = p.getBool(key) ?? def;
      } else if (def is int) {
        (e.key as ValueNotifier<int>).value = p.getInt(key) ?? def;
      } else if (def is String) {
        (e.key as ValueNotifier<String>).value = p.getString(key) ?? def;
      }
    }
    if (!_npLoaded) {
      _npLoaded = true;
      for (final n in [
        npKeepOnPlayer,
        npKeepOnLyrics,
        nowPlayingVisible,
        lyricsVisible,
      ]) {
        n.addListener(_updateWakelock);
      }
    }
  }

  /// Speichert einen Wert der "Aktuelle Wiedergabe"-Einstellungen.
  Future<void> setNp<T>(ValueNotifier<T> n, T value) async {
    _prefs ??= await SharedPreferences.getInstance();
    final key = _npKeys[n]?.$1;
    if (key != null) {
      if (value is bool) {
        await _prefs!.setBool(key, value);
      } else if (value is int) {
        await _prefs!.setInt(key, value);
      } else if (value is String) {
        await _prefs!.setString(key, value);
      }
    }
    n.value = value;
  }

  /// Auf Standard zurücksetzen.
  Future<void> resetNp<T>(ValueNotifier<T> n) async {
    final def = _npKeys[n]?.$2;
    if (def is T) await setNp<T>(n, def as T);
  }

  void _updateWakelock() {
    final want = (npKeepOnPlayer.value && nowPlayingVisible.value) ||
        (npKeepOnLyrics.value && lyricsVisible.value && nowPlayingVisible.value);
    if (want == _wakeOn) return;
    _wakeOn = want;
    try {
      want ? WakelockPlus.enable() : WakelockPlus.disable();
    } catch (_) {}
  }

  // ---- v127: zuletzt geöffneter Tab --------------------------------------
  // 0 = Alle Titel, 1 = Player, 2 = Bibliothek. Gemerkt wird er zusammen mit
  // dem Startzeitpunkt des Geräts: Nach einem Neustart des Geräts (oder wenn
  // nichts gespeichert ist, z. B. nach dem Löschen der App-Daten) öffnet die
  // App die Bibliothek.
  static const String _keyLastTab = 'last_open_tab';
  static const String _keyLastTabBoot = 'last_open_tab_boot';
  static const int defaultStartTab = 2;
  int startTab = defaultStartTab;

  /// Startzeitpunkt des Geräts in ms (aus /proc/uptime), sonst null.
  static int? _bootTimeMs() {
    try {
      final up = File('/proc/uptime').readAsStringSync().split(' ').first;
      final secs = double.parse(up);
      return DateTime.now().millisecondsSinceEpoch - (secs * 1000).round();
    } catch (_) {
      return null;
    }
  }

  void _loadStartTab() {
    final tab = _prefs?.getInt(_keyLastTab);
    if (tab == null || tab < 0 || tab > 2) {
      startTab = defaultStartTab;
      return;
    }
    final savedBoot = _prefs?.getInt(_keyLastTabBoot);
    final boot = _bootTimeMs();
    if (savedBoot != null && boot != null &&
        (savedBoot - boot).abs() > 60000) {
      // Gerät wurde seitdem neu gestartet.
      startTab = defaultStartTab;
      return;
    }
    startTab = tab;
  }

  void saveLastTab(int tab) {
    if (tab < 0 || tab > 2) return;
    _prefs?.setInt(_keyLastTab, tab);
    final boot = _bootTimeMs();
    if (boot != null) _prefs?.setInt(_keyLastTabBoot, boot);
  }

  Future<void> initialize() async {
    _prefs ??= await SharedPreferences.getInstance();
    _loadStartTab();
    showVolumeSliderNotifier.value = getShowVolumeSlider();
    showStarRatingsNotifier.value = getShowStarRatings();
    showMiniPlayerHeartNotifier.value = getShowMiniPlayerHeart();
    showMiniPlayerRepeatNotifier.value = getShowMiniPlayerRepeat();
    showMiniPlayerShuffleNotifier.value = getShowMiniPlayerShuffle();
    albumArtCornerRadiusNotifier.value = getAlbumArtCornerRadius();
    artworkShapeNotifier.value = getArtworkShape();
    artworkShadowNotifier.value = getArtworkShadow();
    artworkShadowColorNotifier.value = getArtworkShadowColor();
    liveSearchNotifier.value = getLiveSearch();
    lyricsBlurUnfocusedNotifier.value = getLyricsBlurUnfocused();
    lyricsAlignmentNotifier.value = getLyricsAlignment();
    lyricsGlowEffectNotifier.value = getLyricsGlowEffect();
    showLiveLyricUnderArtworkNotifier.value = getShowLiveLyricUnderArtwork();
    showListSearchBarNotifier.value = getShowListSearchBar();
    _loadNp(); // v146
  }

  Future<void> setShowListSearchBar(bool show) async {
    await initialize();
    await _prefs!.setBool(_keyShowListSearchBar, show);
    showListSearchBarNotifier.value = show;
  }

  bool getShowListSearchBar() {
    return _prefs?.getBool(_keyShowListSearchBar) ?? true;
  }

  Future<void> setShowLiveLyricUnderArtwork(bool show) async {
    await initialize();
    await _prefs!.setBool(_keyShowLiveLyricUnderArtwork, show);
    showLiveLyricUnderArtworkNotifier.value = show;
  }

  bool getShowLiveLyricUnderArtwork() {
    return _prefs?.getBool(_keyShowLiveLyricUnderArtwork) ?? false;
  }

  Future<void> setShowVolumeSlider(bool show) async {
    await initialize();
    await _prefs!.setBool(_keyShowVolumeSlider, show);
    showVolumeSliderNotifier.value = show;
  }

  bool getShowVolumeSlider() {
    return _prefs?.getBool(_keyShowVolumeSlider) ?? true;
  }

  Future<void> setShowStarRatings(bool show) async {
    await initialize();
    await _prefs!.setBool(_keyShowStarRatings, show);
    showStarRatingsNotifier.value = show;
  }

  bool getShowStarRatings() {
    return _prefs?.getBool(_keyShowStarRatings) ?? false;
  }

  Future<void> setShowMiniPlayerHeart(bool show) async {
    await initialize();
    await _prefs!.setBool(_keyShowMiniPlayerHeart, show);
    showMiniPlayerHeartNotifier.value = show;
  }

  bool getShowMiniPlayerHeart() {
    return _prefs?.getBool(_keyShowMiniPlayerHeart) ?? false;
  }

  Future<void> setShowMiniPlayerRepeat(bool show) async {
    await initialize();
    await _prefs!.setBool(_keyShowMiniPlayerRepeat, show);
    showMiniPlayerRepeatNotifier.value = show;
  }

  bool getShowMiniPlayerRepeat() {
    return _prefs?.getBool(_keyShowMiniPlayerRepeat) ?? false;
  }

  Future<void> setShowMiniPlayerShuffle(bool show) async {
    await initialize();
    await _prefs!.setBool(_keyShowMiniPlayerShuffle, show);
    showMiniPlayerShuffleNotifier.value = show;
  }

  bool getShowMiniPlayerShuffle() {
    return _prefs?.getBool(_keyShowMiniPlayerShuffle) ?? false;
  }

  Future<void> setAlbumArtCornerRadius(double radius) async {
    await initialize();
    await _prefs!.setDouble(_keyAlbumArtCornerRadius, radius);
    albumArtCornerRadiusNotifier.value = radius;
  }

  double getAlbumArtCornerRadius() {
    return _prefs?.getDouble(_keyAlbumArtCornerRadius) ?? 8.0;
  }

  Future<void> setArtworkShape(String shape) async {
    await initialize();
    await _prefs!.setString(_keyArtworkShape, shape);
    artworkShapeNotifier.value = shape;
  }

  String getArtworkShape() {
    return _prefs?.getString(_keyArtworkShape) ?? 'rounded';
  }

  Future<void> setArtworkShadow(String shadow) async {
    await initialize();
    await _prefs!.setString(_keyArtworkShadow, shadow);
    artworkShadowNotifier.value = shadow;
  }

  String getArtworkShadow() {
    return _prefs?.getString(_keyArtworkShadow) ?? 'soft';
  }

  Future<void> setArtworkShadowColor(String color) async {
    await initialize();
    await _prefs!.setString(_keyArtworkShadowColor, color);
    artworkShadowColorNotifier.value = color;
  }

  String getArtworkShadowColor() {
    return _prefs?.getString(_keyArtworkShadowColor) ?? 'black';
  }

  Future<void> setLiveSearch(bool enabled) async {
    await initialize();
    await _prefs!.setBool(_keyLiveSearch, enabled);
    liveSearchNotifier.value = enabled;
  }

  bool getLiveSearch() {
    return _prefs?.getBool(_keyLiveSearch) ?? true;
  }

  Future<void> setLyricsBlurUnfocused(bool enabled) async {
    await initialize();
    await _prefs!.setBool(_keyLyricsBlurUnfocused, enabled);
    lyricsBlurUnfocusedNotifier.value = enabled;
  }

  bool getLyricsBlurUnfocused() {
    return _prefs?.getBool(_keyLyricsBlurUnfocused) ?? false;
  }

  Future<void> setLyricsAlignment(String alignment) async {
    await initialize();
    await _prefs!.setString(_keyLyricsAlignment, alignment);
    lyricsAlignmentNotifier.value = alignment;
  }

  String getLyricsAlignment() {
    return _prefs?.getString(_keyLyricsAlignment) ?? 'left';
  }

  Future<void> setLyricsTextSize(int size) async {
    await initialize();
    await _prefs!.setInt(_keyLyricsTextSize, size.clamp(0, 2));
  }

  int getLyricsTextSize() {
    return (_prefs?.getInt(_keyLyricsTextSize) ?? 1).clamp(0, 2);
  }

  /// Faktor auf die Grundgröße der Songtexte: klein / mittel / groß.
  double getLyricsFontScale() {
    return const [0.8, 1.0, 1.25][getLyricsTextSize()];
  }

  Future<void> setLyricsSerif(bool serif) async {
    await initialize();
    await _prefs!.setBool(_keyLyricsSerif, serif);
  }

  bool getLyricsSerif() {
    return _prefs?.getBool(_keyLyricsSerif) ?? false;
  }

  Future<void> setLyricsGlowEffect(bool enabled) async {
    await initialize();
    await _prefs!.setBool(_keyLyricsGlowEffect, enabled);
    lyricsGlowEffectNotifier.value = enabled;
  }

  bool getLyricsGlowEffect() {
    return _prefs?.getBool(_keyLyricsGlowEffect) ?? true;
  }

  void dispose() {
    showStarRatingsNotifier.dispose();
    showMiniPlayerHeartNotifier.dispose();
    showMiniPlayerRepeatNotifier.dispose();
    showMiniPlayerShuffleNotifier.dispose();
    liveSearchNotifier.dispose();
    albumArtCornerRadiusNotifier.dispose();
    artworkShapeNotifier.dispose();
    artworkShadowNotifier.dispose();
    artworkShadowColorNotifier.dispose();
    lyricsBlurUnfocusedNotifier.dispose();
    lyricsAlignmentNotifier.dispose();
    lyricsGlowEffectNotifier.dispose();
  }
}
