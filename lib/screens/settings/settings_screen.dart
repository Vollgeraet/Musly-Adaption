import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:musly/l10n/app_localizations.dart';

import 'settings_audio_tab.dart';
import 'settings_playback_tab.dart';
import 'settings_storage_tab.dart';
import 'settings_server_tab.dart';
import 'settings_display_tab.dart';
import 'settings_about_tab.dart';
import 'settings_advanced_tab.dart';
import 'settings_search.dart';
import 'local_music/local_music_pages.dart';
import '../player/now_playing_settings_screen.dart';

import 'package:musly/theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  int _selectedIndex = 0;

  // 1.37.0: Suche in den Einstellungen.
  bool _searching = false;
  final _query = TextEditingController();
  final _tabKeys = List.generate(7, (_) => GlobalKey());

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  bool get _isDesktop {
    if (kIsWeb) return false;
    return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 7, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {
          _selectedIndex = _tabController.index;
        });
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _query.dispose();
    super.dispose();
  }

  void _closeSearch() {
    _query.clear();
    setState(() => _searching = false);
  }

  Future<void> _openHit(SettingsHit hit) async {
    FocusScope.of(context).unfocus();
    _closeSearch();
    final tab = hit.page.tab;
    final GlobalKey key;
    if (tab != null) {
      key = _tabKeys[tab];
      setState(() => _selectedIndex = tab);
      _tabController.animateTo(tab);
    } else {
      key = GlobalKey();
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => KeyedSubtree(key: key, child: hit.page.page),
          ),
        ),
      );
    }
    // Warten, bis Seitenwechsel und Tastatur fertig sind.
    await Future<void>.delayed(const Duration(milliseconds: 420));
    final root = key.currentContext;
    if (root != null && root.mounted) await revealSetting(root, hit);
  }

  /// "Einstellungen" mit der Lupe direkt daneben, oder das Suchfeld.
  AppBar _appBar(AppLocalizations l10n, {PreferredSizeWidget? bottom}) {
    final background = _isDark
        ? AppTheme.darkBackground
        : AppTheme.lightBackground;
    final color = _isDark ? Colors.white : Colors.black;
    final line = UnderlineInputBorder(
      borderSide: BorderSide(color: color.withValues(alpha: 0.25)),
    );
    return AppBar(
      leading: _searching
          ? IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: _closeSearch,
            )
          : null,
      title: _searching
          ? TextField(
              controller: _query,
              autofocus: true,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              cursorColor: Theme.of(context).colorScheme.primary,
              style: TextStyle(fontSize: 18, color: color),
              decoration: InputDecoration(
                hintText: 'Einstellungen durchsuchen…',
                hintStyle: TextStyle(
                  fontSize: 18,
                  color: color.withValues(alpha: 0.5),
                ),
                filled: false,
                enabledBorder: line,
                focusedBorder: line,
              ),
            )
          : Row(
              children: [
                Flexible(
                  child: Text(
                    l10n.settingsTitle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Einstellungen durchsuchen',
                  icon: const Icon(Icons.search_rounded),
                  onPressed: () => setState(() => _searching = true),
                ),
              ],
            ),
      actions: [
        if (_searching)
          IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () =>
                _query.text.isEmpty ? _closeSearch() : _query.clear(),
          ),
      ],
      centerTitle: false,
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      bottom: _searching ? null : bottom,
    );
  }

  /// Zurück schließt zuerst die Suche.
  Widget _withSearch(List<SettingsSearchPage> pages, Widget body) => PopScope(
    canPop: !_searching,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _closeSearch();
    },
    child: Stack(
      children: [
        Positioned.fill(child: body),
        if (_searching)
          Positioned.fill(
            child: ValueListenableBuilder(
              valueListenable: _query,
              builder: (context, query, _) => SettingsSearchResults(
                pages: pages,
                query: query.text,
                onSelected: _openHit,
                onDismiss: _closeSearch,
              ),
            ),
          ),
      ],
    ),
  );

  /// 1.34.1: Kein Reiter ist schmaler als [atLeast]. Dessen Schriftzug liegt
  /// unsichtbar dahinter und hält die Breite, bei jeder Schriftgröße. Fett,
  /// weil der gewählte Reiter fett ist und sonst doch etwas breiter wäre.
  Widget _tabLabel(String text, {required String atLeast}) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Visibility(
          visible: false,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: Text(
            atLeast,
            softWrap: false,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Text(text, softWrap: false),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    final tabs = [
      (icon: CupertinoIcons.paintbrush, text: l10n.tabDisplay),
      (icon: CupertinoIcons.music_note_2, text: 'Audio'),
      (icon: CupertinoIcons.folder, text: l10n.tabStorage),
      (icon: CupertinoIcons.play_circle, text: l10n.tabPlayback),
      (icon: CupertinoIcons.cloud, text: l10n.tabServer),
      (icon: CupertinoIcons.slider_horizontal_3, text: 'Erweitert'),
      (icon: CupertinoIcons.info, text: l10n.tabAbout),
    ];

    final tabViews = const [
      SettingsDisplayTab(),
      SettingsAudioTab(),
      SettingsStorageTab(),
      SettingsPlaybackTab(),
      SettingsServerTab(),
      SettingsAdvancedTab(),
      SettingsAboutTab(),
    ];

    final searchPages = [
      for (var i = 0; i < tabs.length; i++)
        SettingsSearchPage([tabs[i].text], tabs[i].icon, tabViews[i], tab: i),
      // Unterseiten; ihre Symbole sind die der Tabs, in denen sie liegen.
      SettingsSearchPage(
        [tabs[5].text, 'Erweitertes Mischen'],
        tabs[5].icon,
        const GroupOrderPage(),
      ),
      SettingsSearchPage(
        [tabs[2].text, 'Erweitert'],
        tabs[2].icon,
        const LocalAdvancedScreen(),
      ),
      SettingsSearchPage(
        [tabs[2].text, 'Extra-Infos in den Tags verstecken'],
        tabs[2].icon,
        const HideTagExtrasScreen(),
      ),
      const SettingsSearchPage(
        ['Player', 'Aktuelle Wiedergabe'],
        CupertinoIcons.music_note,
        NowPlayingSettingsScreen(),
      ),
    ];
    final keyedTabs = [
      for (var i = 0; i < tabViews.length; i++)
        KeyedSubtree(key: _tabKeys[i], child: tabViews[i]),
    ];

    if (_isDesktop) {
      return Scaffold(
        backgroundColor: _isDark
            ? AppTheme.darkBackground
            : AppTheme.lightBackground,
        appBar: _appBar(l10n),
        body: _withSearch(
          searchPages,
          Row(
            children: [
              Container(
                width: 250,
                decoration: BoxDecoration(
                  border: Border(
                    right: BorderSide(
                      color: Theme.of(context).dividerColor
                          .withValues(alpha: 0.1),
                    ),
                  ),
                ),
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  itemCount: tabs.length,
                  itemBuilder: (context, index) {
                    final isSelected = _selectedIndex == index;
                    return ListTile(
                      leading: Icon(
                        tabs[index].icon,
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : (_isDark ? Colors.white70 : Colors.black87),
                      ),
                      title: Text(
                        tabs[index].text,
                        style: TextStyle(
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : (_isDark ? Colors.white : Colors.black),
                        ),
                      ),
                      selected: isSelected,
                      selectedTileColor: Theme.of(context).colorScheme.primary
                          .withValues(alpha: 0.1),
                      onTap: () {
                        setState(() => _selectedIndex = index);
                        _tabController.animateTo(index);
                      },
                    );
                  },
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: keyedTabs
                      .map(
                        (v) => Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 800),
                            child: v,
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _isDark
          ? AppTheme.darkBackground
          : AppTheme.lightBackground,
      appBar: _appBar(
        l10n,
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: Theme.of(context).colorScheme.primary,
          labelColor: Theme.of(context).colorScheme.primary,
          unselectedLabelColor: _isDark
              ? AppTheme.darkSecondaryText
              : AppTheme.lightSecondaryText,
          labelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          unselectedLabelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
          tabs: tabs
              .map(
                (t) => Tab(
                  icon: Icon(t.icon, size: 20),
                  child: _tabLabel(t.text, atLeast: l10n.tabServer),
                ),
              )
              .toList(),
        ),
      ),
      body: _withSearch(
        searchPages,
        TabBarView(controller: _tabController, children: keyedTabs),
      ),
    );
  }
}
