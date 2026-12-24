import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/song.dart';
import '../../providers/providers.dart';
import '../../widgets/common/song_tile.dart';
import 'package:musly/widgets/common/song_row.dart';

/// v104: Vollbild-Suche aus der Navigationsleiste. Sucht wie die Suchleiste
/// bei "Alle Titel" in allen Songs (Titel, Interpret, Album), zeigt die
/// letzten Suchen und kann die Such-Chronik löschen.
class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({super.key});

  /// Von rechts hereinwischen, ca. 0,16 s.
  static Future<void> open(BuildContext context) {
    return Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 160),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (_, __, ___) => const GlobalSearchScreen(),
        transitionsBuilder: (_, anim, __, child) => SlideTransition(
          position: Tween(begin: const Offset(1, 0), end: Offset.zero)
              .animate(CurvedAnimation(
                  parent: anim,
                  curve: Curves.easeOutCubic,
                  reverseCurve: Curves.easeInCubic)),
          child: child,
        ),
      ),
    );
  }

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  static const _historyKey = 'global_search_history';
  static const _maxHistory = 20;

  final TextEditingController _ctrl = TextEditingController();
  String _query = '';
  List<String> _history = [];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    // Beim Verlassen die letzte Suche merken.
    _remember(_ctrl.text);
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _history = prefs.getStringList(_historyKey) ?? []);
  }

  Future<void> _remember(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_historyKey) ?? [];
    list.removeWhere((e) => e.toLowerCase() == q.toLowerCase());
    list.insert(0, q);
    if (list.length > _maxHistory) list.removeRange(_maxHistory, list.length);
    await prefs.setStringList(_historyKey, list);
    if (mounted) setState(() => _history = list);
  }

  Future<void> _clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
    if (mounted) setState(() => _history = []);
  }

  void _setQuery(String q) {
    _ctrl.value = TextEditingValue(
      text: q,
      selection: TextSelection.collapsed(offset: q.length),
    );
    setState(() => _query = q.trim().toLowerCase());
  }

  List<Song> _results(BuildContext context) {
    if (_query.isEmpty) return const [];
    final library = Provider.of<LibraryProvider>(context, listen: false);
    final songs = library.withEdits(library.cachedAllSongs);
    return songs
        .where((s) =>
            s.searchText.toLowerCase().contains(_query) ||
            (s.artist?.toLowerCase().contains(_query) ?? false) ||
            (s.album?.toLowerCase().contains(_query) ?? false))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final results = _results(context);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: (v) =>
                          setState(() => _query = v.trim().toLowerCase()),
                      onSubmitted: _remember,
                      style: const TextStyle(fontSize: 17),
                      decoration: const InputDecoration(
                        hintText: 'Songs, Interpreten, Alben suchen...',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  if (_query.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => _setQuery(''),
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: scheme.onSurface.withValues(alpha: 0.15)),
            Expanded(
              child: _query.isEmpty
                  ? _buildHistory(context)
                  : (results.isEmpty
                      ? const Center(child: Text('Keine Treffer'))
                      : ListView.builder(
                          itemExtent: SongRow.height,
                          itemCount: results.length,
                          itemBuilder: (context, i) => SongTile(
                            key: ValueKey(results[i].id),
                            song: results[i],
                            playlist: results,
                            index: i,
                            showAlbum: true,
                            showArtist: true,
                          ),
                        )),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistory(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Expanded(
          child: _history.isEmpty
              ? Center(
                  child: Text('Keine letzten Suchen',
                      style: TextStyle(
                          color: scheme.onSurface.withValues(alpha: 0.6))),
                )
              : ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                      child: Text('Letzte Suchen',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface.withValues(alpha: 0.6))),
                    ),
                    for (final h in _history)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.history_rounded, size: 20),
                        title: Text(h, style: const TextStyle(fontSize: 15)),
                        onTap: () => _setQuery(h),
                      ),
                  ],
                ),
        ),
        Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: TextButton(
              onPressed: _history.isEmpty ? null : _clearHistory,
              child: Text(
                'SUCH-CHRONIK LÖSCHEN',
                style: TextStyle(
                  color: _history.isEmpty
                      ? scheme.onSurface.withValues(alpha: 0.3)
                      : scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
