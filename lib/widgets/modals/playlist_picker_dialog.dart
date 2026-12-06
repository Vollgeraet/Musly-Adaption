import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/playlist.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../services/subsonic_service.dart';
import '../common/floating_toast.dart';
import '../../theme/app_theme.dart';

/// Zentral schwebender Dialog für "Zu Wiedergabelisten hinzufügen" und
/// "Von Wiedergabelisten entfernen" (Musicolet-Stil).
class PlaylistPickerDialog extends StatefulWidget {
  final Song song;
  final LibraryProvider library;
  final SubsonicService subsonic;
  final OverlayState? overlay;

  /// v132: Mehrere Songs auf einmal (z. B. alle Titel einer Wiedergabeliste).
  final List<Song>? songs;

  /// v132: Überschrift statt des Songtitels (bei mehreren Songs).
  final String? title;

  /// v132: Diese Wiedergabeliste nicht anbieten (die Liste selbst).
  final String? excludePlaylistId;

  const PlaylistPickerDialog({
    super.key,
    required this.song,
    required this.library,
    required this.subsonic,
    required this.overlay,
    this.songs,
    this.title,
    this.excludePlaylistId,
  });

  /// v132: Gleiche Ansicht wie im Player, aber für alle [songs].
  static Future<void> showMany(
    BuildContext context,
    List<Song> songs, {
    String? title,
    String? excludePlaylistId,
  }) {
    final library = Provider.of<LibraryProvider>(context, listen: false);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final overlay = FloatingToast.overlayOf(context);
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (_) => PlaylistPickerDialog(
        song: songs.first,
        songs: songs,
        title: title,
        excludePlaylistId: excludePlaylistId,
        library: library,
        subsonic: subsonic,
        overlay: overlay,
      ),
    );
  }

  static Future<void> show(BuildContext context, Song song) {
    // Alles Kontextabhängige vorab holen (das Menü schließt sich beim Öffnen).
    final library = Provider.of<LibraryProvider>(context, listen: false);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final overlay = FloatingToast.overlayOf(context);
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (_) => PlaylistPickerDialog(
        song: song,
        library: library,
        subsonic: subsonic,
        overlay: overlay,
      ),
    );
  }

  @override
  State<PlaylistPickerDialog> createState() => _PlaylistPickerDialogState();
}

class _PlaylistPickerDialogState extends State<PlaylistPickerDialog> {
  bool _removeMode = false;
  bool _loadingMembership = true;
  bool _busy = false;

  /// Playlist-ID -> Positionen des Songs in dieser Liste.
  Map<String, List<int>> _membership = {};
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    _loadMembership();
  }

  // v132: ein oder mehrere Songs.
  bool get _many => widget.songs != null;
  late final Set<String> _ids =
      (widget.songs ?? [widget.song]).map((s) => s.id).toSet();

  /// Wiedergabelisten, die angeboten werden (ohne die Liste selbst).
  List<Playlist> get _playlists => widget.library.playlists
      .where((p) => p.id != widget.excludePlaylistId)
      .toList();

  Future<void> _loadMembership() async {
    final result = <String, List<int>>{};
    await Future.wait(_playlists.map((p) async {
      try {
        final full = await widget.subsonic.getPlaylist(p.id);
        final songs = full.songs ?? p.songs ?? const <Song>[];
        final idx = <int>[];
        for (var i = 0; i < songs.length; i++) {
          if (_ids.contains(songs[i].id)) idx.add(i);
        }
        if (idx.isNotEmpty) result[p.id] = idx;
      } catch (_) {
        // Liste nicht ladbar: als "nicht enthalten" behandeln.
      }
    }));
    if (!mounted) return;
    setState(() {
      _membership = result;
      _loadingMembership = false;
    });
  }

  bool get _canRemove => !_loadingMembership && _membership.isNotEmpty;

  void _setMode(bool remove) {
    if (remove && !_canRemove) return;
    setState(() {
      _removeMode = remove;
      _selected.clear();
    });
  }

  void _toast(String text, {int seconds = 3}) {
    final overlay = widget.overlay;
    if (overlay != null) {
      FloatingToast.showOn(overlay, text, duration: Duration(seconds: seconds));
    }
  }

  Future<void> _createNew() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Neue Wiedergabeliste'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Name der Wiedergabeliste'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Erstellen'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.library.createPlaylist(name);
      final created =
          widget.library.playlists.where((p) => p.name == name).toList();
      if (created.isNotEmpty) _selected.add(created.last.id);
    } catch (e) {
      _toast('Wiedergabeliste konnte nicht erstellt werden');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _confirm() async {
    if (_selected.isEmpty || _busy) return;
    setState(() => _busy = true);

    final names = <String>[];
    var failed = 0;
    for (final id in _selected.toList()) {
      final matches = widget.library.playlists.where((p) => p.id == id);
      final name = matches.isNotEmpty ? matches.first.name : id;
      try {
        if (_removeMode) {
          final idx = _membership[id] ?? const <int>[];
          if (idx.isEmpty) continue;
          await widget.subsonic
              .updatePlaylist(playlistId: id, songIndexesToRemove: idx);
        } else {
          await widget.subsonic.updatePlaylist(
              playlistId: id,
              songIdsToAdd: (widget.songs ?? [widget.song])
                  .map((s) => s.id)
                  .toList());
        }
        names.add(name);
      } catch (_) {
        failed++;
      }
    }
    try {
      await widget.library.loadPlaylists();
    } catch (_) {}

    if (mounted) Navigator.of(context).pop();

    final title = _many ? '${_ids.length} Titel' : '"${widget.song.title}"';
    final verb = _removeMode ? 'entfernt' : 'hinzugefügt';
    final prep = _removeMode ? 'aus' : 'zu';
    if (names.isNotEmpty) {
      final target =
          names.length == 1 ? '"${names.first}"' : '${names.length} Wiedergabelisten';
      _toast('$title $prep $target $verb' +
          (failed > 0 ? ' ($failed fehlgeschlagen)' : ''));
    } else if (failed > 0) {
      _toast('Vorgang fehlgeschlagen');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = AppTheme.musicoletRed; // v133: Rot statt Akzent (lila)
    final bg = isDark ? const Color(0xFF383838) : Colors.white;
    final textColor = isDark ? Colors.white : Colors.black87;
    final mutedColor = isDark ? Colors.white70 : Colors.black54;

    return Dialog(
      backgroundColor: bg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: ListenableBuilder(
          listenable: widget.library,
          builder: (context, _) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // v133: Kopfzeile (Songtitel bzw. "Liste (N Titel)") entfernt.
                  Row(
                    children: [
                      Expanded(
                        child: _ModeButton(
                          icon: Icons.playlist_add_rounded,
                          label: 'Zu Wiedergabelisten\nhinzufügen',
                          selected: !_removeMode,
                          enabled: true,
                          accent: accent,
                          muted: mutedColor,
                          onTap: () => _setMode(false),
                        ),
                      ),
                      Expanded(
                        child: _ModeButton(
                          icon: Icons.playlist_remove_rounded,
                          label: 'Von Wiedergabelisten\nentfernen',
                          selected: _removeMode,
                          enabled: _canRemove,
                          accent: accent,
                          muted: mutedColor,
                          onTap: () => _setMode(true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Divider(height: 1, color: mutedColor.withValues(alpha: 0.3)),
                  Flexible(child: _buildList(accent, textColor, mutedColor)),
                  if (!_removeMode)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _createNew,
                          icon: Icon(Icons.add, color: accent),
                          label: Text(
                            'Neue Wiedergabeliste',
                            style: TextStyle(color: textColor),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                                color: mutedColor.withValues(alpha: 0.4)),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(4)),
                          ),
                        ),
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _busy ? null : () => Navigator.pop(context),
                        child: Text('ABBRECHEN',
                            style: TextStyle(color: accent)),
                      ),
                      TextButton(
                        onPressed:
                            (_selected.isEmpty || _busy) ? null : _confirm,
                        child: Text(
                          _removeMode ? 'ENTFERNEN' : 'HINZUFÜGEN',
                          style: TextStyle(
                            color: (_selected.isEmpty || _busy)
                                ? accent.withValues(alpha: 0.4)
                                : accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildList(Color accent, Color textColor, Color mutedColor) {
    final List<Playlist> all = _playlists;

    if (_removeMode && _loadingMembership) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final shown = _removeMode
        ? all.where((p) => _membership.containsKey(p.id)).toList()
        : all;

    if (shown.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _removeMode
              ? (_many
                  ? 'Keiner der Titel ist in einer anderen Wiedergabeliste.'
                  : 'Der Song ist in keiner Wiedergabeliste.')
              : 'Noch keine Wiedergabelisten vorhanden.',
          style: TextStyle(color: mutedColor),
        ),
      );
    }

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 4),
      children: [
        for (final p in shown)
          CheckboxListTile(
            value: _selected.contains(p.id),
            onChanged: _busy
                ? null
                : (v) => setState(() {
                      if (v == true) {
                        _selected.add(p.id);
                      } else {
                        _selected.remove(p.id);
                      }
                    }),
            controlAffinity: ListTileControlAffinity.leading,
            // v133: Abstand zwischen den Wiedergabelisten etwa halbiert.
            visualDensity: const VisualDensity(vertical: -4),
            activeColor: accent,
            checkColor: Colors.white,
            side: BorderSide(color: mutedColor, width: 1.6),
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            title: Text(
              p.name,
              style: TextStyle(color: textColor, fontSize: 17),
            ),
            // v133: "enthält …"-Zähler entfernt.
          ),
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;
  final Color accent;
  final Color muted;
  final VoidCallback onTap;

  const _ModeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.accent,
    required this.muted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? accent : muted;
    return Opacity(
      opacity: enabled ? 1.0 : 0.35,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? accent.withValues(alpha: 0.12) : null,
            border: Border.all(
              color: selected ? accent : muted.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(color: color, fontSize: 13, height: 1.25),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
