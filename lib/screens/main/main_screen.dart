import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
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
import 'package:musly/services/advanced_settings.dart';
import 'package:musly/services/home_widget_service.dart';
import 'package:musly/models/song.dart';
import 'package:musly/screens/settings/local_music/local_music_ui.dart';
import 'package:musly/widgets/modals/playlist_picker_dialog.dart';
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

/// 1.40.0: Esc oder Alt+Links am PC.
class _BackIntent extends Intent {
  const _BackIntent();
}

/// Tastenkürzel, das beim Tippen in ein Textfeld nicht gilt.
abstract class _HotkeyAction<T extends Intent> extends Action<T> {
  @override
  bool isEnabled(T intent) {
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
}

class _BackAction extends _HotkeyAction<_BackIntent> {
  @override
  Object? invoke(_BackIntent intent) {
    _desktopBack();
    return null;
  }
}

/// Beendet die Mehrfachauswahl oder schließt die oberste Seite.
void _desktopBack() {
  final selection = SongSelectionController.instance;
  if (selection.active) return selection.end();
  NavigationHelper.desktopNavigatorKey.currentState?.maybePop();
}

class _PlayPauseAction extends _HotkeyAction<PlayPauseIntent> {
  final BuildContext context;
  _PlayPauseAction(this.context);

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
    var t = PlayerUiSettingsService().startTab;
    // 1.40.4: Am PC gibt es weder den Player-Tab noch die Bibliothek.
    if (NavigationHelper.isDesktop) t = 0;
    PlayerUiSettingsService().nowPlayingVisible.value = t == 1; // v146
    return t;
  }();

  /// Spiegelt [_currentIndex] für die wischbare Tab-Ansicht (Mobil).
  late final ValueNotifier<int> _tabNotifier =
      ValueNotifier<int>(_currentIndex);

  /// 1.33.0: Ein Homescreen-Widget wurde angetippt.
  void _openWidgetPage(String page) {
    if (!mounted) return;
    // Offene Seiten und Fenster würden den Player verdecken.
    Navigator.of(context, rootNavigator: true)
        .popUntil((route) => route.isFirst);
    _goToTab(page == 'queue' ? 0 : 1);
    final song = context.read<PlayerProvider>().currentSong;
    if (page == 'playlist' && song != null) {
      PlaylistPickerDialog.show(context, song);
    }
  }

  /// 1.35.0: zuletzt geöffnete Tabs für die Zurück-Taste, neueste hinten.
  final List<int> _tabHistory = [];
  DateTime? _lastExitPress;

  void _goToTab(int index) {
    if (_currentIndex != index) {
      _tabHistory
        ..remove(_currentIndex)
        ..add(_currentIndex);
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
  // 0 = Alle Songs, 3 = Suche; 1 (Player) und 2 (Bibliothek) gibt es nur am
  // Handy.
  final List<Widget> _screens = const [
    AllSongsTab(),
    SizedBox.shrink(),
    SizedBox.shrink(),
    SearchScreen(),
  ];

  @override
  void dispose() {
    if (_isDesktop) HardwareKeyboard.instance.removeHandler(_onMediaKey);
    HomeWidgetService.instance.stopListeningForPages();
    UsageTimeService().disposeService();
    _tabNotifier.dispose();
    super.dispose();
  }

  final _sidebarObserver = SidebarPageObserver();

  /// 1.40.4: Medientasten der Tastatur. Meist fängt der Desktop sie ab und
  /// steuert Musly über die Mediensteuerung, dann kommt hier nichts an.
  bool _onMediaKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final player = Provider.of<PlayerProvider>(context, listen: false);
    final Future<void> Function() action;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.mediaPlayPause:
      case LogicalKeyboardKey.mediaPlay:
      case LogicalKeyboardKey.mediaPause:
        action = player.togglePlayPause;
      case LogicalKeyboardKey.mediaStop:
        action = player.stop;
      case LogicalKeyboardKey.mediaTrackNext:
        action = player.skipNext;
      case LogicalKeyboardKey.mediaTrackPrevious:
        action = player.skipPrevious;
      default:
        return false;
    }
    unawaited(action());
    return true;
  }

  @override
  void initState() {
    super.initState();

    if (_isDesktop) HardwareKeyboard.instance.addHandler(_onMediaKey);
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

      HomeWidgetService.instance.listenForPages(_openWidgetPage);

      playerProvider.onAskSameName = _askSameName;
      playerProvider.onAskResume = (song, position) =>
          unawaited(_askResume(playerProvider, song, position));
      unawaited(_playOnStart(playerProvider));

      playerProvider.onNotice = (message) {
        if (mounted) FloatingToast.show(context, message);
      };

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
          localMusicService.scanOnStart();
        }
      } else {
        libraryProvider.setLocalOnlyMode(false);
        libraryProvider.setServerOfflineMode(widget.isOfflineMode);
        libraryProvider.initialize();
        // 1.29.0: zusammengeführte lokale Musik samt automatischem Scan.
        libraryProvider.restoreLocalMerge(LocalMusicService());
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
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        Navigator(
                          key: NavigationHelper.desktopNavigatorKey,
                          observers: [_sidebarObserver],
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
                        // 1.40.0: Mehrfachauswahl wie am Handy.
                        Positioned(
                          left: 13,
                          right: 13,
                          bottom: 18,
                          child: Center(
                            heightFactor: 1,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 420),
                              child: AnimatedBuilder(
                                animation: SongSelectionController.instance,
                                builder: (context, _) => SongSelectionBarHost(
                                  visible:
                                      SongSelectionController.instance.active,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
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
          const SingleActivator(LogicalKeyboardKey.escape): const _BackIntent(),
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
              const _BackIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            PlayPauseIntent: _PlayPauseAction(context),
            _BackIntent: _BackAction(),
          },
          child: Focus(
            autofocus: true,
            // Zurück-Taste an der Maus
            child: Listener(
              onPointerDown: (event) {
                if (event.buttons & kBackMouseButton != 0) _desktopBack();
              },
              child: content,
            ),
          ),
        ),
      );
    }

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
              // 1.37.0: von unten nach oben zeichnen, damit die Auswahl-Leiste
              // beim Hereinfahren über der Navigationsleiste liegt.
              verticalDirection: VerticalDirection.up,
              children: <Widget>[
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
                    clipBehavior: Clip.none,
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
                          builder: (context, _) => SongSelectionBarHost(
                            visible: SongSelectionController.instance.active &&
                                _currentIndex != 1,
                          ),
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
                      _buildBottomNav(context),
                    ],
                  ),
                ),
              ].reversed.toList(),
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

    // 1.35.0: Tab "Erweitert"
    final settings = AdvancedSettings.instance;
    switch (settings.backAction) {
      case BackAction.firstTab:
        if (_currentIndex != 0) return _goToTab(0);
      case BackAction.nowPlaying:
        if (_currentIndex != 1) return _goToTab(1);
      case BackAction.history:
        _tabHistory.remove(_currentIndex);
        if (_tabHistory.isNotEmpty) {
          final previous = _tabHistory.removeLast();
          _goToTab(previous);
          // Der gerade verlassene Tab gehört nicht in den Verlauf, sonst
          // ginge es ewig hin und her.
          _tabHistory.removeLast();
          return;
        }
    }

    final now = DateTime.now();
    final last = _lastExitPress;
    if (settings.confirmExit &&
        (last == null || now.difference(last) > const Duration(seconds: 2))) {
      _lastExitPress = now;
      FloatingToast.show(context, 'Zum Beenden noch einmal Zurück drücken');
      return;
    }
    _lastExitPress = null;
    SystemNavigator.pop();
  }

  static bool _startedOnce = false;

  /// "Wiedergabe beim App-Start", einmal je Start der App.
  Future<void> _playOnStart(PlayerProvider player) async {
    if (_startedOnce) return;
    _startedOnce = true;
    if (!AdvancedSettings.instance.playOnStart) return;
    await player.restored;
    if (!mounted || player.currentSong == null || player.isPlaying) return;
    await player.play();
  }

  Route<void>? _resumeDialog;

  Future<void> _askResume(
      PlayerProvider player, Song song, Duration position) async {
    if (!mounted) return;
    // Beim schnellen Überspringen soll sich nichts stapeln.
    final old = _resumeDialog;
    if (old != null && old.isActive) old.navigator?.removeRoute(old);

    String two(int v) => v.toString().padLeft(2, '0');
    final h = position.inHours, m = position.inMinutes % 60;
    final time = h > 0
        ? '$h:${two(m)}:${two(position.inSeconds % 60)}'
        : '$m:${two(position.inSeconds % 60)}';
    final route = DialogRoute<void>(
      context: context,
      builder: (context) => LocalDialog(
        title: 'Bei $time weitermachen?',
        actions: [
          LocalTextButton('Von vorn',
              onPressed: () => Navigator.of(context).pop()),
          LocalTextButton('Weitermachen', onPressed: () {
            Navigator.of(context).pop();
            if (player.currentSong?.id == song.id) player.seek(position);
          }),
        ],
        child: Text('„${song.title}“ hast du beim letzten Mal nicht zu Ende '
            'gehört.', style: LocalUi.of(context).style(15)),
      ),
    );
    _resumeDialog = route;
    await Navigator.of(context, rootNavigator: true).push(route);
    if (_resumeDialog == route) _resumeDialog = null;
  }

  Future<SameNameQueue?> _askSameName(String name) async {
    if (!mounted) return null;
    return showDialog<SameNameQueue>(
      context: context,
      builder: (context) => LocalDialog(
        title: 'Es gibt schon eine Warteschlange „$name“',
        actions: const [],
        child: Column(
          children: [
            for (final action in SameNameQueue.values)
              if (action != SameNameQueue.ask)
                LocalChoiceRow(
                  label: action.label,
                  selected: false,
                  radio: true,
                  onTap: () => Navigator.of(context).pop(action),
                ),
          ],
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
    // v123: Markierung in der Akzentfarbe, nur beim Player-Tab weiß.
    final indicatorColor = _currentIndex == 1
        ? (isDark ? Colors.white : Colors.black87)
        : theme.colorScheme.primary;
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
