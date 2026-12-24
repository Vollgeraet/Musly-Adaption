import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/queue_manager.dart';
import '../../services/subsonic_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/common/album_artwork.dart';
import '../../widgets/common/floating_toast.dart';
import '../../widgets/common/song_list_header.dart';
import '../../widgets/common/song_more_icon.dart';
import '../../widgets/common/song_selection.dart';
import '../../widgets/modals/playlist_picker_dialog.dart';
import '../../widgets/modals/song_options_modal.dart';
import 'package:musly/utils/context_extensions.dart';
import '../../services/advanced_settings.dart';
import '../../utils/sort_text.dart';

const _miSansFallback = ['MiSans VF', 'mipro', 'miui', 'sans-serif'];
const Color _menuColor = Color(0xFF323232);

TextStyle _font(double size,
        {FontWeight weight = FontWeight.w400,
        Color color = Colors.white,
        double? height}) =>
    TextStyle(
      fontFamily: 'MiSans',
      fontFamilyFallback: _miSansFallback,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: 0,
      color: color,
      height: height,
    );

/// v182: Tab "Warteschlange" (ersetzt "Alle Titel" in der Leiste).
/// Bis zu 20 Warteschlangen wie in Musicolet; oben die angezeigte
/// Warteschlange, darunter Abspielen, Sortieren, Position/Gesamtdauer,
/// Speichern und weitere Optionen.
class QueueTab extends StatefulWidget {
  const QueueTab({super.key});

  @override
  State<QueueTab> createState() => _QueueTabState();
}

class _QueueTabState extends State<QueueTab> {
  // 1.23.12: 1 px zwischen den Songs; Zeile 69 = Cover 66 + Rand je 1 px
  // + je 0,5 px Abstand oben/unten.
  static const double _rowH = 68; // 1.23.16: wie in den Playlists

  final ScrollController _scroll = ScrollController();
  final TextEditingController _search = TextEditingController();
  final GlobalKey _saveKey = GlobalKey();
  final GlobalKey _moreKey = GlobalKey();
  String? _scrolledFor;

  List<Song> _shownSongs = const [];
  QueueEntry? _shownEntry;
  bool _shownActive = false;

  late final SelectionHost _host = SelectionHost(
    songs: () => _shownSongs,
    removeFromList: _removeIds,
    tab: 0,
    removeLabel: 'Aus dieser Warteschlange entfernen',
  );

  @override
  void initState() {
    super.initState();
    SongSelectionController.instance.registerHost(_host);
  }

  @override
  void dispose() {
    SongSelectionController.instance.unregisterHost(_host);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  PlayerProvider get _player =>
      Provider.of<PlayerProvider>(context, listen: false);
  QueueManager get _mgr => QueueManager.instance;

  // ── Aufbau ──────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(
          [QueueManager.instance, SongSelectionController.instance]),
      builder: (context, _) => Consumer<PlayerProvider>(
        builder: (context, player, _) {
          final mgr = QueueManager.instance;
          final entry = mgr.viewed;
          final isActive = entry != null && mgr.isActive(entry);
          if (entry != null && !isActive && entry.songs == null) {
            mgr.ensureLoaded(entry);
          }
          final List<Song> songs = entry == null
              ? const []
              : (isActive ? player.queue : (entry.songs ?? const []));
          final cur = entry == null
              ? -1
              : (isActive ? player.currentIndex : entry.index);
          _shownSongs = songs;
          _shownEntry = entry;
          _shownActive = isActive;
          _maybeScrollToCurrent(entry, cur);

          return Scaffold(
            backgroundColor: AppTheme.darkBackground,
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  _buildTop(context, entry),
                  _buildToolbar(context, player, entry, isActive, songs, cur),
                  Expanded(
                    child: entry == null || songs.isEmpty
                        ? Center(
                            child: Text(
                              entry == null
                                  ? 'Keine Warteschlange'
                                  : 'Diese Warteschlange ist leer',
                              style: _font(15, color: Colors.white54),
                            ),
                          )
                        : _buildList(context, entry, isActive, songs, cur),
                  ),
                  SongListSearchBar(
                    controller: _search,
                    onChanged: (_) {},
                    hintText: 'In dieser Warteschlange suchen...',
                    suggestions: (q) => _suggestions(songs, q),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTop(BuildContext context, QueueEntry? entry) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 8, 2, 2),
      child: Row(
        children: [
          Expanded(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _mgr.entries.isEmpty
                    ? null
                    : () => _showQueuesDialog(context),
                child: Container(
                  height: 50,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white38, width: 1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry == null
                              ? 'Keine Warteschlange'
                              : '${_mgr.numberOf(entry)}. ${entry.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _font(18),
                        ),
                      ),
                      const Icon(Icons.keyboard_arrow_down_rounded,
                          color: Colors.white, size: 26),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
            onPressed:
                entry == null ? null : () => _confirmDelete(context, entry),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, PlayerProvider player,
      QueueEntry? entry, bool isActive, List<Song> songs, int cur) {
    final total = songs.fold<int>(0, (sum, s) => sum + (s.duration ?? 0));
    final playing = isActive && player.isPlaying;
    return SizedBox(
      height: 54,
      child: Row(
        children: [
          IconButton(
            icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: Colors.white, size: 30),
            onPressed: entry == null || songs.isEmpty
                ? null
                : () => _onPlay(entry, isActive),
          ),
          IconButton(
            icon: const Icon(Icons.sort_rounded, color: Colors.white, size: 28),
            onPressed:
                entry == null || songs.isEmpty ? null : () => _onSort(entry),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  songs.isEmpty ? '0 / 0' : '${cur + 1} / ${songs.length}',
                  style: _font(14),
                ),
                const SizedBox(height: 1),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.timer_outlined,
                        size: 13, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(_fmtTotal(total), style: _font(14)),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            key: _saveKey,
            icon: const Icon(Icons.save_rounded, color: Colors.white, size: 26),
            onPressed: entry == null || songs.isEmpty
                ? null
                : () => _showSaveMenu(entry, songs),
          ),
          IconButton(
            key: _moreKey,
            icon: const Icon(Icons.more_horiz_rounded,
                color: Colors.white, size: 28),
            onPressed: entry == null || songs.isEmpty
                ? null
                : () => _showMoreMenu(entry, songs),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, QueueEntry entry, bool isActive,
      List<Song> songs, int cur) {
    final sel = SongSelectionController.instance;
    return ReorderableListView.builder(
      scrollController: _scroll,
      buildDefaultDragHandles: false,
      itemExtent: _rowH,
      padding: const EdgeInsets.only(bottom: 90),
      itemCount: songs.length,
      onReorder: (o, n) => _onReorder(entry, isActive, songs, o, n),
      proxyDecorator: (child, _, __) =>
          Material(color: AppTheme.darkElevated, child: child),
      itemBuilder: (context, i) {
        final song = songs[i];
        return _QueueRow(
          key: ValueKey('q_${entry.id}_${i}_${song.id}'),
          song: song,
          index: i,
          isCurrent: i == cur,
          selected: sel.isSelected(song.id),
          selMode: sel.active,
          onTap: () {
            if (sel.active) {
              sel.toggle(song);
            } else {
              _player.activateQueue(entry.id, index: i);
            }
          },
          onLongPress: () => sel.startOrToggle(song),
          onMore: () => SongOptionsModal.show(
            context,
            song,
            onRemoveFromQueue: () => _removeAt(entry, isActive, i),
          ),
        );
      },
    );
  }

  void _maybeScrollToCurrent(QueueEntry? entry, int cur) {
    if (entry == null || _scrolledFor == entry.id || cur < 0) return;
    _scrolledFor = entry.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = ((cur - 2) * _rowH)
          .clamp(0.0, _scroll.position.maxScrollExtent);
      _scroll.jumpTo(target);
    });
  }

  List<SearchSuggestion> _suggestions(List<Song> songs, String q) {
    final entry = _shownEntry;
    if (entry == null) return const [];
    final out = <SearchSuggestion>[];
    for (var i = 0; i < songs.length; i++) {
      final s = songs[i];
      if (s.searchText.toLowerCase().contains(q) ||
          (s.artist?.toLowerCase().contains(q) ?? false) ||
          (s.album?.toLowerCase().contains(q) ?? false)) {
        final index = i;
        out.add(SearchSuggestion(
          title: s.title,
          subtitle: s.artist,
          onTap: () => _player.activateQueue(entry.id, index: index),
        ));
        if (out.length >= 100) break;
      }
    }
    return out;
  }

  static String _fmtTotal(int secs) {
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  // ── Aktionen ────────────────────────────────────────────────────────────
  void _onPlay(QueueEntry entry, bool isActive) {
    final p = _player;
    if (isActive) {
      p.isPlaying ? p.pause() : p.play();
    } else {
      // Spielt die angezeigte Warteschlange ab der zuletzt gespielten
      // Stelle – ohne in die Playeransicht zu wechseln.
      p.activateQueue(entry.id);
    }
  }

  void _removeAt(QueueEntry entry, bool isActive, int i) {
    if (isActive) {
      _player.removeFromQueue(i);
    } else {
      final list = List<Song>.of(entry.songs ?? const []);
      if (i < 0 || i >= list.length) return;
      list.removeAt(i);
      var idx = entry.index;
      if (i < idx) idx--;
      _mgr.updateSongs(entry, list, index: idx < 0 ? 0 : idx);
    }
  }

  /// Mehrfachauswahl: "Aus dieser Warteschlange entfernen".
  Future<void> _removeIds(Set<String> ids) async {
    final entry = _shownEntry;
    if (entry == null) return;
    if (_shownActive) {
      final p = _player;
      final cur = p.currentIndex;
      final idx = <int>[
        for (var i = 0; i < p.queue.length; i++)
          if (ids.contains(p.queue[i].id)) i
      ]..sort((a, b) => b.compareTo(a));
      // Den laufenden Titel zuletzt entfernen (springt dann weiter).
      final removeCurrent = idx.remove(cur);
      for (final i in idx) {
        p.removeFromQueue(i);
      }
      if (removeCurrent) {
        final newCur = p.queue.indexWhere((s) => ids.contains(s.id));
        if (newCur >= 0) p.removeFromQueue(newCur);
      }
    } else {
      final list = List<Song>.of(entry.songs ?? const []);
      final curId = (entry.index >= 0 && entry.index < list.length)
          ? list[entry.index].id
          : null;
      list.removeWhere((s) => ids.contains(s.id));
      final idx = curId == null ? 0 : list.indexWhere((s) => s.id == curId);
      _mgr.updateSongs(entry, list, index: idx < 0 ? 0 : idx);
    }
    SongSelectionController.instance.end();
  }

  void _onReorder(
      QueueEntry entry, bool isActive, List<Song> songs, int o, int n) {
    if (isActive) {
      _player.reorderQueue(o, n);
      return;
    }
    final list = List<Song>.of(songs);
    final curId = (entry.index >= 0 && entry.index < list.length)
        ? list[entry.index].id
        : null;
    if (n > o) n -= 1;
    final s = list.removeAt(o);
    list.insert(n, s);
    final idx = curId == null ? 0 : list.indexWhere((x) => x.id == curId);
    _mgr.updateSongs(entry, list, index: idx < 0 ? 0 : idx);
  }

  Future<void> _onSort(QueueEntry entry) async {
    final p = _player;
    if (p.shuffleEnabled) {
      FloatingToast.show(
        context,
        'Sortieroptionen sind in der Zufallswiedergabe nicht verfügbar. '
        'Schalten Sie zuerst die Zufallswiedergabe aus.',
        duration: const Duration(seconds: 3),
      );
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: _menuColor,
        title: Text('Sortieren nach', style: _font(19)),
        children: [
          for (final o in const [
            ['title', 'Titel'],
            ['artist', 'Interpret'],
            ['album', 'Album'],
            ['duration', 'Dauer'],
            ['random', 'Zufällig'], // 1.35.0
            ['reverse', 'Reihenfolge umkehren'],
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, o[0]),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Text(o[1], style: _font(16)),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final isActive = _mgr.isActive(entry);
    if (choice == 'random' && isActive) {
      p.randomizeQueue();
      return;
    }
    final list =
        List<Song>.of(isActive ? p.queue : (entry.songs ?? const <Song>[]));
    switch (choice) {
      case 'title':
        list.sort((a, b) => SortText(a.title, SortField.title)
            .compareTo(SortText(b.title, SortField.title)));
      case 'artist':
        list.sort((a, b) => SortText(a.artist, SortField.artist)
            .compareTo(SortText(b.artist, SortField.artist)));
      case 'album':
        list.sort((a, b) => SortText(a.album, SortField.album)
            .compareTo(SortText(b.album, SortField.album)));
      case 'duration':
        list.sort((a, b) => (a.duration ?? 0).compareTo(b.duration ?? 0));
      case 'random':
        final from = AdvancedSettings.instance.randomizeAll
            ? 0
            : (entry.index + 1).clamp(0, list.length);
        list.replaceRange(from, list.length, list.sublist(from)..shuffle());
      case 'reverse':
        final r = list.reversed.toList();
        list
          ..clear()
          ..addAll(r);
    }
    if (isActive) {
      await p.setQueueOrder(list);
    } else {
      final old = entry.songs ?? const <Song>[];
      final curId = (entry.index >= 0 && entry.index < old.length)
          ? old[entry.index].id
          : null;
      final idx = curId == null ? 0 : list.indexWhere((s) => s.id == curId);
      _mgr.updateSongs(entry, list, index: idx < 0 ? 0 : idx);
    }
  }

  RelativeRect _menuPos(GlobalKey key, double width) {
    final box = key.currentContext!.findRenderObject() as RenderBox;
    final o = box.localToGlobal(Offset.zero);
    final screen = MediaQuery.sizeOf(context);
    final right = o.dx + box.size.width;
    return RelativeRect.fromLTRB(
        right - width, o.dy + box.size.height, screen.width - right, 0);
  }

  Widget _menuRow(IconData icon, String text, {bool enabled = true}) {
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: Row(
        children: [
          Icon(icon, color: Colors.white, size: 24),
          const SizedBox(width: 18),
          Expanded(
            child: Text(text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _font(16)),
          ),
        ],
      ),
    );
  }

  /// Diskette: als Wiedergabeliste speichern oder zu Wiedergabelisten.
  Future<void> _showSaveMenu(QueueEntry entry, List<Song> songs) async {
    // Breiter, nach links ausgedehnt, damit der Text in zwei Zeilen passt.
    final width = (MediaQuery.sizeOf(context).width - 24).clamp(200.0, 340.0);
    final choice = await showMenu<String>(
      context: context,
      color: _menuColor,
      constraints: BoxConstraints(minWidth: width, maxWidth: width),
      position: _menuPos(_saveKey, width),
      items: [
        PopupMenuItem(
          value: 'save',
          child: _menuRow(Icons.save_rounded,
              'Als Wiedergabeliste mit dem Namen "${entry.name}" speichern'),
        ),
        PopupMenuItem(
          value: 'add',
          child:
              _menuRow(Icons.playlist_add, 'Zu Wiedergabelisten hinzufügen'),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'add') {
      PlaylistPickerDialog.showMany(context, songs);
      return;
    }
    final overlay = FloatingToast.overlayOf(context);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final library = Provider.of<LibraryProvider>(context, listen: false);
    try {
      await subsonic.createPlaylist(
        name: entry.name,
        songIds: songs.where((s) => s.isLocal != true).map((s) => s.id).toList(),
      );
      await library.loadPlaylists();
      if (overlay != null) {
        FloatingToast.showOn(
            overlay, 'Wiedergabeliste "${entry.name}" gespeichert');
      }
    } catch (e) {
      if (overlay != null) {
        FloatingToast.showOn(overlay,
            'Speichern fehlgeschlagen: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
  }

  Future<void> _showMoreMenu(QueueEntry entry, List<Song> songs) async {
    const width = 260.0;
    final choice = await showMenu<String>(
      context: context,
      color: _menuColor,
      constraints: const BoxConstraints(minWidth: width, maxWidth: width),
      position: _menuPos(_moreKey, width),
      items: [
        // Teilen braucht share_plus (noch nicht im Projekt) – ausgegraut.
        PopupMenuItem(
          enabled: false,
          child: _menuRow(Icons.share_rounded, 'Titel teilen', enabled: false),
        ),
        PopupMenuItem(
          value: 'm3u',
          child: _menuRow(Icons.logout_rounded, 'Exportieren als M3U-Datei'),
        ),
        PopupMenuItem(
          value: 'select',
          child: _menuRow(Icons.select_all, 'Wählen Sie mehrere aus'),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'select') {
      SongSelectionController.instance.activate();
    } else if (choice == 'm3u') {
      await _exportM3u(entry.name, songs);
    }
  }

  Future<void> _exportM3u(String name, List<Song> songs) async {
    final overlay = FloatingToast.overlayOf(context);
    final dir = await FilePicker.getDirectoryPath(
        dialogTitle: 'Speicherort für die M3U-Datei');
    if (dir == null) return;
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final buf = StringBuffer('#EXTM3U\n');
    for (final s in songs) {
      final who = (s.artist ?? '').isNotEmpty ? '${s.artist} - ' : '';
      buf.writeln('#EXTINF:${s.duration ?? -1},$who${s.title}');
      buf.writeln((s.path ?? '').isNotEmpty ? s.path : s.title);
    }
    try {
      final file = File('$dir${Platform.pathSeparator}$safe.m3u');
      await file.writeAsString(buf.toString());
      if (overlay != null) FloatingToast.showOn(overlay, 'Gespeichert: ${file.path}');
    } catch (e) {
      if (overlay != null) {
        FloatingToast.showOn(overlay,
            'Export fehlgeschlagen: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
  }

  // ── Dialoge ─────────────────────────────────────────────────────────────
  Future<bool> _ask(String title, {String? body}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _menuColor,
        title: Text(title, style: _font(21)),
        content: body == null
            ? null
            : Text(body, style: _font(16, color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('NEIN',
                style: _font(15, color: ctx.accentColor)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child:
                Text('JA', style: _font(15, color: ctx.accentColor)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _confirmDelete(BuildContext context, QueueEntry entry) async {
    final ok = await _ask('Möchten Sie diese Warteschlange wirklich entfernen?',
        body: entry.name);
    if (!ok || !mounted) return;
    _scrolledFor = null;
    await _player.deleteQueue(entry.id);
  }

  Future<void> _rename(QueueEntry entry) async {
    final ctrl = TextEditingController(text: entry.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _menuColor,
        title: Text('Warteschlange umbenennen', style: _font(20)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: _font(16),
          cursorColor: ctx.accentColor,
          decoration: InputDecoration(
            focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: ctx.accentColor)),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('ABBRECHEN',
                style: _font(15, color: ctx.accentColor)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child:
                Text('OK', style: _font(15, color: ctx.accentColor)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name != null && name.trim().isNotEmpty) _mgr.rename(entry.id, name);
  }

  Future<void> _showQueuesDialog(BuildContext context) async {
    final listCtrl = ScrollController();
    const rowH = 52.0;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final v = _mgr.viewed;
          if (v == null || !listCtrl.hasClients) return;
          final i = _mgr.indexOf(v.id);
          listCtrl.jumpTo(((i - 3) * rowH)
              .clamp(0.0, listCtrl.position.maxScrollExtent));
        });
        return Dialog(
          backgroundColor: _menuColor,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 32, vertical: 70),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: AnimatedBuilder(
            animation: _mgr,
            builder: (ctx, _) {
              final entries = _mgr.entries;
              final viewedId = _mgr.viewed?.id;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                    child: Row(
                      children: [
                        const Icon(Icons.queue_music_rounded,
                            color: Colors.white, size: 26),
                        const SizedBox(width: 16),
                        Text('Warteschlangen', style: _font(21)),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: AppTheme.darkDivider),
                  Flexible(
                    child: ReorderableListView.builder(
                      scrollController: listCtrl,
                      shrinkWrap: true,
                      buildDefaultDragHandles: false,
                      itemExtent: rowH,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: entries.length,
                      onReorder: _mgr.reorder,
                      proxyDecorator: (child, _, __) =>
                          Material(color: AppTheme.darkElevated, child: child),
                      itemBuilder: (ctx, i) {
                        final e = entries[i];
                        final isViewed = e.id == viewedId;
                        return Material(
                          key: ValueKey('qe_${e.id}'),
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () {
                              _scrolledFor = null;
                              _mgr.setViewed(e.id);
                              Navigator.pop(ctx);
                            },
                            child: Row(
                              children: [
                                ReorderableDragStartListener(
                                  index: i,
                                  child: const Padding(
                                    padding:
                                        EdgeInsets.symmetric(horizontal: 14),
                                    child: Icon(Icons.drag_handle_rounded,
                                        color: Colors.white),
                                  ),
                                ),
                                Icon(
                                  isViewed
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  color: Colors.white,
                                  size: 24,
                                ),
                                SizedBox(
                                  width: 40,
                                  child: Text('${i + 1}',
                                      textAlign: TextAlign.center,
                                      style: _font(13,
                                          color: Colors.white70)),
                                ),
                                SizedBox(
                                  width: 20,
                                  child: _mgr.isActive(e)
                                      ? Icon(Icons.play_arrow_rounded,
                                          color: ctx.accentColor,
                                          size: 22)
                                      : null,
                                ),
                                Expanded(
                                  child: Text(e.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: _font(16)),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit,
                                      color: Colors.white, size: 22),
                                  onPressed: () => _rename(e),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close_rounded,
                                      color: Colors.white, size: 24),
                                  onPressed: () => _confirmDelete(ctx, e),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
                    child: TextButton(
                      onPressed: entries.length < 2 || viewedId == null
                          ? null
                          : () async {
                              final ok = await _ask(
                                  'Möchten Sie wirklich alle anderen '
                                  'Warteschlangen entfernen?');
                              if (!ok) return;
                              await _player.deleteOtherQueues(viewedId);
                            },
                      child: Text(
                        'ALLE ANDEREN WARTESCHLANGEN LÖSCHEN',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _font(14.5, color: ctx.accentColor),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
    listCtrl.dispose();
  }
}

/// Eine Zeile der Warteschlange: Ziehgriff, Cover, Titel/Interpret/Album,
/// Dauer und Menü. Der aktuelle Titel ist in der Akzentfarbe umrandet.
class _QueueRow extends StatelessWidget {
  final Song song;
  final int index;
  final bool isCurrent;
  final bool selected;
  final bool selMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMore;

  const _QueueRow({
    super.key,
    required this.song,
    required this.index,
    required this.isCurrent,
    required this.selected,
    required this.selMode,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final accent = context.accentColor;
    final text = isCurrent ? accent : Colors.white;
    // 1.23.15: Interpret/Album wie der Titel; nur die Dauer bleibt grau.
    final sub = isCurrent ? accent : Colors.grey;
    final dur = (song.duration ?? 0) > 0
        ? FormatUtils.formatSeconds(song.duration)
        : '';
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
      decoration: BoxDecoration(
        color: selected ? selectedRowColor(context) : null,
        border: isCurrent ? Border.all(color: accent, width: 1) : null,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                enabled: !selMode,
                child: SizedBox(
                  width: 42,
                  height: double.infinity,
                  child: Icon(Icons.drag_handle_rounded,
                      color: isCurrent ? accent : Colors.white, size: 24),
                ),
              ),
              // 1.23.16: Maße wie SongTile in den Playlists (Zeile 68,
              // Cover 44, Abstand 10, Schrift 15/12).
              SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AlbumArtwork(
                        coverArt: song.coverArt,
                        size: 44,
                        borderRadius: selected ? 0 : 6),
                    if (selected)
                      Container(
                        color: Colors.black54,
                        child: const Icon(Icons.check_box_rounded,
                            color: Colors.white, size: 28),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _font(15, color: text)),
                    Text(song.artist ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _font(12,
                            weight: FontWeight.w300, color: text)),
                    Row(
                      children: [
                        Expanded(
                          child: Text(song.album ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _font(12,
                                  weight: FontWeight.w300,
                                  color: text)),
                        ),
                        if (dur.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(dur,
                              style: _font(12,
                                  weight: FontWeight.w300,
                                  color: sub)),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: SongMoreIcon(
                    size: 24, color: isCurrent ? accent : Colors.white),
                onPressed: onMore,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
