import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'global_search_screen.dart';
import '../../widgets/common/song_selection.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:musly/providers/providers.dart';
import 'package:musly/services/local_music_service.dart';
import 'package:musly/services/recommendation_service.dart';
import 'package:musly/services/theme_service.dart';
import 'package:musly/services/update_service.dart';
import 'package:musly/services/usage_time_service.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:musly/services/player_ui_settings_service.dart';
import 'package:musly/utils/navigation_helper.dart';
import 'package:musly/widgets/widgets.dart';
import 'package:musly/widgets/common/swipeable_tab_stack.dart';
import 'package:musly/widgets/common/floating_toast.dart';
import 'package:musly/widgets/common/sleep_timer_dialog.dart';
import 'package:musly/widgets/common/song_list_header.dart';
import 'package:musly/screens/settings/settings_screen.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'all_songs_tab.dart';
import 'now_playing_tab.dart';
import 'library_screen.dart';
import 'search_screen.dart';
import 'package:musly/screens/media/fantasy_screen.dart';
import 'queue_tab.dart';
import '../player/equalizer_screen.dart';

class PlayPauseIntent extends Intent {
  const PlayPauseIntent();
}

class _PlayPauseAction extends Action<PlayPauseIntent> {
  final BuildContext context;
  _PlayPauseAction(this.context);

  @override
  bool isEnabled(PlayPauseIntent intent) {
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null) {
      final focusedContext = primaryFocus.context;
      if (focusedContext != null &&
          focusedContext.findAncestorWidgetOfExactType<EditableText>() !=
              null) {
        return false;
      }
    }
    return true;
  }

  @override
  Object? invoke(PlayPauseIntent intent) {
    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);
    playerProvider.togglePlayPause();
    return null;
  }
}

class MainScreen extends StatefulWidget {
  final bool isOfflineMode;

  const MainScreen({super.key, this.isOfflineMode = false});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  // v127: Start mit dem zuletzt geöffneten Tab (sonst Bibliothek).
  int _currentIndex = () {
    final t = PlayerUiSettingsService().startTab;
    PlayerUiSettingsService().nowPlayingVisible.value = t == 1; // v146
    return t;
  }();

  /// Spiegelt [_currentIndex] für die wischbare Tab-Ansicht (Mobil).
  late final ValueNotifier<int> _tabNotifier =
      ValueNotifier<int>(_currentIndex);

  void _goToTab(int index) {
    if (_currentIndex != index) {
      setState(() => _currentIndex = index);
    }
    _tabNotifier.value = index;
    _syncTabState(index);
    PlayerUiSettingsService().saveLastTab(index);
    // v146: für "Display nicht abschalten"
    PlayerUiSettingsService().nowPlayingVisible.value = index == 1;
  }
  /// v178: Tab an Navigation und Mehrfachauswahl melden.
  void _syncTabState(int index) {
    if (_isDesktop) return;
    NavigationHelper.mobileTab = index;
    SongSelectionController.instance.visibleTab = index; // v182
  }

  /// v178: Bibliothek mit eigenem Navigator (Wiedergabelisten bleiben offen).
  late final List<Widget> _mobileTabs = [
    const QueueTab(), // v182: Warteschlange statt "Alle Titel"
    const NowPlayingTab(),
    Navigator(
      key: NavigationHelper.libraryNavigatorKey,
      onGenerateRoute: (_) =>
          MaterialPageRoute(builder: (_) => const LibraryScreen()),
    ),
  ];

  /// Erneutes Antippen des Bibliotheks-Tabs: zurück zur Übersicht.
  void _popLibraryIfReselected(int index) {
    if (index == NavigationHelper.libraryTabIndex &&
        _currentIndex == NavigationHelper.libraryTabIndex) {
      NavigationHelper.libraryNavigatorKey.currentState
          ?.popUntil((route) => route.isFirst);
    }
  }

  int _searchTapCount = 0;
  DateTime _lastSearchTap = DateTime.fromMillisecondsSinceEpoch(0);

  // Reihenfolge entspricht der Navigationsleiste:
  // 0 = Alle Songs, 1 = Now Playing (Vollbild-Player), 2 = Playlists, 3 = Suche
  final List<Widget> _screens = const [
    AllSongsTab(),
    NowPlayingTab(),
    LibraryScreen(),
    SearchScreen(),
  ];

  @override
  void dispose() {
    UsageTimeService().disposeService();
    _tabNotifier.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();

    NavigationHelper.registerTabChangeCallback(_goToTab);
    _syncTabState(_currentIndex);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final libraryProvider = Provider.of<LibraryProvider>(
        context,
        listen: false,
      );
      final playerProvider = Provider.of<PlayerProvider>(
        context,
        listen: false,
      );
      final recommendationService = Provider.of<RecommendationService>(
        context,
        listen: false,
      );

      playerProvider.setLibraryProvider(libraryProvider);
      playerProvider.setRecommendationService(recommendationService);

      playerProvider.onAudioFocusDenied = () {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.audioFocusDenied),
          ),
        );
      };

      if (authProvider.isLocalOnlyMode) {
        final localMusicService = Provider.of<LocalMusicService>(
          context,
          listen: false,
        );

        libraryProvider.setLocalMusicService(localMusicService);

        if (localMusicService.isEmpty && !localMusicService.isScanning) {
          localMusicService.scanForMusic();
        } else if (!localMusicService.isScanning) {
          libraryProvider.initialize();
        }
      } else {
        libraryProvider.setLocalOnlyMode(false);
        libraryProvider.setServerOfflineMode(widget.isOfflineMode);
        libraryProvider.initialize();
      }

      UsageTimeService().initialize();

      _startUsageTimeChecker();

      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) _checkForUpdate();
      });
    });
  }

  void _startUsageTimeChecker() {
    Future.delayed(const Duration(minutes: 2), () {
      if (!mounted) return;

      final usageService = UsageTimeService();
      if (usageService.shouldShowDialog) {
        _showSupportDialog();
      } else {
        _startUsageTimeChecker();
      }
    });
  }

  void _showSupportDialog() {
    showDialog(
      context: context,
      builder: (context) => const SupportDialog(),
      barrierDismissible: true,
    );
  }

  Future<void> _checkForUpdate() async {
    final release = await UpdateService.checkForUpdate();
    if (release == null || !mounted) return;
    _showUpdateDialog(release);
  }

  void _showUpdateDialog(ReleaseInfo release) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final changelog = UpdateService.stripMarkdown(release.body);

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppTheme.brandRed, AppTheme.brandPink],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      CupertinoIcons.arrow_up_circle_fill,
                      color: Colors.white,
                      size: 40,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.updateAvailable,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.updateAvailableSubtitle,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _VersionBadge(
                          label: l10n.updateCurrentVersion(
                            UpdateService.currentVersion,
                          ),
                          color: Colors.white24,
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          CupertinoIcons.arrow_right,
                          color: Colors.white70,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        _VersionBadge(
                          label: l10n.updateLatestVersion(release.version),
                          color: Colors.white.withValues(alpha: 0.3),
                          bold: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (changelog.isNotEmpty)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.whatsNew,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white54 : Colors.black45,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Flexible(
                          child: Scrollbar(
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              child: Text(
                                changelog,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.5,
                                  color:
                                      isDark ? Colors.white70 : Colors.black87,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        child: Text(l10n.remindLater),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          final uri = Uri.parse(release.htmlUrl);
                          if (await canLaunchUrl(uri)) {
                            await launchUrl(
                              uri,
                              mode: LaunchMode.externalApplication,
                            );
                          }
                        },
                        icon: const Icon(
                          CupertinoIcons.cloud_download,
                          size: 18,
                        ),
                        label: Text(l10n.downloadUpdate),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: ThemeData.estimateBrightnessForColor(
                                      Theme.of(context).colorScheme.primary) ==
                                  Brightness.dark
                              ? Colors.white
                              : Colors.black,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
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

  bool get _isDesktop {
    if (kIsWeb) return false;
    return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final isLocalMode = authProvider.isLocalOnlyMode;

    if (_isDesktop) {
      final content = Scaffold(
        body: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  DesktopNavigationSidebar(
                    selectedIndex: _currentIndex,
                    onDestinationSelected: (index) {
                      _goToTab(index);
                      NavigationHelper.desktopNavigatorKey.currentState
                          ?.popUntil((route) => route.isFirst);
                    },
                    navigatorKey: NavigationHelper.desktopNavigatorKey,
                  ),
                  Expanded(
                    child: Navigator(
                      key: NavigationHelper.desktopNavigatorKey,
                      onGenerateRoute: (settings) {
                        return PageRouteBuilder(
                          pageBuilder: (ctx, anim, _) => LazyIndexedStack(
                            index: _currentIndex,
                            children: _screens,
                          ),
                          transitionsBuilder: (ctx, animation, _, child) {
                            return FadeTransition(
                              opacity: animation,
                              child: child,
                            );
                          },
                        );
                      },
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: NavigationHelper.isDesktopLyricsOpen,
                    builder: (context, isLyricsOpen, _) {
                      if (!isLyricsOpen) return const SizedBox.shrink();
                      return Selector<PlayerProvider, bool>(
                        selector: (_, p) =>
                            p.currentSong != null || p.isPlayingRadio,
                        builder: (context, hasCurrentSong, _) {
                          return hasCurrentSong
                              ? DesktopLyricsPanel(
                                  onClose: () => NavigationHelper
                                      .isDesktopLyricsOpen.value = false,
                                )
                              : const SizedBox.shrink();
                        },
                      );
                    },
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: NavigationHelper.isDesktopQueueOpen,
                    builder: (context, isQueueOpen, _) {
                      if (!isQueueOpen) return const SizedBox.shrink();
                      return Selector<PlayerProvider, bool>(
                        selector: (_, p) =>
                            p.currentSong != null || p.isPlayingRadio,
                        builder: (context, hasCurrentSong, _) {
                          return hasCurrentSong
                              ? RightSidebar(
                                  onClose: () => NavigationHelper
                                      .isDesktopQueueOpen.value = false,
                                )
                              : const SizedBox.shrink();
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
            Selector<PlayerProvider, bool>(
              selector: (_, p) => p.currentSong != null || p.isPlayingRadio,
              builder: (context, hasCurrentSong, _) {
                return hasCurrentSong
                    ? DesktopPlayerBar(
                        navigatorKey: NavigationHelper.desktopNavigatorKey,
                      )
                    : const SizedBox.shrink();
              },
            ),
          ],
        ),
      );

      return Shortcuts(
        shortcuts: <ShortcutActivator, Intent>{
          const SingleActivator(LogicalKeyboardKey.space):
              const PlayPauseIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            PlayPauseIntent: _PlayPauseAction(context),
          },
          child: Focus(
            autofocus: true,
            child: content,
          ),
        ),
      );
    }

    final bool liquidGlass = Provider.of<ThemeService>(context).liquidGlass;
    return Selector<PlayerProvider, bool>(
      selector: (_, p) => p.currentSong != null || p.isPlayingRadio,
      builder: (context, hasCurrentSong, _) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            _handleBackButton();
          },
          child: Scaffold(
            backgroundColor: Theme.of(context).brightness == Brightness.dark
                ? AppTheme.darkBackground
                : AppTheme.lightBackground,
            resizeToAvoidBottomInset: false,
            body: Column(
              children: [
                if (widget.isOfflineMode || isLocalMode)
                  Container(
                    width: double.infinity,
                    color: isLocalMode ? Colors.indigo : Colors.orange,
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 16,
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Row(
                        children: [
                          Icon(
                            isLocalMode
                                ? CupertinoIcons.folder_fill
                                : CupertinoIcons.wifi_slash,
                            color: Colors.white,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isLocalMode
                                  ? AppLocalizations.of(
                                      context,
                                    )!
                                      .localFilesModeBanner
                                  : AppLocalizations.of(
                                      context,
                                    )!
                                      .offlineModeBanner,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (isLocalMode)
                  Selector<LocalMusicService, (bool, double, String)>(
                    selector: (_, s) =>
                        (s.isScanning, s.scanProgress, s.scanStatus),
                    builder: (context, data, _) {
                      final (isScanning, progress, status) = data;
                      if (!isScanning) return const SizedBox.shrink();
                      return Container(
                        color: Theme.of(context)
                            .colorScheme
                            .primaryContainer
                            .withValues(alpha: 0.85),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                status,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            if (progress > 0)
                              Text(
                                '${(progress * 100).toStringAsFixed(0)}%',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                Expanded(
                  child: Stack(
                    children: [
                      Navigator(
                    key: NavigationHelper.mobileNavigatorKey,
                    onGenerateRoute: (settings) {
                      return MaterialPageRoute(
                        builder: (_) => SwipeableTabStack(
                          index: _tabNotifier,
                          onIndexChanged: _goToTab,
                          // v104: Suche ist kein Tab mehr (Vollbild).
                          children: _mobileTabs,
                        ),
                      );
                    },
                  ),
                      // v160: Auswahl-Leiste schwebt über allen Listen und
                      // bleibt beim Verlassen einer Wiedergabeliste stehen
                      // (nicht im Player-Tab).
                      Positioned(
                        left: 13,
                        right: 13,
                        bottom: 18, // v166
                        child: AnimatedBuilder(
                          animation: SongSelectionController.instance,
                          builder: (context, _) {
                            if (!SongSelectionController.instance.active ||
                                _currentIndex == 1) {
                              return const SizedBox.shrink();
                            }
                            return const SongSelectionBar();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                // v108: Nur dieser kleine Teil hängt an der Tastaturhöhe –
                // vorher wurde der ganze Hauptbildschirm bei jedem Frame der
                // Tastatur-Animation neu gebaut.
                // v109: Während das Such-Popup offen ist, bleibt die Leiste
                // stehen (liegt hinter der Tastatur) – spart ein komplettes
                // Neu-Layout aller Tabs beim Auf-/Zugehen der Tastatur.
                _KeyboardHidden(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // MiniPlayer entfernt: der "Player"-Tab in der
                      // Navigationsleiste übernimmt diese Rolle bereits.
                      liquidGlass
                          ? _buildGlassBottomNav(context)
                          : _buildBottomNav(context),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _handleBackButton() {
    final navigatorState = NavigationHelper.mobileNavigatorKey.currentState;
    if (navigatorState != null && navigatorState.canPop()) {
      navigatorState.pop();
      return;
    }

    // v178: offene Wiedergabeliste im Bibliotheks-Tab schließen.
    final libraryNav = NavigationHelper.libraryNavigatorKey.currentState;
    if (_currentIndex == NavigationHelper.libraryTabIndex &&
        libraryNav != null &&
        libraryNav.canPop()) {
      libraryNav.pop();
      return;
    }

    if (_currentIndex != 0) {
      _goToTab(0);
      return;
    }

    SystemNavigator.pop();
  }

  Widget _buildGlassBottomNav(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final l10n = AppLocalizations.of(context)!;

    final items = [
      (
        icon: Icons.queue_music_rounded, // v182
        activeIcon: Icons.queue_music_rounded,
        label: 'Warteschlange',
      ),
      (
        icon: CupertinoIcons.play_circle,
        activeIcon: CupertinoIcons.play_circle_fill,
        label: 'Player',
      ),
      (
        icon: Icons.library_music_outlined, // v137
        activeIcon: Icons.library_music_rounded,
        label: l10n.library,
      ),
      (
        icon: CupertinoIcons.search,
        activeIcon: CupertinoIcons.search,
        label: l10n.search,
      ),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(12, 4, 12, safeBottom > 0 ? safeBottom : 12),
      child: Container(
        height: 62,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xF018181A) : const Color(0xF5FFFFFF),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.08),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: List.generate(items.length, (idx) {
            final item = items[idx];
            final isSelected = _currentIndex == idx;
            return Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  final navigatorState =
                      NavigationHelper.mobileNavigatorKey.currentState;
                  navigatorState?.popUntil((route) => route.isFirst);

                  if (idx == 3) {
                    final now = DateTime.now();
                    if (now.difference(_lastSearchTap).inSeconds > 3) {
                      _searchTapCount = 0;
                    }
                    _searchTapCount++;
                    _lastSearchTap = now;
                    if (_searchTapCount >= 11) {
                      _searchTapCount = 0;
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const FantasyScreen(),
                        ),
                      );
                      return;
                    }
                    GlobalSearchScreen.open(context);
                    return;
                  } else {
                    _searchTapCount = 0;
                  }

                  _popLibraryIfReselected(idx);
                  _goToTab(idx);
                },
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 150),
                      child: Icon(
                        isSelected ? item.activeIcon : item.icon,
                        key: ValueKey(isSelected),
                        color: isSelected
                            ? accent
                            : (isDark ? Colors.white54 : Colors.black38),
                        size: 22,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.label,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w400,
                        color: isSelected
                            ? accent
                            : (isDark ? Colors.white54 : Colors.black38),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  /// Menü unten rechts (Drei-Punkte-Eintrag der Navigationsleiste).
  void _showMoreMenu(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: 'Menü',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (dialogContext, anim1, anim2) {
        void close() => Navigator.of(dialogContext).pop();
        return Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: EdgeInsets.only(
              right: 10,
              bottom: kBottomNavigationBarHeight + bottomInset + 8,
            ),
            child: Material(
              color: isDark ? AppTheme.darkElevated : Colors.white,
              elevation: 8,
              borderRadius: BorderRadius.circular(6),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: 240,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListMenuTile(
                      icon: Icons.equalizer_rounded,
                      title: 'Equalizer',
                      onTap: () {
                        close();
                        EqualizerScreen.open(context); // 1.24.0
                      },
                    ),
                    ListMenuTile(
                      icon: Icons.bedtime_outlined,
                      title: 'Schlummerfunktion',
                      onTap: () {
                        close();
                        showSleepTimerDialog(context);
                      },
                    ),
                    ListMenuTile(
                      icon: Icons.sync_rounded,
                      title: 'Scan',
                      onTap: () {
                        close();
                        _scanLibrary();
                      },
                    ),
                    ListMenuTile(
                      icon: Icons.settings_outlined,
                      title: 'Einstellungen',
                      onTap: () {
                        close();
                        // Vollbild: über dem Root-Navigator, also ohne die
                        // Navigationsleiste.
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute(
                              builder: (_) => const SettingsScreen()),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// "Scan": dasselbe wie "Neu laden" im Mehr-Menü von Alle Songs.
  Future<void> _scanLibrary() async {
    final library = Provider.of<LibraryProvider>(context, listen: false);
    final overlay = FloatingToast.overlayOf(context);
    void toast(String text) {
      if (overlay != null) FloatingToast.showOn(overlay, text);
    }

    toast('Bibliothek wird neu geladen ...');
    try {
      await library.reloadLibrary();
      toast('Bibliothek aktualisiert');
    } catch (_) {
      toast('Neu laden fehlgeschlagen');
    }
  }

  void _onBottomNavTap(int index) {
    if (index == 4) {
      _showMoreMenu(context);
      return;
    }
    final navigatorState = NavigationHelper.mobileNavigatorKey.currentState;
    navigatorState?.popUntil((route) => route.isFirst);

    if (index == 3) {
      final now = DateTime.now();
      if (now.difference(_lastSearchTap).inSeconds > 3) {
        _searchTapCount = 0;
      }
      _searchTapCount++;
      _lastSearchTap = now;
      if (_searchTapCount >= 11) {
        _searchTapCount = 0;
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const FantasyScreen()),
        );
        return;
      }
      // v104: Suche als Vollbild, von rechts hereinwischend.
      GlobalSearchScreen.open(context);
      return;
    } else {
      _searchTapCount = 0;
    }

    _popLibraryIfReselected(index);
    _goToTab(index);
  }

  /// Navigationsleiste in vier gleich große Felder: Alle Songs, Player,
  /// Bibliothek und ein viertes, das sich Suche und Drei-Punkte-Menü teilen.
  /// Keine Beschriftung, nur Symbole.
  Widget _buildBottomNav(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    // v123: aktiv = Weiß wie die Schrift „Deine Bibliothek“, inaktiv grau.
    final selectedColor = isDark ? Colors.white : Colors.black87;
    final unselectedColor =
        isDark ? const Color(0xFF6E6E73) : const Color(0xFF9E9E9E);
    // v123: Markierung immer rot (Akzent), nur beim Player-Tab weiß.
    final indicatorColor = _currentIndex == 1
        ? (isDark ? Colors.white : Colors.black87)
        : AppTheme.musicoletRed; // v125: Rot aus dem Screenshot
    const lineHeight = 1.5;

    // Breiten in Achteln der Leiste: 2 + 2 + 2 + (1 + 1).
    const flexes = [2, 2, 2, 1, 1];
    const indicatorLeft = [0, 2, 4, 6]; // je Tab
    const indicatorUnits = [2, 2, 2, 1];

    Widget cell(int index, IconData icon, IconData activeIcon) {
      final selected = index < 4 && _currentIndex == index;
      return Expanded(
        flex: flexes[index],
        child: InkResponse(
          onTap: () => _onBottomNavTap(index),
          child: SizedBox(
            height: kBottomNavigationBarHeight,
            child: Center(
              child: Icon(
                selected ? activeIcon : icon,
                size: 24,
                color: selected ? selectedColor : unselectedColor,
              ),
            ),
          ),
        ),
      );
    }

    final navColor = isDark ? AppTheme.navBarDark : Colors.white; // v125

    // Die Systemleiste (Zurück-Knopf usw.) bekommt dieselbe Farbe und keinen
    // automatisch aufgehellten Streifen (Kontrast-Erzwingung aus).
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        systemNavigationBarColor: navColor,
        systemNavigationBarDividerColor: navColor,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness:
            isDark ? Brightness.light : Brightness.dark,
      ),
      child: Material(
      color: navColor,
      child: SafeArea(
        top: false,
        child: Stack(
          children: [
            Row(
              children: [
                cell(0, Icons.queue_music_rounded, // v182
                    Icons.queue_music_rounded),
                cell(1, CupertinoIcons.play_circle,
                    CupertinoIcons.play_circle_fill),
                // v137: Bibliotheks-Symbol wie im Screenshot.
                cell(2, Icons.library_music_outlined,
                    Icons.library_music_rounded),
                cell(3, CupertinoIcons.search, CupertinoIcons.search),
                cell(4, Icons.more_vert_rounded, Icons.more_vert_rounded),
              ],
            ),
            // v123: grauer Trennstrich entfernt – nur noch die Markierung,
            // so breit wie das Feld des Tabs.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: lineHeight,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final unit = constraints.maxWidth / 8;
                  final tab = _currentIndex.clamp(0, 3);
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                        left: unit * indicatorLeft[tab],
                        width: unit * indicatorUnits[tab],
                        top: 0,
                        height: lineHeight,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          color: indicatorColor,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _VersionBadge extends StatelessWidget {
  final String label;
  final Color color;
  final bool bold;

  const _VersionBadge({
    required this.label,
    required this.color,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }
}

/// v108: Blendet [child] aus, solange die Tastatur offen ist. Baut sich nur
/// beim Wechsel offen/zu neu, nicht bei jedem Frame der Tastatur-Animation.
class _KeyboardHidden extends StatelessWidget {
  final Widget child;
  const _KeyboardHidden({required this.child});

  @override
  Widget build(BuildContext context) {
    return _KeyboardOpenBuilder(
      builder: (open) => ValueListenableBuilder<bool>(
        valueListenable: SongListSearchBar.popupOpen,
        builder: (_, popup, __) =>
            (open && !popup) ? const SizedBox.shrink() : child,
      ),
    );
  }
}

class _KeyboardOpenBuilder extends StatefulWidget {
  final Widget Function(bool open) builder;
  const _KeyboardOpenBuilder({required this.builder});

  @override
  State<_KeyboardOpenBuilder> createState() => _KeyboardOpenBuilderState();
}

class _KeyboardOpenBuilderState extends State<_KeyboardOpenBuilder>
    with WidgetsBindingObserver {
  bool _open = false;

  bool _readOpen() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return false;
    return views.first.viewInsets.bottom > 0;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open = _readOpen();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final open = _readOpen();
    if (open != _open && mounted) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_open);
}
