import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/song.dart';
import '../../providers/providers.dart';
import '../../l10n/app_localizations.dart';
import '../../screens/media/all_songs_settings_screen.dart';
import '../../services/player_ui_settings_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/song_sorting.dart';
import 'floating_panel.dart';
import 'song_more_icon.dart';
import 'queue_source_name.dart';

/// Gemeinsame Kopfzeile für alle Titellisten ("Alle Titel", Wiedergabe-
/// listen, ...): Titel links + Einstellungen-Zahnrad (schaltet die
/// Suchleiste), darunter Titelanzahl + Gesamtdauer, Trennstrich, darunter
/// rechtsbündig Zufall / Sortieren / Mehr.
class SongListHeader extends StatelessWidget {
  final String title;
  final int songCount;
  final Duration totalDuration;
  final VoidCallback onRandom;
  final VoidCallback onSort;
  final VoidCallback onMore;

  /// Optionale zusätzliche Icons links neben "Zufall" (z. B. Download).
  final List<Widget> extraActions;

  /// Wenn gesetzt, ersetzt diese Leiste die Aktions-Icons (z. B. im
  /// Auswahlmodus einer Playlist).
  final Widget? replacementActionBar;

  /// 1.23.15: Wenn gesetzt, steht links neben dem Titel ein Zurück-Pfeil.
  final VoidCallback? onBack;

  const SongListHeader({
    super.key,
    required this.title,
    required this.songCount,
    required this.totalDuration,
    required this.onRandom,
    required this.onSort,
    required this.onMore,
    this.extraActions = const [],
    this.replacementActionBar,
    this.onBack,
  });

  static const _titleUp = 13.0;
  static const _countUp = 2.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    // v129: Symbole im Listenkopf weiß statt in der Akzentfarbe.
    final iconColor = isDark ? Colors.white : Colors.black87;

    // 1.37.4: Titel und Zahnrad sitzen 13 höher als ursprünglich, die
    // Titelanzahl 2, die Knöpfe 3, die Trennlinie wie ursprünglich.
    final top =
        math.max(0.0, MediaQuery.paddingOf(context).top + 8 - _titleUp);

    return SafeArea(
      top: false,
      bottom: false,
      child: IconTheme.merge(
        data: IconThemeData(color: iconColor),
        child: Padding(
        padding: EdgeInsets.fromLTRB(16, top, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (onBack != null)
                  IconButton(
                    tooltip: 'Zurück',
                    onPressed: onBack,
                    padding: EdgeInsets.zero,
                    alignment: Alignment.centerLeft,
                    // Pfeil bündig am linken Rand, Name direkt daneben.
                    style: IconButton.styleFrom(
                      minimumSize: const Size(34, 48),
                      fixedSize: const Size(34, 48),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(Icons.arrow_back_rounded,
                        size: 26, color: iconColor),
                  ),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.settings_outlined, color: iconColor),
                  onPressed: () {
                    Navigator.of(context, rootNavigator: true).push(
                      MaterialPageRoute(
                        builder: (_) => const AllSongsSettingsScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 2 + _titleUp - _countUp),
            Text(
              '${AppLocalizations.of(context)!.songsCount(songCount)} • ${FormatUtils.formatDurationSummary(totalDuration)}',
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? AppTheme.darkSecondaryText
                    : AppTheme.lightSecondaryText,
              ),
            ),
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: isDark ? AppTheme.darkDivider : AppTheme.lightDivider,
            ),
            const SizedBox(height: 1),
            replacementActionBar ??
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ...extraActions,
                    IconButton(
                      icon: Icon(Icons.shuffle_rounded, color: iconColor),
                      tooltip: 'Zufälligen Titel abspielen',
                      onPressed: onRandom,
                    ),
                    IconButton(
                      icon: Icon(Icons.sort_rounded, color: iconColor),
                      tooltip: 'Sortieren',
                      onPressed: onSort,
                    ),
                    IconButton(
                      // v137: gleiches Quadrat-Symbol wie bei den Songs.
                      icon: SongMoreIcon(size: 24, color: iconColor),
                      tooltip: 'Mehr',
                      onPressed: onMore,
                    ),
                  ],
                ),
          ],
        ),
      ),
      ),
    );
  }
}

/// v106: Ein Treffer im Such-Popup.
class SearchSuggestion {
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  const SearchSuggestion(
      {required this.title, this.subtitle, required this.onTap});
}

typedef SearchSuggestionsBuilder = List<SearchSuggestion> Function(
    String query);

/// v106: Standard-Treffer für Song-Listen (Titel, Interpret, Album).
/// Antippen spielt den Song im Kontext der ganzen Liste.
List<SearchSuggestion> songSearchSuggestions(
    BuildContext context, List<Song> songs, String q) {
  final out = <SearchSuggestion>[];
  final queueName = QueueSourceName.read(context); // v182
  for (var i = 0; i < songs.length; i++) {
    final s = songs[i];
    if (s.searchText.toLowerCase().contains(q) ||
        (s.artist?.toLowerCase().contains(q) ?? false) ||
        (s.album?.toLowerCase().contains(q) ?? false)) {
      final index = i;
      out.add(SearchSuggestion(
        title: s.title,
        subtitle: s.artist,
        onTap: () => Provider.of<PlayerProvider>(context, listen: false)
            .playSong(s,
                playlist: songs, startIndex: index, queueName: queueName),
      ));
      if (out.length >= 100) break;
    }
  }
  return out;
}

/// Such-Zeile direkt über der Navigationsleiste. Ein-/ausblendbar über
/// die Einstellung (Zahnrad in [SongListHeader]).
class SongListSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String hintText;

  /// v106: Liefert die Treffer, die im Popup unter dem Suchfeld stehen.
  final SearchSuggestionsBuilder? suggestions;

  /// Standardmäßig false: Jeder Screen, der diese Suchleiste verwendet,
  /// läuft über denselben "mobileNavigatorKey"-Navigator oberhalb der
  /// Navigationsleiste. Nur auf true setzen, wenn ein Screen nachweislich
  /// über einen echten Vollbild-Navigator angezeigt wird.
  final bool applySafeArea;

  const SongListSearchBar({
    super.key,
    required this.controller,
    required this.onChanged,
    this.hintText = 'In dieser Liste suchen...',
    this.suggestions,
    this.applySafeArea = false,
  });

  /// v109: true, solange ein Such-Popup offen ist (die Navigationsleiste
  /// bleibt dann stehen statt beim Tastatur-Öffnen zu verschwinden).
  static final ValueNotifier<bool> popupOpen = ValueNotifier(false);

  /// Such-Popup: blendet in der Bildschirmmitte ein, fährt mit der
  /// Tastatur nach oben. Erstes Zurück schließt die Tastatur (Popup fährt
  /// zurück in die Mitte), zweites Zurück schließt das Popup.
  Future<void> _openPopup(BuildContext context) async {
    if (popupOpen.value) return;
    popupOpen.value = true;
    await showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: 'Suche schließen',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 100),
      pageBuilder: (ctx, _, __) => _SearchPopup(
        controller: controller,
        hintText: hintText,
        suggestions: suggestions,
      ),
      transitionBuilder: (ctx, anim, _, child) => FadeTransition(
        opacity: CurvedAnimation(
            parent: anim, curve: Curves.easeOut, reverseCurve: Curves.easeIn),
        child: child,
      ),
    );
    popupOpen.value = false;
    // Die Hintergrundliste bleibt ungefiltert; das Popup startet beim
    // nächsten Mal leer.
    controller.clear();
    onChanged('');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    // 40 px hohe, durchgehend graue Leiste, oben 1 px graue Linie.
    final barColor =
        isDark ? AppTheme.darkSurface : Colors.grey.withValues(alpha: 0.1);
    final lineColor = isDark ? Colors.white24 : Colors.black26;
    return ValueListenableBuilder<bool>(
      valueListenable: PlayerUiSettingsService().showListSearchBarNotifier,
      builder: (context, showSearchBar, _) {
        if (!showSearchBar) return const SizedBox.shrink();
        final bar = Material(
          color: barColor,
          child: InkWell(
            // v109: Schon beim Aufsetzen des Fingers öffnen – die Tastatur
            // startet so früher als beim Loslassen.
            onTapDown: (_) => _openPopup(context),
            onTap: () {},
            child: Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: lineColor, width: 1)),
              ),
              height: 41, // 1 px Linie + 40 px Leiste
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Icon(Icons.search_rounded,
                      size: 20, color: theme.hintColor),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      hintText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, color: theme.hintColor),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        return applySafeArea ? SafeArea(top: false, child: bar) : bar;
      },
    );
  }
}

class _SearchPopup extends StatefulWidget {
  final TextEditingController controller;
  final String hintText;
  final SearchSuggestionsBuilder? suggestions;

  const _SearchPopup({
    required this.controller,
    required this.hintText,
    required this.suggestions,
  });

  @override
  State<_SearchPopup> createState() => _SearchPopupState();
}

class _SearchPopupState extends State<_SearchPopup> {
  /// Zuletzt gesehene volle Tastaturhöhe – damit das Popup beim nächsten
  /// Öffnen sofort (und schneller als die Tastatur) an seinen Platz fährt.
  static double _knownKeyboard = 0;
  static const _kbPrefKey = 'search_popup_keyboard_height';

  final FocusNode _focus = FocusNode();
  double _prevInset = 0;
  bool _kbDirty = false;
  // v107: Tastatur wird sofort angefordert, das Popup steht direkt an
  // seinem Platz über der Tastatur (keine Verzögerung, kein Hinfahren).
  bool _keyboardUp = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    if (_knownKeyboard == 0) {
      SharedPreferences.getInstance().then((p) {
        final v = p.getDouble(_kbPrefKey) ?? 0;
        if (v > _knownKeyboard && mounted) {
          setState(() => _knownKeyboard = v);
        }
      });
    }
  }

  @override
  void dispose() {
    if (_kbDirty) {
      final v = _knownKeyboard;
      SharedPreferences.getInstance().then((p) => p.setDouble(_kbPrefKey, v));
    }
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.of(context).viewInsets.bottom;
    if (inset > _prevInset) {
      _keyboardUp = true;
    } else if (inset < _prevInset) {
      _keyboardUp = false;
    }
    // Nur merken, NICHT pro Frame speichern (Speichern läuft über den
    // Android-Hauptthread und würde die Tastatur-Animation ausbremsen).
    if (inset > _knownKeyboard) {
      _knownKeyboard = inset;
      _kbDirty = true;
    }
    _prevInset = inset;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final mq = MediaQuery.of(context);
    final inset = mq.viewInsets.bottom;
    // Ziel: Mitte des freien Bereichs. Mit bekannter Tastaturhöhe fährt das
    // Popup sofort dorthin, ohne auf die (langsamere) Tastatur zu warten.
    final bottom = _keyboardUp
        ? (_knownKeyboard > inset ? _knownKeyboard : inset)
        : inset;
    final results = (widget.suggestions != null && _query.isNotEmpty)
        ? widget.suggestions!(_query)
        : const <SearchSuggestion>[];
    final primary = theme.colorScheme.primary;
    final underline = UnderlineInputBorder(
      borderSide: BorderSide(color: primary, width: 2),
    );

    return Padding(
      padding: EdgeInsets.only(top: mq.padding.top, bottom: bottom),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 12),
          child: Material(
            color: isDark ? const Color(0xFF2A2A2A) : Colors.white,
            elevation: 6,
            borderRadius: BorderRadius.circular(6),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                  child: TextField(
                    controller: widget.controller,
                    focusNode: _focus,
                    autofocus: true,
                    onChanged: (v) =>
                        setState(() => _query = v.trim().toLowerCase()),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _focus.unfocus(),
                    style: const TextStyle(fontSize: 18),
                    cursorColor: primary,
                    decoration: InputDecoration(
                      hintText: widget.hintText,
                      hintStyle:
                          TextStyle(fontSize: 18, color: theme.hintColor),
                      isDense: true,
                      contentPadding: const EdgeInsets.only(bottom: 6, top: 8),
                      prefixIcon: Padding(
                        padding: const EdgeInsets.only(left: 2, right: 14),
                        child: Icon(Icons.search_rounded,
                            size: 22, color: theme.hintColor),
                      ),
                      prefixIconConstraints:
                          const BoxConstraints(minWidth: 0, minHeight: 0),
                      filled: false,
                      border: underline,
                      enabledBorder: underline,
                      focusedBorder: underline,
                    ),
                  ),
                ),
                if (results.isNotEmpty)
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 8),
                      itemCount: results.length,
                      itemBuilder: (context, i) {
                        final r = results[i];
                        return InkWell(
                          onTap: () {
                            Navigator.of(context).pop();
                            r.onTap();
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 10, 20, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 15)),
                                if (r.subtitle != null &&
                                    r.subtitle!.isNotEmpty)
                                  Text(r.subtitle!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: theme.hintColor)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  )
                else if (_query.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 4, 20, 14),
                    child: Text('Keine Treffer',
                        style:
                            TextStyle(fontSize: 14, color: theme.hintColor)),
                  )
                else
                  const SizedBox(height: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sortier-Panel mit allen Optionen. Auswahl wird sofort übernommen und
/// das Panel geschlossen.
Future<void> showSongSortPanel(
  BuildContext context, {
  required SongSortOption? current,
  required ValueChanged<SongSortOption> onSelected,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showFloatingPanel(
    context,
    builder: (panelContext) {
      final primary = Theme.of(panelContext).colorScheme.primary;
      return Container(
        decoration: BoxDecoration(
          color: isDark ? AppTheme.darkElevated : Colors.white,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Text('Titel sortieren nach...',
                      style: Theme.of(panelContext).textTheme.titleMedium),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: kSongSortLabels.entries.map((entry) {
                  final selected = current == entry.key;
                  return RadioListTile<SongSortOption>(
                    value: entry.key,
                    groupValue: current,
                    dense: true,
                    activeColor: primary,
                    title: Text(
                      entry.value,
                      style: TextStyle(color: selected ? primary : null),
                    ),
                    onChanged: (opt) {
                      if (opt == null) return;
                      onSelected(opt);
                      Navigator.pop(panelContext);
                    },
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Menüeintrag für die "..."-Menüs; ausgegraut, wenn [enabled] false ist.
class ListMenuTile extends StatelessWidget {
  final IconData? icon;
  final Widget? iconWidget;
  final String title;
  final VoidCallback? onTap;
  final bool enabled;

  /// v134: optionale Symbolfarbe (sonst Akzentfarbe).
  final Color? iconColor;

  const ListMenuTile({
    super.key,
    this.icon,
    this.iconWidget,
    required this.title,
    this.onTap,
    this.enabled = true,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: ListTile(
        leading: IconTheme.merge(
          data: IconThemeData(
            size: 24,
            color: enabled
                ? (iconColor ?? theme.colorScheme.primary)
                : theme.disabledColor,
          ),
          child: iconWidget ?? Icon(icon),
        ),
        title: Text(
          title,
          style: TextStyle(color: enabled ? null : theme.disabledColor),
        ),
        onTap: enabled ? onTap : null,
      ),
    );
  }
}
