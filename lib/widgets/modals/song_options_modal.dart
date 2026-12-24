import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../models/song.dart';
import '../../providers/player_provider.dart';
import '../../services/subsonic_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/song_menu_actions.dart';
import '../../screens/media/tag_editor_screen.dart';
import '../../screens/player/audio_cutter_screen.dart';
import '../now_playing/now_playing_more_overlay.dart' show ServerFileActions;
import '../common/floating_panel.dart';
import 'song_info_modal.dart';
import 'song_preview_panel.dart';
import '../common/menu_icons.dart';
import 'queue_picker_dialog.dart';

class SongOptionsModal extends StatefulWidget {
  /// v182: [onRemoveFromQueue] gesetzt = Menü im Warteschlangen-Tab
  /// (zusätzlich "Von dieser Warteschlange entfernen" und "Hören Sie nach
  /// diesem Lied auf").
  static Future<void> show(BuildContext context, Song song,
      {VoidCallback? onRemoveFromQueue}) {
    HapticFeedback.mediumImpact();
    return showFloatingPanel(
      context,
      builder: (context) =>
          SongOptionsModal(song: song, onRemoveFromQueue: onRemoveFromQueue),
    );
  }

  final Song song;
  final VoidCallback? onRemoveFromQueue;

  const SongOptionsModal(
      {super.key, required this.song, this.onRemoveFromQueue});

  @override
  State<SongOptionsModal> createState() => _SongOptionsModalState();
}

class _SongOptionsModalState extends State<SongOptionsModal> {
  late bool _isStarred;

  @override
  void initState() {
    super.initState();
    _isStarred = widget.song.starred ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final playerProvider = Provider.of<PlayerProvider>(context, listen: false);
    final dividerColor = isDark ? AppTheme.darkDivider : AppTheme.lightDivider;
    // v151: lokale Songs wie bisher, Server-Songs über den Tag-Editor-Dienst.
    final canDelete = SongMenuActions.canDeletePermanently(widget.song) ||
        !widget.song.isLocal;
    final canDownload = SongMenuActions.canDownload(widget.song);
    final downloaded = SongMenuActions.isDownloaded(widget.song);

    // Material statt Container+BoxDecoration: ListTile malt Hintergrund und
    // Ink-Effekte auf dem nächsten Material-Vorfahren; eine farbige
    // DecoratedBox dazwischen verdeckt sie (und löst eine Assertion aus).
    return Material(
      color: isDark ? const Color(0xFF323232) : Colors.white, // v157: heller (vorher 282828)
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            // Kopfzeile: nur Titel + Herz-Icon, kein Cover mehr hier.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.song.title,
                      // v151: weniger fett
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      _isStarred ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                      color: _isStarred ? theme.colorScheme.primary : null,
                    ),
                    onPressed: () => _toggleFavorite(context),
                  ),
                ],
              ),
            ),
            // v151: lange Trennlinie unter dem Titel entfernt.
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 4),
                    _OptionTile(
                      icon: CupertinoIcons.info,
                      title: 'Titel-Infos',
                      onTap: () {
                        Navigator.pop(context);
                        SongInfoModal.show(context, widget.song);
                      },
                    ),
                    if (widget.onRemoveFromQueue != null)
                      _OptionTile(
                        icon: Icons.remove_circle_outline,
                        title: 'Von dieser Warteschlange entfernen',
                        onTap: () {
                          Navigator.pop(context);
                          widget.onRemoveFromQueue!();
                        },
                      ),
                    Divider(height: 17, indent: 16, endIndent: 16, color: dividerColor),
                    _OptionTile(
                      icon: Icons.skip_next, // 1.25.0
                      title: 'Nach dem aktuellen Titel spielen',
                      onTap: () {
                        playerProvider.addToQueueNext(widget.song);
                        Navigator.pop(context);
                      },
                    ),
                    _OptionTile(
                      iconWidget: const QueueAppendIcon(),
                      title: 'Zur aktuellen Warteschlange hinzufügen',
                      onTap: () {
                        playerProvider.addAllToQueue([widget.song]);
                        Navigator.pop(context);
                      },
                    ),
                    _OptionTile(
                      icon: Icons.queue_music,
                      title: 'Zu Warteschlange hinzufügen',
                      onTap: () {
                        Navigator.pop(context);
                        QueuePickerDialog.show(context, [widget.song]);
                      },
                    ),
                    _OptionTile(
                      icon: Icons.playlist_add,
                      title: 'Zu Wiedergabelisten hinzufügen',
                      onTap: () {
                        Navigator.pop(context);
                        SongMenuActions.showPlaylistPicker(context, widget.song);
                      },
                    ),
                    Divider(height: 17, indent: 16, endIndent: 16, color: dividerColor),
                    _OptionTile(
                      icon: Icons.play_circle_outline_rounded,
                      title: 'Vorschau',
                      onTap: () {
                        Navigator.pop(context);
                        SongPreviewPanel.show(context, widget.song);
                      },
                    ),
                    // v182: nur im Warteschlangen-Tab.
                    if (widget.onRemoveFromQueue != null)
                      _OptionTile(
                        icon: Icons.keyboard_tab_rounded,
                        title: playerProvider.stopAfterSongId == widget.song.id
                            ? 'Nicht mehr nach diesem Lied aufhören'
                            : 'Hören Sie nach diesem Lied auf',
                        onTap: () {
                          final on =
                              playerProvider.stopAfterSongId == widget.song.id;
                          playerProvider
                              .setStopAfterSong(on ? null : widget.song.id);
                          Navigator.pop(context);
                        },
                      ),
                    _OptionTile(
                      icon: Icons.edit, // v135: Stift
                      title: 'Tags bearbeiten',
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute(
                            builder: (_) => TagEditorScreen(song: widget.song),
                          ),
                        );
                      },
                    ),
                    // v151: wie im Player-Menü (über den Tag-Editor-Dienst).
                    _OptionTile(
                      icon: Icons.drive_file_move_rounded,
                      title: 'In Ordner verschieben',
                      enabled: !widget.song.isLocal,
                      onTap: widget.song.isLocal
                          ? null
                          : () {
                              Navigator.pop(context);
                              ServerFileActions.moveToFolder(
                                  context, widget.song);
                            },
                    ),
                    _OptionTile(
                      iconWidget: const AudioCutterIcon(),
                      title: 'Audio-Cutter',
                      enabled: !widget.song.isLocal,
                      onTap: widget.song.isLocal
                          ? null
                          : () {
                              Navigator.pop(context);
                              AudioCutterScreen.open(context, widget.song);
                            },
                    ),
                    _OptionTile(
                      icon: Icons.speed_rounded,
                      title: 'Wiedergabegeschwindigkeit und Tonhöhe',
                      onTap: () {
                        Navigator.pop(context);
                        SongMenuActions.showSpeedPitchDialog(context, playerProvider);
                      },
                    ),
                    const _OptionTile(
                      icon: Icons.share_rounded,
                      title: 'Teilen',
                      enabled: false,
                    ),
                    _OptionTile(
                      icon: Icons.download_rounded,
                      title: downloaded
                          ? 'Nochmals herunterladen'
                          : 'Song herunterladen',
                      enabled: canDownload,
                      onTap: canDownload
                          ? () {
                              Navigator.pop(context);
                              SongMenuActions.downloadSong(
                                  context, widget.song);
                            }
                          : null,
                    ),
                    _OptionTile(
                      icon: Icons.delete_forever_rounded,
                      title: 'Dauerhaft löschen',
                      enabled: canDelete,
                      onTap: canDelete
                          ? () {
                              Navigator.pop(context);
                              if (widget.song.isLocal) {
                                SongMenuActions.deleteLocalSongPermanently(
                                    context, widget.song);
                              } else {
                                ServerFileActions.deletePermanently(
                                    context, widget.song);
                              }
                            }
                          : null,
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleFavorite(BuildContext context) async {
    final subsonicService = Provider.of<SubsonicService>(context, listen: false);
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);

    try {
      if (_isStarred) {
        await subsonicService.unstar(id: widget.song.id);
        setState(() => _isStarred = false);
        if (mounted) {
          messenger.showSnackBar(SnackBar(
            content: Text(l10n.removedFromLikedSongs),
            duration: const Duration(seconds: 2),
          ));
        }
      } else {
        await subsonicService.star(id: widget.song.id);
        setState(() => _isStarred = true);
        if (mounted) {
          messenger.showSnackBar(SnackBar(
            content: Text(l10n.addedToLikedSongs),
            duration: const Duration(seconds: 2),
          ));
        }
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(
          content: Text('${l10n.error}: ${e.toString()}'),
          duration: const Duration(seconds: 2),
        ));
      }
    }
  }
}

class _OptionTile extends StatelessWidget {
  final IconData? icon;
  final Widget? iconWidget;
  final String title;
  final VoidCallback? onTap;
  final Color? iconColor;
  final bool enabled;

  const _OptionTile({
    this.icon,
    this.iconWidget,
    required this.title,
    this.onTap,
    this.iconColor,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final disabledColor = theme.disabledColor;
    // v154: Text und Symbole im Weiß des Titels oben (titleMedium).
    final textWhite =
        theme.textTheme.titleMedium?.color ?? theme.colorScheme.onSurface;
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: ListTile(
        minTileHeight: 49, // v155: Zeile 2 px niedriger (Standard 56)
        leading: IconTheme.merge(
          data: IconThemeData(
            size: 24,
            // v156: Symbole wieder im ursprünglichen Weiß (onSurface).
            color: enabled
                ? (iconColor ?? theme.colorScheme.onSurface)
                : disabledColor,
          ),
          child: iconWidget ?? Icon(icon),
        ),
        title: Text(title,
            style: TextStyle(
                fontWeight: FontWeight.w400,
                fontFamily: 'MiSans',
                fontFamilyFallback: const ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
                fontSize: 16,
                letterSpacing: 0,
                color: enabled ? textWhite : disabledColor)),
        onTap: enabled ? onTap : null,
      ),
    );
  }
}
