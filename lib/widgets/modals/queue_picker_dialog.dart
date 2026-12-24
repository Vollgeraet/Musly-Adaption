import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/song.dart';
import '../../providers/player_provider.dart';
import '../../services/queue_manager.dart';
import '../../theme/app_theme.dart';
import '../common/floating_toast.dart';
import 'package:musly/utils/context_extensions.dart';

const _bg = Color(0xFF323232);

TextStyle _font(double size, {Color color = Colors.white}) => TextStyle(
      fontFamily: 'MiSans',
      fontFamilyFallback: const ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
      fontSize: size,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: color,
    );

/// 1.25.0: "Zu Warteschlange hinzufügen" – Auswahl der Warteschlange, an
/// deren Ende die Titel kommen, oder eine neue anlegen.
class QueuePickerDialog extends StatelessWidget {
  final List<Song> songs;

  /// Vorschlag für den Namen einer neuen Warteschlange.
  final String newName;

  const QueuePickerDialog._(this.songs, this.newName);

  static Future<void> show(BuildContext context, List<Song> songs,
      {String? newName}) async {
    if (songs.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (_) => QueuePickerDialog._(
          songs,
          newName ??
              (songs.length == 1 ? songs.first.title : 'Warteschlange')),
    );
  }

  Future<void> _addTo(BuildContext context, QueueEntry entry) async {
    final mgr = QueueManager.instance;
    final player = Provider.of<PlayerProvider>(context, listen: false);
    final overlay = FloatingToast.overlayOf(context);
    Navigator.pop(context);
    if (mgr.isActive(entry)) {
      await player.addAllToQueue(songs);
    } else {
      final old = await mgr.ensureLoaded(entry);
      mgr.updateSongs(entry, [...old, ...songs]);
    }
    _toast(overlay, entry.name);
  }

  Future<void> _addToNew(BuildContext context) async {
    final overlay = FloatingToast.overlayOf(context);
    final navigator = Navigator.of(context);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(initial: newName),
    );
    if (name == null) return;
    navigator.pop();
    final entry = QueueManager.instance.createInactive(name, songs);
    _toast(overlay, entry.name);
  }

  void _toast(OverlayState? overlay, String queue) {
    if (overlay == null) return;
    final what =
        songs.length == 1 ? '1 Titel' : '${songs.length} Titel';
    FloatingToast.showOn(overlay, '$what zu „$queue“ hinzugefügt');
  }

  @override
  Widget build(BuildContext context) {
    final mgr = QueueManager.instance;
    return Dialog(
      backgroundColor: _bg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 70),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      clipBehavior: Clip.antiAlias,
      child: AnimatedBuilder(
        animation: mgr,
        builder: (context, _) {
          final entries = mgr.entries;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                child: Row(
                  children: [
                    const Icon(Icons.queue_music,
                        color: Colors.white, size: 26),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text('Zu Warteschlange hinzufügen',
                          style: _font(19)),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppTheme.darkDivider),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemExtent: 50,
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    return InkWell(
                      onTap: () => _addTo(context, e),
                      child: Row(
                        children: [
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 36,
                            child: Text('${i + 1}',
                                textAlign: TextAlign.center,
                                style: _font(13, color: Colors.white70)),
                          ),
                          SizedBox(
                            width: 24,
                            child: mgr.isActive(e)
                                ? Icon(Icons.play_arrow_rounded,
                                    color: context.accentColor, size: 22)
                                : null,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(e.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _font(16)),
                          ),
                          const SizedBox(width: 16),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const Divider(height: 1, color: AppTheme.darkDivider),
              InkWell(
                onTap: () => _addToNew(context),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  child: Row(
                    children: [
                      const Icon(Icons.add, color: Colors.white, size: 24),
                      const SizedBox(width: 18),
                      Text('Neue Warteschlange', style: _font(16)),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  final String initial;
  const _NameDialog({required this.initial});

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initial)
        ..selection = TextSelection(
            baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _ok() {
    final name = _ctrl.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: _bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      title: Text('Neue Warteschlange', style: _font(20)),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        style: _font(16),
        cursorColor: context.accentColor,
        onSubmitted: (_) => _ok(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('ABBRECHEN',
              style: _font(15, color: context.accentColor)),
        ),
        TextButton(
          onPressed: _ok,
          child: Text('OK', style: _font(15, color: context.accentColor)),
        ),
      ],
    );
  }
}
