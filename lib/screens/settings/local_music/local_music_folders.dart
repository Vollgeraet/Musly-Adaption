import 'dart:io';

import 'package:flutter/material.dart';
import 'package:musly/services/local_music_service.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:path/path.dart' as p;

import 'local_music_dialogs.dart';
import 'local_music_ui.dart';

/// "Zu scannende Ordner". Änderungen gelten erst nach dem Haken.
class ScanFoldersScreen extends StatefulWidget {
  const ScanFoldersScreen({super.key});

  @override
  State<ScanFoldersScreen> createState() => _ScanFoldersScreenState();
}

class _ScanFoldersScreenState extends State<ScanFoldersScreen> {
  final _service = LocalMusicService();
  late final List<String> _folders = List.of(_service.scanFolders);
  late bool _all = _service.scanAllFolders;

  Future<void> _add() async {
    final folder = await FolderChooserDialog.show(context,
        action: 'Diesen Ordner hinzufügen');
    if (folder == null || !mounted) return;
    setState(() {
      _all = false;
      // Unterordner sind im übergeordneten Ordner schon enthalten.
      if (_folders.any((f) => p.equals(f, folder) || p.isWithin(f, folder))) {
        return;
      }
      _folders
        ..removeWhere((f) => p.isWithin(folder, f))
        ..add(folder);
    });
  }

  void _save() {
    _service.setScanFolders(_folders, all: _all);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return Scaffold(
      backgroundColor: ui.page,
      floatingActionButton: FloatingActionButton(
        backgroundColor: ui.accent,
        foregroundColor: AppTheme.onAccent(ui.accent),
        shape: const CircleBorder(),
        tooltip: 'Übernehmen',
        onPressed: _save,
        child: const Icon(Icons.check),
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _service,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.fromLTRB(36, 36, 36, 96),
            children: [
              Text('Zu scannende Ordner', style: ui.style(34)),
              const SizedBox(height: 14),
              Text(
                  'Wählen Sie die Ordner aus, in denen Sie Ihre Audiodateien '
                  'aufbewahren.',
                  style: ui.style(15.5, color: ui.muted)),
              const SizedBox(height: 22),
              if (_all)
                _card(
                  ui,
                  icon: Icons.folder_special_outlined,
                  title: 'Alle Ordner scannen',
                  subtitle: _service.hasFullAccess
                      ? null
                      : LocalLink('Eingeschränkter Zugang* (Mehr wissen)',
                          size: 13,
                          onTap: () => showLimitedAccessDialog(context)),
                  onRemove: () => setState(() => _all = false),
                )
              else ...[
                for (final folder in _folders)
                  _card(
                    ui,
                    icon: Icons.folder_outlined,
                    title: p.basename(folder).isEmpty
                        ? folder
                        : p.basename(folder),
                    subtitle: Text(folderLabel(folder),
                        style: ui.style(13, color: ui.muted)),
                    onRemove: () => setState(() => _folders.remove(folder)),
                  ),
                if (_folders.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text('Kein Ordner gewählt, es wird nichts gescannt.',
                        style: ui.style(14.5, color: ui.muted)),
                  ),
              ],
              const SizedBox(height: 8),
              _button(ui, Icons.create_new_folder, 'Ordner hinzufügen', _add),
              if (!_all) ...[
                const SizedBox(height: 12),
                _button(ui, Icons.folder_special_outlined,
                    'Alle Ordner scannen', () => setState(() => _all = true)),
              ],
              const SizedBox(height: 22),
              Divider(height: 1, color: ui.line),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: LocalLink(
                  'Ausgeschlossene Ordner: ${_service.excludedFolders.length}',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const ExcludedFoldersScreen())),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(LocalUi ui,
      {required IconData icon,
      required String title,
      Widget? subtitle,
      required VoidCallback onRemove}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 10, 6, 10),
      decoration: BoxDecoration(
        border: Border.all(color: ui.line, width: 1.5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Icon(icon, color: ui.muted),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: ui.style(15.5)),
                if (subtitle != null) subtitle,
              ],
            ),
          ),
          IconButton(
            tooltip: 'Entfernen',
            icon: Icon(Icons.cancel, color: ui.muted, size: 22),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }

  Widget _button(
      LocalUi ui, IconData icon, String label, VoidCallback onPressed) {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: ui.accent,
          side: BorderSide(color: ui.line),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 22),
        label: Text(label.toUpperCase(),
            style: const TextStyle(fontSize: 15, letterSpacing: 1)),
      ),
    );
  }
}

/// "Ausgeschlossene Ordner". Änderungen gelten erst nach dem Haken.
class ExcludedFoldersScreen extends StatefulWidget {
  const ExcludedFoldersScreen({super.key});

  @override
  State<ExcludedFoldersScreen> createState() => _ExcludedFoldersScreenState();
}

class _ExcludedFoldersScreenState extends State<ExcludedFoldersScreen> {
  final _service = LocalMusicService();
  late final List<String> _folders = List.of(_service.excludedFolders);

  Future<void> _add() async {
    final folder = await FolderChooserDialog.show(context,
        action: 'Diesen Ordner vom Scannen ausschließen');
    if (folder == null || !mounted) return;
    if (_folders.any((f) => p.equals(f, folder))) return;
    setState(() => _folders.add(folder));
  }

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return LocalPage(
      title: 'Ausgeschlossene Ordner',
      actions: [
        IconButton(
          tooltip: 'Übernehmen',
          icon: Icon(Icons.check, color: ui.accent),
          onPressed: () {
            _service.setExcludedFolders(_folders);
            Navigator.of(context).pop();
          },
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Text(
                'Titel in den aufgeführten Ordnern und deren Unterordnern '
                'werden nicht gescannt.',
                style: ui.style(15, color: ui.muted)),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(36, 0, 36, 20),
              decoration: BoxDecoration(
                border: Border.all(color: ui.line, width: 1.5),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      children: [
                        for (final folder in _folders)
                          ListTile(
                            horizontalTitleGap: 4,
                            contentPadding: const EdgeInsets.only(
                                left: 4, right: 12),
                            leading: IconButton(
                              tooltip: 'Entfernen',
                              icon: Icon(Icons.remove_circle_outline,
                                  color: ui.text),
                              onPressed: () =>
                                  setState(() => _folders.remove(folder)),
                            ),
                            title: Text(folderLabel(folder),
                                style: ui.style(14.5)),
                          ),
                      ],
                    ),
                  ),
                  Divider(height: 1.5, thickness: 1.5, color: ui.line),
                  InkWell(
                    onTap: _add,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 13),
                      child: Row(
                        children: [
                          Icon(Icons.add, color: ui.text),
                          const SizedBox(width: 14),
                          Text('Ordner hinzufügen', style: ui.style(15.5)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Einen Ordner auswählen": blättert durch die Ordner des Geräts.
class FolderChooserDialog extends StatefulWidget {
  final String action;
  const FolderChooserDialog._(this.action);

  static Future<String?> show(BuildContext context,
      {required String action}) async {
    if (!await LocalMusicService().requestPermission()) return null;
    if (!context.mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (_) => FolderChooserDialog._(action),
    );
  }

  @override
  State<FolderChooserDialog> createState() => _FolderChooserDialogState();
}

class _FolderChooserDialogState extends State<FolderChooserDialog> {
  List<String> _roots = const [];

  /// null = Auswahl der Speichergeräte (nur bei mehreren).
  String? _current;
  List<String> _children = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _roots = await LocalMusicService().storageRoots();
    if (mounted) await _open(_roots.length == 1 ? _roots.first : null);
  }

  Future<void> _open(String? folder) async {
    setState(() {
      _current = folder;
      _loading = true;
    });
    var children = <String>[];
    if (folder == null) {
      children = _roots;
    } else {
      final hidden = LocalMusicService().scanHiddenFolders;
      try {
        await for (final e in Directory(folder).list(followLinks: false)) {
          if (e is Directory && (hidden || !p.basename(e.path).startsWith('.'))) {
            children.add(e.path);
          }
        }
      } catch (_) {
        // Nicht lesbarer Ordner: leer anzeigen.
      }
      children.sort((a, b) => p
          .basename(a)
          .toLowerCase()
          .compareTo(p.basename(b).toLowerCase()));
    }
    if (!mounted || _current != folder) return;
    setState(() {
      _children = children;
      _loading = false;
    });
  }

  bool get _isRoot => _current == null || _roots.contains(_current);

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    final current = _current;
    final canGoUp = current != null && (!_isRoot || _roots.length > 1);

    return Dialog(
      backgroundColor: ui.dialog,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 26, vertical: 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
              child: Text('Einen Ordner auswählen', style: ui.style(20)),
            ),
            Divider(height: 1, color: ui.line),
            if (canGoUp)
              ListTile(
                dense: true,
                leading: Icon(Icons.arrow_upward, color: ui.muted),
                title: Text(folderLabel(current), style: ui.style(14)),
                onTap: () => _open(_isRoot ? null : p.dirname(current)),
              ),
            Expanded(
              child: _loading
                  ? const SizedBox.shrink()
                  : _children.isEmpty
                      ? Center(
                          child: Text('Keine Unterordner',
                              style: ui.style(14.5, color: ui.muted)))
                      : ListView.builder(
                          itemCount: _children.length,
                          itemBuilder: (_, i) {
                            final folder = _children[i];
                            return ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              leading:
                                  Icon(Icons.folder_outlined, color: ui.muted),
                              title: Text(
                                  current == null
                                      ? storageName(folder)
                                      : p.basename(folder),
                                  style: ui.style(15.5)),
                              subtitle: Text(folderLabel(folder),
                                  style: ui.style(12.5, color: ui.muted)),
                              onTap: () => _open(folder),
                            );
                          },
                        ),
            ),
            Divider(height: 1, color: ui.line),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: ui.accent,
                        foregroundColor: AppTheme.onAccent(ui.accent),
                        disabledBackgroundColor: ui.line,
                        disabledForegroundColor: ui.muted,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                      ),
                      // Der ganze Speicher lässt sich nicht auswählen, dafür
                      // gibt es "Alle Ordner scannen".
                      onPressed: _isRoot
                          ? null
                          : () => Navigator.of(context).pop(current),
                      child: Text(widget.action.toUpperCase(),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 14, letterSpacing: 0.8)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ui.accent,
                      side: BorderSide(color: ui.line),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('ABBRECHEN',
                        style: TextStyle(fontSize: 14, letterSpacing: 0.8)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
