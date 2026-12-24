import 'package:flutter/material.dart' hide RepeatMode;
import 'package:musly/theme/app_theme.dart';
import 'package:musly/widgets/common/song_more_icon.dart';
import 'package:musly/widgets/common/musicolet_menu.dart';
import 'package:musly/widgets/now_playing/cover_blur_background.dart';
import 'package:musly/widgets/now_playing/album_art_view.dart';
import 'package:musly/widgets/now_playing/marquee_text.dart';
import 'package:musly/widgets/now_playing/playback_controls.dart';
import 'package:musly/widgets/now_playing/playback_progress_slider.dart';
import 'package:musly/widgets/now_playing/volume_quick_popup.dart';
import 'package:musly/widgets/now_playing/now_playing_bottom_actions.dart';
import 'lyrics_screen.dart';
import 'package:musly/widgets/lyrics/lyrics_list_view.dart';
import 'package:musly/models/lyric_line.dart';
import 'package:provider/provider.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/models/song.dart';
import 'package:musly/services/palette_service.dart';
import 'package:musly/services/subsonic_service.dart';
import 'package:musly/services/offline_service.dart';
import 'package:musly/services/local_music_service.dart';
import 'package:musly/services/lrc_ttml_parser.dart';
import 'package:musly/widgets/now_playing/queue_view.dart';
import 'package:musly/utils/song_menu_actions.dart';
import 'dart:async';
import 'package:musly/services/player_ui_settings_service.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:musly/utils/navigation_helper.dart';
import 'package:musly/widgets/now_playing/lyrics_tools.dart';
import 'package:musly/widgets/modals/song_info_modal.dart';
import 'equalizer_screen.dart';
import 'package:musly/utils/context_extensions.dart';
import 'package:musly/services/advanced_settings.dart';

/// Der Player ist immer dunkel, übernimmt aber die Akzentfarbe der App.
ThemeData _playerTheme(Color accent) {
  final dark = ThemeData.dark();
  return dark.copyWith(
    colorScheme: dark.colorScheme
        .copyWith(primary: accent, onPrimary: AppTheme.onAccent(accent)),
  );
}

class NowPlayingScreen extends StatefulWidget {
  final ImageProvider image;
  final String title;
  final String artist;
  final String heroTag;
  final List<LyricLine> lyrics;
  final Song? song;
  final double topPadding;
  /// True when this screen is embedded as a permanent bottom-nav tab
  /// instead of being pushed as a modal route. In that case the
  /// close button / swipe-down gesture switches back to the
  /// "Alle Songs" tab instead of popping a (non-existent) route.
  final bool embedded;

  const NowPlayingScreen({
    super.key,
    required this.image,
    required this.title,
    required this.artist,
    required this.heroTag,
    this.lyrics = const [],
    this.song,
    this.topPadding = 0.0,
    this.embedded = false,
  });

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  /// v179: Fortschrittsleiste (bzw. Lautstärke an ihrer Stelle) – dort
  /// startet kein Hoch-/Runterziehen für vorherigen/nächsten Titel.
  final GlobalKey _seekBarKey = GlobalKey();

  late PageController _pageController;
  int _currentPage = 0;

  /// Songtext statt Cover im Cover-Bereich (Tippen aufs Cover).
  bool _lyricsInCover = false;
  List<Color> _bgColors = [];
  List<LyricLine> _fetchedLyrics = [];
  bool _isLoadingLyrics = true;
  Song? _lastSong;
  ImageProvider? _currentImageProvider;
  bool _showVolumePopup = false;
  Timer? _volumePopupTimer;

  void _toggleVolumePopup() {
    setState(() => _showVolumePopup = !_showVolumePopup);
    _volumePopupTimer?.cancel();
    if (_showVolumePopup) {
      _volumePopupTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _showVolumePopup = false);
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _npSettings.addListener(_onNpSettingsChanged); // v146
    _pageController = PageController(initialPage: 0);
    _fetchedLyrics = widget.lyrics;
    _currentImageProvider = widget.image;
    _lastSong = widget.song;
    _extractColors();
    _fetchLyrics();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = Provider.of<PlayerProvider>(context);
    if (provider.currentSong != null &&
        _lastSong?.id != provider.currentSong?.id) {
      _lastSong = provider.currentSong;
      _updateImageProviderAndColors();
      _fetchLyrics();
    }
  }

  /// 1.36.0: Cover ein- oder ausgeschaltet.
  @override
  void didUpdateWidget(NowPlayingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.image != oldWidget.image && widget.song?.id == _lastSong?.id) {
      _currentImageProvider = widget.image;
      _extractColors();
    }
  }

  Future<void> _updateImageProviderAndColors() async {
    if (_lastSong == null) return;
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final coverUrl = _lastSong!.coverArt != null
        ? subsonic.getCoverArtUrl(_lastSong!.coverArt, size: 600)
        : null;
    if (coverUrl != null && coverUrl.isNotEmpty) {
      _currentImageProvider = CachedNetworkImageProvider(coverUrl);
    } else {
      _currentImageProvider = const AssetImage('assets/logo.png');
    }
    _extractColors();
  }

  Future<void> _fetchLyrics() async {
    if (_lastSong == null) return;

    setState(() => _isLoadingLyrics = true);
    try {
      // Selbst erstellter/bearbeiteter Songtext hat Vorrang.
      final songId = _lastSong!.id;
      final custom = await CustomLyricsStore.load(songId);
      if (!mounted || _lastSong?.id != songId) return;
      if (custom != null) {
        setState(() {
          _fetchedLyrics = LrcParser.parseLrc(custom);
          _isLoadingLyrics = false;
        });
        return;
      }

      // 1.29.0: Lokale Titel: Songtext aus der Datei oder der .lrc-Datei.
      final fromFile = await LocalMusicService().loadLyrics(_lastSong!);
      if (!mounted || _lastSong?.id != songId) return;
      if (fromFile != null) {
        setState(() {
          _fetchedLyrics = LrcParser.parseLrc(fromFile);
          _isLoadingLyrics = false;
        });
        return;
      }

      final subsonic = Provider.of<SubsonicService>(context, listen: false);
      final offlineService = OfflineService();

      Map<String, dynamic>? rawLyrics;

      if (offlineService.isOfflineMode ||
          _lastSong!.isLocal ||
          offlineService.isSongDownloaded(_lastSong!.id)) {
        rawLyrics = await offlineService.getLocalLyrics(_lastSong!.id);
      }

      if (rawLyrics == null && !offlineService.isOfflineMode) {
        rawLyrics = await subsonic.getLyricsBySongId(_lastSong!.id) ??
            await subsonic.getLyrics(
              artist: _lastSong!.artist,
              title: _lastSong!.tagTitle,
              duration: _lastSong!.duration,
            );
      }

      if (rawLyrics != null) {
        if (rawLyrics['value'] != null) {
          final lrcText = rawLyrics['value'] as String;
          if (mounted) {
            setState(() {
              _fetchedLyrics = LrcParser.parseLrc(lrcText);
              _isLoadingLyrics = false;
            });
          }
          return;
        } else if (rawLyrics['structuredLyrics'] != null) {
          final structured = rawLyrics['structuredLyrics'] as List?;
          if (structured != null && structured.isNotEmpty) {
            final lines = structured.first['line'] as List?;
            if (lines != null) {
              final parsedLines = lines.map((l) {
                return LyricLine(
                  startTime: Duration(milliseconds: l['start'] as int),
                  text: l['value'] as String,
                );
              }).toList();
              if (mounted) {
                setState(() {
                  _fetchedLyrics = parsedLines;
                  _isLoadingLyrics = false;
                });
              }
              return;
            }
          }
        }
      }

      if (mounted) {
        setState(() {
          _fetchedLyrics = [];
          _isLoadingLyrics = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching lyrics: $e');
    }

    if (mounted) {
      setState(() => _isLoadingLyrics = false);
    }
  }

  Future<void> _extractColors() async {
    if (_currentImageProvider == null || _lastSong == null) return;
    // Farben werden je Kennung gemerkt; ohne Cover stammen sie vom Logo.
    final imageId =
        AdvancedSettings.instance.loadCovers ? _lastSong!.id : 'no_cover';
    final colors =
        await PaletteService.extractColors(_currentImageProvider!, imageId);
    if (mounted) {
      setState(() {
        _bgColors = colors;
      });
    }
  }

  @override
  void dispose() {
    _npSettings.removeListener(_onNpSettingsChanged);
    PlayerUiSettingsService().lyricsVisible.value = false;
    _pageController.dispose();
    _volumePopupTimer?.cancel();
    super.dispose();
  }

  // v146: Einstellungen "Aktuelle Wiedergabe" – bei Änderung neu zeichnen.
  late final Listenable _npSettings = () {
    final s = PlayerUiSettingsService();
    final l = Listenable.merge([
      s.npRemainingTime,
      s.npSwipeSkip,
      s.npBlurLevel,
      s.npCoverTap,
      s.npShowArtist,
      s.npShowAlbum,
      s.npInfoIcons,
      s.npCenterInfo,
      s.npMarquee,
      s.npFastSeek,
    ]);
    return l;
  }();

  void _onNpSettingsChanged() {
    if (mounted) setState(() {});
  }

  void _showCoverLyrics() {
    PlayerUiSettingsService().lyricsVisible.value = true;
    setState(() => _lyricsInCover = true);
  }

  void _hideCoverLyrics() {
    PlayerUiSettingsService().lyricsVisible.value = false;
    setState(() => _lyricsInCover = false);
  }

  /// v146: Schnellspul-Tasten sichtbar? (Einstellung; "lang" = Hörbuch/
  /// Podcast-Genre oder mindestens 20 Minuten)
  bool _fastSeekVisible(PlayerProvider p) {
    final mode = PlayerUiSettingsService().npFastSeek.value;
    if (mode == 'always') return true;
    if (mode == 'off') return false;
    final song = p.currentSong;
    final genre = (song?.genre ?? '').toLowerCase();
    if (genre.contains('podcast') ||
        genre.contains('audiobook') ||
        genre.contains('hörbuch') ||
        genre.contains('hoerbuch')) {
      return true;
    }
    final secs = p.duration.inSeconds > 0
        ? p.duration.inSeconds
        : (song?.duration ?? 0);
    return secs >= 20 * 60;
  }

  double _fastShift(PlayerProvider p) =>
      _fastSeekVisible(p) ? fastSeekExtraWidth / 4 : 0.0;

  void _seekBy(PlayerProvider p, Duration delta) {
    var target = p.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (p.duration > Duration.zero && target > p.duration) target = p.duration;
    p.seek(target);
  }

  /// v146: Tippen aufs Cover laut Einstellung.
  void _onCoverTap() {
    switch (PlayerUiSettingsService().npCoverTap.value) {
      case 'none':
        return;
      case 'cover':
        _showFullCover();
        return;
      case 'playpause':
        Provider.of<PlayerProvider>(context, listen: false).togglePlayPause();
        return;
      default:
        _showCoverLyrics();
    }
  }

  void _showFullCover() {
    final image = _currentImageProvider ?? widget.image;
    if (image == null) return;
    Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (ctx, _, __) => GestureDetector(
        onTap: () => Navigator.pop(ctx),
        child: Center(
          child: InteractiveViewer(
            maxScale: 4,
            child: Image(image: image, fit: BoxFit.contain),
          ),
        ),
      ),
      transitionsBuilder: (_, a, __, child) =>
          FadeTransition(opacity: a, child: child),
    ));
  }

  /// Songtext (oder Hinweis/Ladeanzeige) für den Cover-Bereich.
  Widget _buildLyricsContent(BuildContext context) {
    final provider = Provider.of<PlayerProvider>(context, listen: false);
    if (_fetchedLyrics.isNotEmpty) {
      // v87: Im Cover-Bereich ohne LyricsScreen-Kopfabstand. Unsynchroner
      // Text wird direkt von oben gezeigt (vorher lag er außerhalb der Fläche).
      final unsynced =
          _fetchedLyrics.every((l) => l.startTime == Duration.zero);
      if (unsynced) {
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: SizedBox(
            width: double.infinity,
            child: Text(
              _fetchedLyrics.map((l) => l.text).join('\n'),
              textAlign: lyricsTextAlign(),
              style: lyricsTextStyle(
                baseSize: 20,
                weight: FontWeight.w600,
                color: Colors.white,
                height: 1.45,
              ),
            ),
          ),
        );
      }
      return StreamBuilder<Duration>(
        stream: provider.positionStream,
        initialData: provider.position,
        builder: (context, snapshot) {
          return LyricsListView(
            lyrics: _fetchedLyrics,
            currentTime: snapshot.data ?? Duration.zero,
            onSeek: (duration) => provider.seek(duration),
          );
        },
      );
    }
    if (_isLoadingLyrics) {
      return const Center(
          child: CircularProgressIndicator(color: Colors.white));
    }
    final song = _lastSong;
    final fileName = song != null ? lyricsFileNameFor(song) : '';
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: double.infinity,
        child: Text(
          'In den Tags der Datei „$fileName“ konnte kein eingebetteter '
          'Liedtext gefunden werden.',
          textAlign: lyricsTextAlign(),
          style: lyricsTextStyle(
            baseSize: 18,
            weight: FontWeight.w400,
            color: Colors.white70,
            height: 1.35,
          ),
        ),
      ),
    );
  }

  /// Aktueller Songtext als Klartext (für den Editor).
  String _lyricsAsText() =>
      _fetchedLyrics.map((l) => l.text).join('\n');

  Future<void> _editLyrics() async {
    final song = _lastSong;
    if (song == null) return;
    final initial = await CustomLyricsStore.load(song.id) ?? _lyricsAsText();
    if (!mounted) return;
    final result = await LyricsEditorScreen.open(context, song, initial);
    if (result == null || !mounted) return;
    await CustomLyricsStore.save(song.id, result);
    if (!mounted) return;
    if (result.trim().isEmpty) {
      _fetchLyrics();
    } else {
      setState(() => _fetchedLyrics = LrcParser.parseLrc(result));
    }
  }

  /// Knopfleiste über dem Songtext: Bearbeiten, Darstellung, Schließen.
  Widget _buildLyricsToolbar(BuildContext context) {
    const color = Colors.white70;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Songtext bearbeiten',
          icon: const Icon(Icons.edit, color: color, size: 22),
          onPressed: _editLyrics,
        ),
        IconButton(
          tooltip: 'Songtext-Auftritt',
          icon: const Icon(Icons.format_size, color: color, size: 22),
          onPressed: () =>
              showLyricsAppearanceDialog(context, () => setState(() {})),
        ),
        IconButton(
          tooltip: 'Schließen',
          icon: const Icon(Icons.close, color: color, size: 22),
          onPressed: _hideCoverLyrics,
        ),
      ],
    );
  }

  /// Cover-Bereich: Songtext statt Cover. Tippen auf freie Fläche (oder dort,
  /// wo das Cover wäre) blendet das Cover wieder ein.
  Widget _buildInlineLyrics(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _hideCoverLyrics,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
        child: _buildLyricsContent(context),
      ),
    );
  }

  void _showLyricsPage() {
    if (_currentPage != 1) {
      _pageController.animateToPage(1,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut);
    }
  }

  void _showMainPage() {
    if (_currentPage != 0) {
      _pageController.animateToPage(0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut);
    }
  }

  void _closeOrSwitchTab() {
    if (widget.embedded) {
      NavigationHelper.switchToTab(0);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = _bgColors.isNotEmpty ? _bgColors.first : Colors.white;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final view = View.of(context);
    final viewPadding = MediaQueryData.fromView(view).padding;
    final mediaQueryPadding = MediaQuery.paddingOf(context);

    final effectiveTopPadding = widget.topPadding > 0
        ? widget.topPadding
        : (viewPadding.top > 0 ? viewPadding.top : mediaQueryPadding.top);

    final effectiveBottomPadding =
        viewPadding.bottom > 0 ? viewPadding.bottom : mediaQueryPadding.bottom;
    final effectiveLeftPadding =
        viewPadding.left > 0 ? viewPadding.left : mediaQueryPadding.left;
    final effectiveRightPadding =
        viewPadding.right > 0 ? viewPadding.right : mediaQueryPadding.right;

    return Theme(
      data: _playerTheme(context.accentColor),
      child: Scaffold(
        backgroundColor: AppTheme.darkBackground,
        // v87: Tastatur (z. B. im Songtext-Editor) schiebt den Player nicht
        // zusammen – sonst kurz "RenderFlex overflowed".
        resizeToAvoidBottomInset: false,
        // v179: Hoch-/Runterziehen überall (außer Fortschrittsleiste) =
        // nächster/vorheriger Titel; der Bildschirm gibt dabei nach.
        body: _SwipeSkipArea(
          enabled: _currentPage == 0 &&
              PlayerUiSettingsService().npSwipeSkip.value,
          excludeKey: _seekBarKey,
          onNext: () =>
              Provider.of<PlayerProvider>(context, listen: false).skipNext(),
          onPrevious: () => Provider.of<PlayerProvider>(context, listen: false)
              .skipPrevious(),
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  // v146: Cover als (einstellbar) unscharfer Hintergrund.
                  child: CoverBlurBackground(
                    image: _currentImageProvider ?? widget.image,
                    level: PlayerUiSettingsService().npBlurLevel.value,
                    child: PageView(
                      controller: _pageController,
                      // Auf der Hauptseite sind Wischgesten für den Tab-Wechsel
                      // (wischbare Tab-Ansicht im MainScreen) reserviert; Lyrics
                      // öffnen per Tippen aufs Cover. Von der Lyrics-Seite aus
                      // bleibt Wischen zur Warteschlange möglich.
                      physics: _currentPage == 0
                          ? const NeverScrollableScrollPhysics()
                          : const PageScrollPhysics(),
                      onPageChanged: (index) {
                        setState(() {
                          _currentPage = index;
                        });
                      },
                      children: [
                        _buildMainView(
                          accentColor,
                          isLandscape: isLandscape,
                          effectiveTopPadding: effectiveTopPadding,
                          effectiveBottomPadding: effectiveBottomPadding,
                          effectiveLeftPadding: effectiveLeftPadding,
                          effectiveRightPadding: effectiveRightPadding,
                        ),
                        GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: _showMainPage,
                          child: _fetchedLyrics.isNotEmpty
                            ? StreamBuilder<Duration>(
                                stream: Provider.of<PlayerProvider>(context,
                                        listen: false)
                                    .positionStream,
                                initialData: Provider.of<PlayerProvider>(
                                        context,
                                        listen: false)
                                    .position,
                                builder: (context, snapshot) {
                                  return LyricsScreen(
                                    lyrics: _fetchedLyrics,
                                    currentTime: snapshot.data ?? Duration.zero,
                                    onSeek: (duration) {
                                      Provider.of<PlayerProvider>(context,
                                              listen: false)
                                          .seek(duration);
                                    },
                                  );
                                },
                              )
                            : Center(
                                child: _isLoadingLyrics
                                    ? const CircularProgressIndicator(
                                        color: Colors.white)
                                    : Text(
                                        AppLocalizations.of(context)
                                                ?.noLyricsFound ??
                                            "No lyrics available",
                                        style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 18),
                                      ),
                              ),
                        ),
                        const QueueView(),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: isLandscape
                    ? (effectiveTopPadding > 0
                        ? effectiveTopPadding + 4.0
                        : 8.0)
                    : (effectiveTopPadding > 0
                        ? effectiveTopPadding + 14.0
                        : 22.0),
                left: isLandscape ? effectiveLeftPadding + 12.0 : 8.0,
                right: isLandscape ? effectiveRightPadding + 12.0 : 8.0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Auf der Hauptseite kein Pfeil nach unten mehr (er führte zu
                    // "Alle Titel"); auf Lyrics-/Warteschlangenseite bleibt das X.
                    _currentPage == 0
                        ? const SizedBox(width: 48, height: 48)
                        : IconButton(
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                              size: 32,
                            ),
                            onPressed: () {
                              _pageController.animateToPage(0,
                                  duration: const Duration(milliseconds: 300),
                                  curve: Curves.easeInOut);
                            },
                          ),
                    // v99: Bei eingeblendetem Songtext nehmen dessen Knöpfe
                    // (Bearbeiten, Darstellung, Schließen) den Platz der drei
                    // Punkte ein; ohne Songtext sind die Punkte wieder da.
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      // v100: rechtsbündig überblenden, sonst stehen die drei
                      // Punkte kurz mittig in der breiteren Knopfleiste.
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.centerRight,
                        children: [...previous, if (current != null) current],
                      ),
                      child: (_lyricsInCover && _currentPage == 0)
                          ? KeyedSubtree(
                              key: const ValueKey('lyricsTools'),
                              child: _buildLyricsToolbar(context),
                            )
                          : IconButton(
                              key: const ValueKey('more'),
                              icon: const SongMoreIcon(size: 28), // v135
                              // v144: öffnet direkt „Wiedergabegeschwindigkeit
                              // und Tonhöhe“ (altes Menü entfernt).
                              onPressed: () =>
                                  SongMenuActions.showSpeedPitchDialog(
                                context,
                                Provider.of<PlayerProvider>(context,
                                    listen: false),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiveLyricPill(PlayerProvider provider, Color accentColor,
      {required bool isSmall, bool isLandscape = false}) {
    return ValueListenableBuilder<bool>(
      valueListenable:
          PlayerUiSettingsService().showLiveLyricUnderArtworkNotifier,
      builder: (context, showLyric, _) {
        if (!showLyric || _fetchedLyrics.isEmpty) {
          return const SizedBox.shrink();
        }
        return StreamBuilder<Duration>(
          stream: provider.positionStream,
          initialData: provider.position,
          builder: (context, snapshot) {
            final currentTime = snapshot.data ?? Duration.zero;
            LyricLine? activeLine;
            for (int i = 0; i < _fetchedLyrics.length; i++) {
              final line = _fetchedLyrics[i];
              final next = (i + 1 < _fetchedLyrics.length)
                  ? _fetchedLyrics[i + 1]
                  : null;
              if (currentTime >= line.startTime &&
                  (next == null || currentTime < next.startTime)) {
                activeLine = line;
                break;
              }
            }
            final hasLine =
                activeLine != null && activeLine.text.trim().isNotEmpty;
            final text = hasLine ? activeLine.text.trim() : '';

            if (!hasLine) {
              return const SizedBox.shrink();
            }

            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isLandscape ? 12.0 : 28.0,
                vertical: isLandscape ? 2.0 : (isSmall ? 2.0 : 4.0),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    _pageController.animateToPage(
                      1,
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                    );
                  },
                  child: Ink(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: isSmall || isLandscape ? 12.0 : 14.0,
                        vertical: isSmall || isLandscape ? 5.0 : 7.0,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.25),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.lyrics_rounded,
                              size: isSmall || isLandscape ? 13 : 15,
                              color: accentColor.withValues(alpha: 0.95),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 250),
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.2),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                              child: Text(
                                text,
                                key: ValueKey<String>(text),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize:
                                      isSmall || isLandscape ? 12.5 : 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  letterSpacing: -0.1,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: isSmall || isLandscape ? 14 : 16,
                            color: Colors.white.withValues(alpha: 0.4),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTitleArtistRow(
    BuildContext context,
    PlayerProvider provider,
    Song? currentSong,
    String title,
    String artist,
    bool isStarred, {
    required bool isSmall,
    bool isLandscape = false,
    double? verticalPadding,
  }) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isLandscape ? 16.0 : 32.0,
        vertical:
            isLandscape ? 2.0 : (verticalPadding ?? (isSmall ? 6.0 : 12.0)),
      ),
      // v88: Tippen auf Titel, Interpret oder Album öffnet die Song-Infos
      // (wie der i-Knopf).
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: currentSong == null
            ? null
            : () => SongInfoModal.show(context, currentSong),
        child: Builder(builder: (context) {
          // v146: Anzeige laut "Aktuelle Wiedergabe"-Einstellungen.
          final npUi = PlayerUiSettingsService();
          final centered = npUi.npCenterInfo.value;
          final align = centered ? TextAlign.center : TextAlign.left;
          final subStyle = TextStyle(
            fontSize: isLandscape ? 11 : (isSmall ? 12 : 14),
            fontWeight: FontWeight.w400,
            color: Colors.white.withValues(alpha: 0.75),
          );
          final titleStyle = TextStyle(
            fontSize: isLandscape ? 13 : (isSmall ? 14 : 17),
            fontWeight: FontWeight.w500,
            color: Colors.white,
          );
          Widget subLine(IconData icon, String text) {
            final label = Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              style: subStyle,
            );
            if (!npUi.npInfoIcons.value) return label;
            return Row(
              mainAxisSize: centered ? MainAxisSize.min : MainAxisSize.max,
              children: [
                Icon(icon,
                    size: (subStyle.fontSize ?? 14) + 1,
                    color: subStyle.color),
                const SizedBox(width: 5),
                Flexible(child: label),
              ],
            );
          }

          final album = currentSong?.album ?? '';
          return Column(
            crossAxisAlignment: centered
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              npUi.npMarquee.value
                  ? MarqueeText(
                      text: title,
                      centered: centered,
                      style: titleStyle,
                    )
                  : Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: align,
                      style: titleStyle,
                    ),
              if (npUi.npShowArtist.value) ...[
                SizedBox(height: isLandscape ? 2 : (isSmall ? 2 : 4)),
                subLine(Icons.person_outline_rounded, artist),
              ],
              if (npUi.npShowAlbum.value && album.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: subLine(Icons.album_outlined, album),
                ),
            ],
          );
        }),
      ),
    );
  }

  Widget _buildStarRatingRow(
    PlayerProvider provider,
    Song? currentSong, {
    required bool isSmall,
    bool isLandscape = false,
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: PlayerUiSettingsService().showStarRatingsNotifier,
      builder: (context, showStarRatings, _) {
        if (!showStarRatings || currentSong == null) {
          return const SizedBox.shrink();
        }
        final currentRating = currentSong.userRating ?? 0;

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isLandscape ? 16.0 : 32.0,
            vertical: isLandscape ? 0.0 : (isSmall ? 0.0 : 2.0),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: List.generate(5, (index) {
              final starValue = index + 1;
              final isFilled = starValue <= currentRating;
              return IconButton(
                iconSize: isLandscape || isSmall ? 20 : 24,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                constraints: BoxConstraints(
                  minWidth: isLandscape || isSmall ? 28 : 34,
                  minHeight: isLandscape || isSmall ? 28 : 34,
                ),
                icon: Icon(
                  isFilled ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: isFilled ? const Color(0xFFFFB800) : Colors.white38,
                ),
                onPressed: () async {
                  final newRating =
                      isFilled && starValue == currentRating ? 0 : starValue;
                  try {
                    await provider.setRating(currentSong.id, newRating);
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Failed to set rating: $e'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  }
                },
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildMainView(
    Color accentColor, {
    bool isLandscape = false,
    required double effectiveTopPadding,
    required double effectiveBottomPadding,
    required double effectiveLeftPadding,
    required double effectiveRightPadding,
  }) {
    return Consumer<PlayerProvider>(
      builder: (context, provider, child) {
        final currentSong = provider.currentSong ?? widget.song;
        final title = currentSong?.title ?? widget.title;
        final artist = currentSong?.artist ?? widget.artist;
        final isStarred = currentSong?.starred ?? false;

        if (isLandscape) {
          return _buildLandscapeLayout(
            context,
            provider,
            currentSong,
            title,
            artist,
            isStarred,
            accentColor,
            effectiveTopPadding,
            effectiveLeftPadding,
            effectiveRightPadding,
          );
        }

        return _buildPortraitLayout(
          context,
          provider,
          currentSong,
          title,
          artist,
          isStarred,
          accentColor,
          effectiveTopPadding,
          effectiveBottomPadding,
        );
      },
    );
  }

  Widget _buildLandscapeLayout(
    BuildContext context,
    PlayerProvider provider,
    Song? currentSong,
    String title,
    String artist,
    bool isStarred,
    Color accentColor,
    double effectiveTopPadding,
    double effectiveLeftPadding,
    double effectiveRightPadding,
  ) {
    final topPadding =
        effectiveTopPadding > 0 ? effectiveTopPadding + 44.0 : 48.0;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          effectiveLeftPadding > 0 ? effectiveLeftPadding + 16.0 : 20.0,
          topPadding,
          effectiveRightPadding > 0 ? effectiveRightPadding + 16.0 : 20.0,
          4.0,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              flex: 5,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: _lyricsInCover
                        ? _buildInlineLyrics(context)
                        : Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12.0, vertical: 4.0),
                        child: AspectRatio(
                          aspectRatio: 1.0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _onCoverTap,
                            child: AlbumArtView(
                              image: _currentImageProvider ?? widget.image,
                              tag: currentSong?.id ?? widget.heroTag,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  _buildLiveLyricPill(provider, accentColor,
                      isSmall: true, isLandscape: true),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 6,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minWidth: 320, maxWidth: 500),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildTitleArtistRow(
                          context,
                          provider,
                          currentSong,
                          title,
                          artist,
                          isStarred,
                          isSmall: true,
                          isLandscape: true,
                        ),
                        _buildStarRatingRow(
                          provider,
                          currentSong,
                          isSmall: true,
                          isLandscape: true,
                        ),
                        NowPlayingBottomActions(
                          song: currentSong,
                          onShowLyrics: _showCoverLyrics, // v139
                        ),
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16.0),
                          child: _showVolumePopup
                              ? KeyedSubtree(
                              key: _seekBarKey,
                              child: const VolumeQuickPopup())
                              : StreamBuilder<Duration>(
                                  stream: provider.positionStream,
                                  initialData: provider.position,
                                  builder: (context, snapshot) {
                                    return KeyedSubtree(key: _seekBarKey, child: PlaybackProgressSlider(
                                      position: snapshot.data ?? Duration.zero,
                                      duration: provider.duration,
                                      accentColor: Colors.white,
                                      onChanged: (val) {
                                        provider.seek(val);
                                      },
                                    ));
                                  },
                                ),
                        ),
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16.0),
                          child: PlaybackControls(
                            isPlaying: provider.isPlaying,
                            isVolumePopupActive: _showVolumePopup,
                            isRepeatEnabled:
                                provider.repeatMode != RepeatMode.off,
                            accentColor: accentColor,
                            onPlayPause: () => provider.togglePlayPause(),
                            onNext: () => provider.skipNext(),
                            onPrevious: () => provider.skipPrevious(),
                            onVolumeTap: _toggleVolumePopup,
                            onEqualizerTap: () => EqualizerScreen.open(context),
                            onRepeatToggle: () => provider.toggleRepeat(),
                            showFastSeek: _fastSeekVisible(provider),
                            onSeekBy: (d) => _seekBy(provider, d),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPortraitLayout(
    BuildContext context,
    PlayerProvider provider,
    Song? currentSong,
    String title,
    String artist,
    bool isStarred,
    Color accentColor,
    double effectiveTopPadding,
    double effectiveBottomPadding,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final screenHeight = constraints.maxHeight;
        final screenWidth = constraints.maxWidth;
        final isSmall = screenHeight < 720;
        final isVerySmall = screenHeight < 620;

        final spacingScale = ((screenHeight - 620.0) / 280.0).clamp(0.0, 1.0);

        final headerClearance = effectiveTopPadding > 0
            ? effectiveTopPadding + (isSmall ? 46.0 : 52.0)
            : (isSmall ? 48.0 : 56.0);

        final horizontalArtPadding = screenWidth > 480
            ? ((screenWidth - 380.0) / 2.0).clamp(32.0, 120.0)
            : (screenWidth < 360 ? 24.0 : 32.0);

        final titleVerticalPadding = 4.0 + (6.0 * spacingScale);
        final sliderBottomSpacing = isSmall ? 4.0 : (6.0 + 8.0 * spacingScale);
        final controlsBottomSpacing =
            ((isVerySmall ? 4.0 : (isSmall ? 6.0 : (8.0 + 10.0 * spacingScale))) -
                    10.0)
                .clamp(0.0, 1000.0) +
            3.5; // v48: Leiste/Aktionen 1,25 höher, Play-Reihe 1,25 tiefer; v52: Leiste/Aktionen 1 höher
        // Alles unter dem Cover rückt ca. 35 dp nach unten (unterer Abstand
        // um 35 verringert, nie unter 0).
        final bottomActionsSpacing = ((effectiveBottomPadding > 0
                    ? effectiveBottomPadding + 4.0
                    : (isSmall ? 6.0 : (10.0 + 6.0 * spacingScale))) -
                48.0)
            .clamp(0.0, 1000.0) +
            8.75; // v46: +10 (alles 10 px höher); v48: Play-Reihe 1,25 tiefer

        // Geometrie der unteren Steuerung (an der Zeitangabe ausgerichtet):
        // links endet das Lautstärke-Symbol am ":" der Startzeit (z. B. 0:00),
        // rechts der Equalizer am ":" der Gesamtzeit (z. B. 4:25).
        const sideMargin = 17.0; // Rand von Leiste und Aktionsreihe
        const iconInset = 12.0; // Innenabstand der Symbolknöpfe
        const buttonBox = 48.0;
        const skipGlyphInset = 13.875; // (48 - 40,5) / 2 + 40,5 / 4 // sichtbares Symbol im 48-dp-Feld
        const barOverhang = 30.0; // Leiste ragt so weit über Zurück/Weiter
        final labelStyle = DefaultTextStyle.of(context)
            .style
            .merge(const TextStyle(fontSize: 12, fontWeight: FontWeight.w500));
        double textWidth(String t) {
          final tp = TextPainter(
            text: TextSpan(text: t, style: labelStyle),
            textDirection: TextDirection.ltr,
          )..layout();
          return tp.width;
        }

        // Symbolkanten im 24-dp-Icon: Lautstärke rechts bei 21, Equalizer
        // rechts bei 22 (jeweils ab Icon-Rand 12 dp im 48-dp-Feld).
        final controlsLeftPad =
            // v51: Lautstärke-Symbol 21 statt 24 (mittig im 24er-Feld);
            // seine rechte Glyphenkante (21/24 des Symbols) schließt mit der
            // rechten Kante der letzten Null von "0:00" ab.
            sideMargin +
                textWidth('0:00') -
                (iconInset + (24.0 - 21.0) / 2 + 21.0 * 21.0 / 24.0);
        final controlsRightPad =
            sideMargin + textWidth('25') - (buttonBox - iconInset - 22.0);
        final controlsGap = (screenWidth -
                controlsLeftPad -
                controlsRightPad -
                4 * buttonBox -
                playButtonSize) /
            4;
        final prevGlyphLeft =
            controlsLeftPad + buttonBox + controlsGap + skipGlyphInset;
        final nextGlyphRight = screenWidth -
            controlsRightPad -
            buttonBox -
            controlsGap -
            skipGlyphInset;
        // v47: links ca. 1,25 dp kürzer, rechts 2 dp länger.
        final barStartInset = prevGlyphLeft - barOverhang - sideMargin + 2.5; // v49: links weitere 1,25 kürzer
        final barEndInset =
            (screenWidth - sideMargin) - (nextGlyphRight + barOverhang) - 2.0;

        return SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              SizedBox(height: headerClearance),
              Expanded(
                child: _lyricsInCover
                    ? _buildInlineLyrics(context)
                    : Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontalArtPadding,
                      vertical: isVerySmall ? 2.0 : (isSmall ? 4.0 : 8.0),
                    ),
                    child: AspectRatio(
                      aspectRatio: 1.0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _onCoverTap,
                        child: AlbumArtView(
                          image: _currentImageProvider ?? widget.image,
                          tag: currentSong?.id ?? widget.heroTag,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // v139: A-B-Wiederholung – Leiste zwischen Cover und Titel.
              if (provider.abVisible) _AbRepeatBar(provider: provider),
              _buildLiveLyricPill(provider, accentColor, isSmall: isSmall),
              const SizedBox(height: 10),
              // v48: Abstand Albumzeile -> Aktionsreihe 10 px kleiner
              // (Titelblock rückt nach unten, Layout/Cover unverändert).
              Transform.translate(
                offset: const Offset(0, 10.0), // v50: 2,5 höher; v51: 1,5 tiefer; v52: +1 gleicht Leiste/Aktionen aus
                child: _buildTitleArtistRow(
                  context,
                  provider,
                  currentSong,
                  title,
                  artist,
                  isStarred,
                  isSmall: isSmall,
                  verticalPadding: titleVerticalPadding,
                ),
              ),
              _buildStarRatingRow(provider, currentSong, isSmall: isSmall),
              // v53: Aktionsreihe 0,5 px höher (nur optisch, sonst nichts verschoben)
              Transform.translate(
                offset: const Offset(0, -0.5),
                child: NowPlayingBottomActions(
                  song: currentSong,
                  // v139: wie ein Tippen aufs Cover.
                  onShowLyrics: _showCoverLyrics,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 17.0),
                child: _showVolumePopup
                    ? KeyedSubtree(
                              key: _seekBarKey,
                              child: const VolumeQuickPopup())
                    : StreamBuilder<Duration>(
                        stream: provider.positionStream,
                        initialData: provider.position,
                        builder: (context, snapshot) {
                          return KeyedSubtree(key: _seekBarKey, child: PlaybackProgressSlider(
                            position: snapshot.data ?? Duration.zero,
                            duration: provider.duration,
                            accentColor: Colors.white,
                            // v146: Schnellspul-Tasten schieben Zurück/
                            // Weiter nach innen -> Leiste mitziehen.
                            barStartInset: barStartInset + _fastShift(provider),
                            barEndInset: barEndInset + _fastShift(provider),
                            onChanged: (val) {
                              provider.seek(val);
                            },
                          ));
                        },
                      ),
              ),
              SizedBox(height: controlsBottomSpacing),
              // Untere Steuerung an der Zeitangabe ausgerichtet (siehe oben).
              Padding(
                padding: EdgeInsets.only(
                  left: controlsLeftPad,
                  right: controlsRightPad,
                ),
                child: PlaybackControls(
                  isPlaying: provider.isPlaying,
                  isVolumePopupActive: _showVolumePopup,
                  isRepeatEnabled: provider.repeatMode != RepeatMode.off,
                  accentColor: accentColor,
                  onPlayPause: () => provider.togglePlayPause(),
                  onNext: () => provider.skipNext(),
                  onPrevious: () => provider.skipPrevious(),
                  onVolumeTap: _toggleVolumePopup,
                  onEqualizerTap: () => EqualizerScreen.open(context),
                  onRepeatToggle: () => provider.toggleRepeat(),
                  showFastSeek: _fastSeekVisible(provider),
                  onSeekBy: (d) => _seekBy(provider, d),
                ),
              ),
              SizedBox(height: bottomActionsSpacing),
            ],
          ),
        );
      },
    );
  }
}

/// v139: Leiste der A-B-Wiederholung (über die ganze Breite, Grau der
/// Navigationsleiste): Symbol (verwirft A/B), Felder A – B, X (schließt).
class _AbRepeatBar extends StatelessWidget {
  final PlayerProvider provider;
  const _AbRepeatBar({required this.provider});

  static String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _field(String label, Duration? value, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 35,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF3D3D3D), width: 1),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            value == null ? label : _fmt(value),
            style: const TextStyle(color: Color(0xFFBBBBBB), fontSize: 16),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const grey = Color(0xFF8A8A8A);
    return Container(
      height: 46,
      color: AppTheme.navBarDark,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          IconButton(
            tooltip: 'A-B-Werte verwerfen',
            onPressed: provider.clearAbRepeat,
            icon: const AbRepeatIcon(size: 22, color: grey),
          ),
          const SizedBox(width: 2),
          SizedBox(
            width: 210,
            child: Row(
              children: [
                _field('A', provider.abA, provider.setAbA),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text('-',
                      style: TextStyle(color: grey, fontSize: 16)),
                ),
                _field('B', provider.abB, provider.setAbB),
              ],
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'A-B-Wiederholung schließen',
            onPressed: provider.closeAbRepeat,
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
          ),
        ],
      ),
    );
  }
}


/// v179: Ziehen nach unten = vorheriger, nach oben = nächster Titel. Der
/// Inhalt folgt dem Finger; im frei werdenden Streifen steht mittig
/// "Vorheriger Titel" bzw. "Nächster Titel".
class _SwipeSkipArea extends StatefulWidget {
  final bool enabled;
  final GlobalKey excludeKey;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final Widget child;

  const _SwipeSkipArea({
    required this.enabled,
    required this.excludeKey,
    required this.onNext,
    required this.onPrevious,
    required this.child,
  });

  @override
  State<_SwipeSkipArea> createState() => _SwipeSkipAreaState();
}

class _SwipeSkipAreaState extends State<_SwipeSkipArea>
    with SingleTickerProviderStateMixin {
  static const double _threshold = 70; // v180: bezogen auf 1:2-Weg

  late final AnimationController _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..addListener(() {
      setState(() {
        _offset = _backFrom * (1 - Curves.easeOut.transform(_back.value));
      });
    });

  double _offset = 0;
  double _backFrom = 0;
  bool _tracking = false;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  bool _startsOnExcluded(Offset global) {
    final box =
        widget.excludeKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return false;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return rect.inflate(6).contains(global);
  }

  void _onStart(DragStartDetails d) {
    if (_startsOnExcluded(d.globalPosition)) {
      _tracking = false;
      return;
    }
    _back.stop();
    _tracking = true;
  }

  void _onUpdate(DragUpdateDetails d) {
    if (!_tracking) return;
    final max = MediaQuery.sizeOf(context).height * 0.4;
    // v180: "schwer" – der Bildschirm bewegt sich nur halb so weit wie
    // der Finger (1:2).
    setState(() => _offset = (_offset + d.delta.dy * 0.5).clamp(-max, max));
  }

  void _onEnd(DragEndDetails d) {
    if (!_tracking) return;
    _tracking = false;
    final v = d.primaryVelocity ?? 0;
    if (_offset >= _threshold || (v > 900 && _offset > 24)) {
      widget.onPrevious();
    } else if (_offset <= -_threshold || (v < -900 && _offset < -24)) {
      widget.onNext();
    }
    _springBack();
  }

  void _springBack() {
    _tracking = false;
    if (_offset == 0) return;
    _backFrom = _offset;
    _back.forward(from: 0);
  }

  Widget _label(String text) {
    final t = (_offset.abs() / _threshold).clamp(0.0, 1.0);
    return Center(
      child: Opacity(
        opacity: t,
        child: Text(
          text,
          maxLines: 1,
          style: const TextStyle(
            fontFamily: 'MiSans',
            fontFamilyFallback: ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
            fontSize: 15,
            fontWeight: FontWeight.w400,
            letterSpacing: 0,
            color: Colors.white70,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.enabled;
    return GestureDetector(
      onVerticalDragStart: on ? _onStart : null,
      onVerticalDragUpdate: on ? _onUpdate : null,
      onVerticalDragEnd: on ? _onEnd : null,
      onVerticalDragCancel: on ? _springBack : null,
      child: SizedBox.expand(
        // v180: frei werdende Fläche im normalen Hintergrundgrau.
        child: ColoredBox(
          color: AppTheme.darkBackground,
          child: Stack(
          children: [
            if (_offset > 0)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: _offset,
                child: _label('Vorheriger Titel'),
              ),
            if (_offset < 0)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: -_offset,
                child: _label('Nächster Titel'),
              ),
            Positioned.fill(
              child: Transform.translate(
                offset: Offset(0, _offset),
                // v180: nur zeigen, was vorher im Bildschirm war (der
                // unscharfe Hintergrund ragt sonst über den Rand hinaus).
                child: ClipRect(child: widget.child),
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }
}
