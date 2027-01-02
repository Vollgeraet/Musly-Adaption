import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../screens/detail/album_screen.dart';
import '../screens/detail/artist_screen.dart';
import '../screens/detail/genre_screen.dart';
import '../screens/detail/playlist_screen.dart';
import '../screens/media/album_collection_screen.dart';
import '../screens/media/song_collection_screen.dart';
import '../screens/settings/settings_screen.dart';

/// 1.40.4: Merkt sich, welche Seite der Seitenleiste am PC gerade offen ist.
class SidebarPageObserver extends NavigatorObserver {
  final List<Route<dynamic>> _stack = [];

  void _update() {
    String? key;
    for (final route in _stack) {
      final name = route.settings.name;
      if (name != null && name.startsWith(NavigationHelper.singlePrefix)) {
        key = name.substring(NavigationHelper.singlePrefix.length);
      }
    }
    // Der Navigator kann mitten im Aufbau der Oberfläche melden.
    scheduleMicrotask(() => NavigationHelper.sidebarPage.value = key);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    _update();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _update();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _update();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (i >= 0) _stack.removeAt(i);
    if (newRoute != null) _stack.insert(i < 0 ? _stack.length : i, newRoute);
    _update();
  }
}

class NavigationHelper {
  static const singlePrefix = 'single:';

  /// Schlüssel der offenen Seite aus [openSingle], null = ein Tab.
  static final ValueNotifier<String?> sidebarPage = ValueNotifier(null);

  static final GlobalKey<NavigatorState> mobileNavigatorKey =
      GlobalKey<NavigatorState>();
  static final GlobalKey<NavigatorState> desktopNavigatorKey =
      GlobalKey<NavigatorState>();

  static final ValueNotifier<bool> isDesktopQueueOpen = ValueNotifier<bool>(
    false,
  );
  static final ValueNotifier<bool> isDesktopLyricsOpen = ValueNotifier<bool>(
    false,
  );

  static void toggleDesktopQueue() {
    isDesktopQueueOpen.value = !isDesktopQueueOpen.value;
    if (isDesktopQueueOpen.value) {
      isDesktopLyricsOpen.value = false;
    }
  }

  static void toggleDesktopLyrics() {
    isDesktopLyricsOpen.value = !isDesktopLyricsOpen.value;
    if (isDesktopLyricsOpen.value) {
      isDesktopQueueOpen.value = false;
    }
  }

  static bool get isDesktop {
    if (kIsWeb) return false;
    return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  }

  /// v178: Eigener Navigator für den Bibliotheks-Tab (Mobil). Dort
  /// geöffnete Wiedergabelisten bleiben im Tab liegen, auch wenn man in den
  /// Player wechselt, und sind beim Zurückwischen wieder da.
  static final GlobalKey<NavigatorState> libraryNavigatorKey =
      GlobalKey<NavigatorState>();
  static const int libraryTabIndex = 2;

  /// Aktueller Tab der Navigationsleiste (Mobil), gesetzt vom MainScreen.
  static int mobileTab = 0;

  static GlobalKey<NavigatorState> get navigatorKey {
    if (isDesktop) return desktopNavigatorKey;
    if (mobileTab == libraryTabIndex &&
        libraryNavigatorKey.currentState != null) {
      return libraryNavigatorKey;
    }
    return mobileNavigatorKey;
  }

  static Widget? _currentTopWidget;
  static int _lastPushTimestamp = 0;

  static bool _isSamePage(Widget a, Widget? b) {
    if (b == null) return false;
    if (a.runtimeType != b.runtimeType) return false;

    if (a is AlbumScreen && b is AlbumScreen) {
      return a.albumId == b.albumId;
    }
    if (a is PlaylistScreen && b is PlaylistScreen) {
      return a.playlistId == b.playlistId;
    }
    if (a is ArtistScreen && b is ArtistScreen) {
      return a.artistId == b.artistId;
    }
    if (a is GenreScreen && b is GenreScreen) {
      return a.genre == b.genre;
    }
    if (a is SongCollectionScreen && b is SongCollectionScreen) {
      return a.type == b.type && a.customTitle == b.customTitle;
    }
    if (a is AlbumCollectionScreen && b is AlbumCollectionScreen) {
      return a.type == b.type && a.customTitle == b.customTitle;
    }
    return true;
  }

  static Future<T?> push<T>(BuildContext context, Widget page) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_isSamePage(page, _currentTopWidget) ||
        (now - _lastPushTimestamp < 350 &&
            page.runtimeType == _currentTopWidget?.runtimeType)) {
      return Future.value(null);
    }

    _currentTopWidget = page;
    _lastPushTimestamp = now;

    final nav = navigatorKey.currentState;
    final route = MaterialPageRoute<T>(
      builder: (_) => page,
      settings: RouteSettings(
        name: page.runtimeType.toString(),
        arguments: page,
      ),
    );

    final future = nav != null
        ? nav.push<T>(route)
        : Navigator.of(context).push<T>(route);

    return future.then((res) {
      if (_currentTopWidget == page) {
        _currentTopWidget = null;
      }
      return res;
    });
  }

  /// 1.40.1: Seiten, die am PC höchstens einmal offen sind.
  static final Map<String, Route<void>> _single = {};
  static String? _lastSingle;
  static int _lastSingleTime = 0;

  /// Öffnet [page] im Inhaltsbereich am PC. Ist die Seite mit diesem [key]
  /// schon offen, wird sie neu geladen, statt eine zweite darüberzulegen.
  static void openSingle(String key, Widget page) {
    final nav = desktopNavigatorKey.currentState;
    if (nav == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final doubleClick = key == _lastSingle && now - _lastSingleTime < 400;
    _lastSingle = key;
    _lastSingleTime = now;
    if (doubleClick) return;

    final settings = RouteSettings(name: '$singlePrefix$key');
    final open = _single[key];
    if (open != null && open.isActive) {
      nav.popUntil((route) => route == open);
      final route = PageRouteBuilder<void>(
        settings: settings,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => page,
      );
      _single[key] = route;
      nav.pushReplacement<void, void>(route);
    } else {
      final route = MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => page,
      );
      _single[key] = route;
      nav.push<void>(route);
    }
    _currentTopWidget = null;
  }

  static void openSettings(BuildContext context) {
    if (isDesktop) {
      openSingle('settings', const SettingsScreen());
    } else {
      push<void>(context, const SettingsScreen());
    }
  }

  static Future<T?> pushRoute<T>(BuildContext context, Route<T> route) {
    final nav = navigatorKey.currentState;
    if (nav != null) {
      return nav.push<T>(route);
    }
    return Navigator.of(context).push<T>(route);
  }

  static void pop<T>(BuildContext context, [T? result]) {
    _currentTopWidget = null;
    final nav = navigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.pop<T>(result);
    } else {
      Navigator.of(context).pop<T>(result);
    }
  }

  static void popUntil(
    BuildContext context,
    bool Function(Route<dynamic>) predicate,
  ) {
    _currentTopWidget = null;
    final nav = navigatorKey.currentState;
    if (nav != null) {
      nav.popUntil(predicate);
    } else {
      Navigator.of(context).popUntil(predicate);
    }
  }

  static void Function(int)? _onTabChanged;

  static void registerTabChangeCallback(void Function(int) callback) {
    _onTabChanged = callback;
  }

  static void switchToTab(int index) {
    // 1.40.1: Am PC gibt es keinen Vollbild-Player, die Leiste unten reicht.
    if (isDesktop && index == 1) return;
    // Wichtig: Wenn gerade ein Detail-Screen (z. B. eine Playlist) über
    // den globalen Navigator gepusht ist, liegt er ÜBER dem MainScreen
    // und verdeckt ihn komplett. Ohne diesen popUntil ändert sich zwar
    // intern der Tab-Index, sichtbar wird das aber erst, wenn man
    // manuell zurücknavigiert - das war der gemeldete Bug.
    // v178: nur den gemeinsamen Navigator leeren – der Bibliotheks-Tab
    // behält seine offene Wiedergabeliste.
    final nav =
        (isDesktop ? desktopNavigatorKey : mobileNavigatorKey).currentState;
    if (nav != null) {
      nav.popUntil((route) => route.isFirst);
    }
    _currentTopWidget = null;
    _onTabChanged?.call(index);
  }

  /// Wie [push], aber ohne Übergangsanimation (sofortiger Wechsel) -
  /// z. B. für das Öffnen einer Wiedergabeliste, die instant erscheinen
  /// soll statt mit der Standard-Slide-Transition.
  static Future<T?> pushInstant<T>(BuildContext context, Widget page) {
    _currentTopWidget = page;
    _lastPushTimestamp = DateTime.now().millisecondsSinceEpoch;

    final nav = navigatorKey.currentState;
    final route = PageRouteBuilder<T>(
      settings: RouteSettings(
        name: page.runtimeType.toString(),
        arguments: page,
      ),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => page,
    );

    final future = nav != null
        ? nav.push<T>(route)
        : Navigator.of(context).push<T>(route);

    return future.then((res) {
      if (_currentTopWidget == page) {
        _currentTopWidget = null;
      }
      return res;
    });
  }
}
