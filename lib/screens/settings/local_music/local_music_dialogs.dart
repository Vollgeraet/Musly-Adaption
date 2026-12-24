import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:musly/services/local_music_service.dart';
import 'package:musly/services/local_scan_worker.dart';
import 'package:musly/theme/app_theme.dart';

import 'local_music_folders.dart';
import 'local_music_pages.dart';
import 'local_music_ui.dart';

final _service = LocalMusicService();

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

/// Was ohne "Zugriff auf alle Dateien" nicht geht, und wie man ihn erlaubt.
Future<void> showLimitedAccessDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      final ui = LocalUi.of(context);
      return LocalDialog(
        title: 'Eingeschränkter Zugang',
        actions: [
          LocalTextButton('Verstanden',
              onPressed: () => Navigator.of(context).pop()),
          LocalTextButton('Zugriff erlauben', onPressed: () async {
            final messenger = ScaffoldMessenger.maybeOf(context);
            final navigator = Navigator.of(context);
            final granted = await _service.requestFullAccess();
            navigator.pop();
            if (!granted) {
              messenger?.showSnackBar(const SnackBar(
                content: Text('Kein voller Zugriff. Öffnet sich keine '
                    'Android-Seite, fehlt die Berechtigung in der '
                    'AndroidManifest.xml.'),
                duration: Duration(seconds: 6),
              ));
            }
          }),
        ],
        child: Text(
          'Android zeigt Musly im Moment nur Musikdateien. Diese Funktionen '
          'arbeiten deshalb nicht oder nicht zuverlässig:\n\n'
          '•  Bilder wie folder.jpg oder cover.jpg\n'
          '•  Songtexte aus .lrc-Dateien\n'
          '•  versteckte Ordner und „nomedia“-Ordner\n'
          '•  Videodateien\n\n'
          'Mit „Zugriff auf alle Dateien“ geht alles davon. Musly liest dann '
          'nur die Ordner, die Sie zum Scannen ausgewählt haben.',
          style: ui.style(15),
        ),
      );
    },
  );
}

/// "Kurze Titel ausschließen"
Future<void> showMinDurationDialog(BuildContext context) => showDialog<void>(
    context: context, builder: (_) => const _MinDurationDialog());

class _MinDurationDialog extends StatefulWidget {
  const _MinDurationDialog();

  @override
  State<_MinDurationDialog> createState() => _MinDurationDialogState();
}

class _MinDurationDialogState extends State<_MinDurationDialog> {
  late final TextEditingController _minutes;
  late final TextEditingController _seconds;

  @override
  void initState() {
    super.initState();
    final value = _service.minSeconds;
    _minutes = TextEditingController(text: value > 0 ? '${value ~/ 60}' : '');
    _seconds = TextEditingController(text: value > 0 ? '${value % 60}' : '');
  }

  @override
  void dispose() {
    _minutes.dispose();
    _seconds.dispose();
    super.dispose();
  }

  void _save() {
    final minutes = int.tryParse(_minutes.text) ?? 0;
    final seconds = int.tryParse(_seconds.text) ?? 0;
    _service.setMinSeconds(minutes * 60 + seconds);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    Widget field(TextEditingController c, String hint) => SizedBox(
          width: 76,
          child: TextField(
            controller: c,
            autofocus: c == _minutes,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(2),
            ],
            cursorColor: ui.accent,
            style: ui.style(17),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: ui.style(17, color: ui.muted),
              enabledBorder:
                  OutlineInputBorder(borderSide: BorderSide(color: ui.muted)),
              focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: ui.accent, width: 2)),
            ),
          ),
        );

    return LocalDialog(
      actions: [
        LocalTextButton('Abbrechen',
            onPressed: () => Navigator.of(context).pop()),
        LocalTextButton('Speichern', onPressed: _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Titel kürzer als die nachfolgende Spieldauer werden nicht '
              'gescannt:', style: ui.style(15.5)),
          const SizedBox(height: 16),
          Row(
            children: [
              field(_minutes, 'mm'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(':', style: ui.style(18)),
              ),
              field(_seconds, 'ss'),
            ],
          ),
          const SizedBox(height: 12),
          Text('Beide Werte frei lassen oder 0:0 eingeben, um keine Titel '
              'auszuschließen.', style: ui.style(13, color: ui.muted)),
        ],
      ),
    );
  }
}

/// "Scan"
Future<void> showScanDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) {
        final ui = LocalUi.of(context);
        return LocalDialog(
          title: 'Scan',
          titleAction: IconButton(
            tooltip: 'Erweitert',
            icon: Icon(Icons.settings, color: ui.muted),
            onPressed: () => _push(context, const LocalAdvancedScreen()),
          ),
          actions: [
            LocalTextButton('Schließen',
                onPressed: () => Navigator.of(context).pop()),
          ],
          child: ListenableBuilder(
            listenable: _service,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: ui.accent,
                      foregroundColor: AppTheme.onAccent(ui.accent),
                      disabledBackgroundColor: ui.line,
                      disabledForegroundColor: ui.text,
                    ),
                    onPressed:
                        _service.isScanning ? null : () => _service.scanForMusic(),
                    child: Text(
                        _service.isScanning ? 'SCAN LÄUFT ...' : 'JETZT SCANNEN',
                        style: const TextStyle(
                            fontSize: 15.5, letterSpacing: 1.2)),
                  ),
                ),
                if (_service.isScanning) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: _service.scanProgress > 0
                        ? _service.scanProgress
                        : null,
                    color: ui.accent,
                    backgroundColor: ui.line,
                  ),
                ],
                if (_service.scanStatus.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_service.scanStatus,
                        style: ui.style(13.5, color: ui.muted)),
                  ),
                const SizedBox(height: 4),
                LocalLink('Erweitertes Scannen',
                    onTap: () => _showRereadDialog(context)),
                const SizedBox(height: 8),
                Text(
                    'Gesamtzahl der Titel in der Bibliothek: '
                    '${_service.knownCount}',
                    style: ui.style(15, color: ui.muted)),
                const SizedBox(height: 8),
                Text(
                    'Insgesamt zugängliche Titel in der Bibliothek: '
                    '${_service.songCount}',
                    style: ui.style(15, color: ui.muted)),
                const SizedBox(height: 4),
                LocalLink('Ausgeschlossen oder fehlend: '
                    '${_service.skipped.length}',
                    onTap: () => _push(context, const SkippedTracksScreen())),
                LocalLink(
                    _service.scanAllFolders
                        ? 'Zu scannende Ordner: alle'
                        : 'Zu scannende Ordner: ${_service.scanFolders.length}',
                    onTap: () => _push(context, const ScanFoldersScreen())),
                LocalLink('Ausgeschlossene Ordner: '
                    '${_service.excludedFolders.length}',
                    onTap: () => _push(context, const ExcludedFoldersScreen())),
              ],
            ),
          ),
        );
      },
    );

Future<void> _showRereadDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) => LocalDialog(
        title: 'Erweitertes Scannen',
        actions: [
          LocalTextButton('Abbrechen',
              onPressed: () => Navigator.of(context).pop()),
          LocalTextButton('Alles neu einlesen', onPressed: () {
            Navigator.of(context).pop();
            _service.scanForMusic(rereadAll: true);
          }),
        ],
        child: Text(
          'Der normale Scan liest nur neue und geänderte Dateien. Hier werden '
          'Tags und Cover aller Titel neu eingelesen. Das dauert länger und '
          'hilft, wenn Angaben veraltet sind.',
          style: LocalUi.of(context).style(15),
        ),
      ),
    );

/// "Vorgehen beim Zusammenführen von Alben"
Future<void> showAlbumMergeDialog(BuildContext context) {
  final selected = Set.of(_service.albumMergeFields);
  return showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => LocalDialog(
        title: 'Vorgehen beim Zusammenführen von Alben',
        actions: [
          LocalTextButton('Abbrechen',
              onPressed: () => Navigator.of(context).pop()),
          LocalTextButton('OK', onPressed: () {
            _service.setAlbumMergeFields(selected);
            Navigator.of(context).pop();
          }),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'Zwei Alben als gleich annehmen, wenn alle gewählten Parameter '
                'gleich sind:',
                style: LocalUi.of(context).style(15)),
            const SizedBox(height: 8),
            const LocalChoiceRow(
                label: 'Albumname', selected: true, onTap: null),
            for (final field in AlbumMergeField.values)
              LocalChoiceRow(
                label: field.label,
                selected: selected.contains(field),
                onTap: () => setState(() {
                  if (!selected.remove(field)) selected.add(field);
                }),
              ),
          ],
        ),
      ),
    ),
  );
}

/// "Benutze Dateien wie folder.jpg, cover.jpg"
Future<void> showFolderArtDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) {
        void choose(FolderArtMode mode) {
          _service.setFolderArtMode(mode);
          Navigator.of(context).pop();
        }

        return LocalDialog(
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            LocalTextButton('Zurücksetzen',
                onPressed: () => choose(FolderArtMode.singleAlbum)),
            LocalTextButton('Abbrechen',
                onPressed: () => Navigator.of(context).pop()),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_service.hasFullAccess)
                LocalLink('* Eingeschränkter Zugang (Mehr wissen)',
                    size: 13.5, onTap: () => showLimitedAccessDialog(context)),
              Text(
                  'Verwende „folder.jpg“, „AlbumArt.jpg“ usw. aus demselben '
                  'Ordner, wenn kein Cover in die Audiodatei eingebettet ist:',
                  style: LocalUi.of(context).style(15)),
              const SizedBox(height: 8),
              for (final mode in FolderArtMode.values)
                LocalChoiceRow(
                  label: mode == FolderArtMode.never || _service.hasFullAccess
                      ? mode.label
                      : '${mode.label} *',
                  selected: _service.folderArtMode == mode,
                  radio: true,
                  onTap: () => choose(mode),
                ),
            ],
          ),
        );
      },
    );

/// "Bevorzugte Songtext-Quelle"
Future<void> showLyricsSourceDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) {
        void choose(bool lrc) {
          _service.setPreferLrcFile(lrc);
          Navigator.of(context).pop();
        }

        return LocalDialog(
          title: 'Bevorzugte Songtext-Quelle',
          actions: [
            LocalTextButton('Abbrechen',
                onPressed: () => Navigator.of(context).pop()),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LocalChoiceRow(
                  label: 'Eingebetteter Songtext',
                  selected: !_service.preferLrcFile,
                  radio: true,
                  onTap: () => choose(false)),
              LocalChoiceRow(
                  label: _service.hasFullAccess ? '.LRC-Datei' : '.LRC-Datei *',
                  selected: _service.preferLrcFile,
                  radio: true,
                  onTap: () => choose(true)),
              if (!_service.hasFullAccess)
                LocalLink('* Eingeschränkter Zugang (Mehr wissen)',
                    size: 13.5, onTap: () => showLimitedAccessDialog(context)),
            ],
          ),
        );
      },
    );

/// "Unterstützte Dateitypen"
Future<void> showFileTypesDialog(BuildContext context) {
  String list(Set<String> extensions) => (extensions
          .where((e) => e != '.wma' || !Platform.isAndroid)
          .map((e) => e.substring(1))
          .toList()
        ..sort())
      .join(', ');

  return showDialog<void>(
    context: context,
    builder: (context) {
      final ui = LocalUi.of(context);
      final heading = ui.style(15.5).copyWith(
          decoration: TextDecoration.underline, decorationColor: ui.text);
      final body = ui.style(15, color: ui.muted);
      return LocalDialog(
        title: 'Unterstützte Dateitypen',
        actions: [
          LocalTextButton('OK', onPressed: () => Navigator.of(context).pop()),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Musik', style: heading),
            Text(list(localAudioExtensions), style: body),
            const SizedBox(height: 16),
            Text('Video', style: heading),
            Text(
                '${list(localVideoExtensions)}\n'
                'Nur, wenn „Videodateien scannen“ eingeschaltet ist.',
                style: body),
            if (Platform.isAndroid) ...[
              const SizedBox(height: 16),
              Text('Decoder', style: heading),
              Text(
                  'Musly spielt mit dem Decoder von Android ab. Ob seltene '
                  'Formate wie AC3 laufen, hängt vom Gerät ab.',
                  style: body),
            ],
          ],
        ),
      );
    },
  );
}

/// "Speichergeräte"
Future<void> showStorageSheet(BuildContext context) {
  final ui = LocalUi.of(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: ui.bar,
    isScrollControlled: true,
    builder: (_) => const _StorageSheet(),
  );
}

class _StorageSheet extends StatefulWidget {
  const _StorageSheet();

  @override
  State<_StorageSheet> createState() => _StorageSheetState();
}

class _StorageSheetState extends State<_StorageSheet> {
  List<(String, ({int used, int total})?)>? _devices;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final devices = <(String, ({int used, int total})?)>[];
    for (final root in await _service.storageRoots()) {
      ({int used, int total})? usage;
      if (!Platform.isWindows) {
        try {
          final df = await Process.run('df', ['-P', '-k', root])
              .timeout(const Duration(seconds: 3));
          if (df.exitCode == 0) usage = parseDiskUsage(df.stdout as String);
        } catch (_) {
          // Ohne Größenangabe anzeigen.
        }
      }
      devices.add((root, usage));
    }
    if (mounted) setState(() => _devices = devices);
  }

  static String _gb(int bytes) => '${(bytes / 1e9).round()} GB';

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.storage, color: ui.text),
                const SizedBox(width: 14),
                Text('Speichergeräte', style: ui.style(20)),
              ],
            ),
            const SizedBox(height: 18),
            for (final (root, usage) in _devices ??
                const <(String, ({int used, int total})?)>[])
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: ui.dialog,
                  border: Border.all(color: ui.line, width: 1.5),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(
                        root.startsWith('/storage/emulated')
                            ? Icons.phone_android
                            : Icons.sd_card_outlined,
                        color: ui.text),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(storageName(root), style: ui.style(15.5)),
                          if (usage != null) ...[
                            Text('${_gb(usage.used)} von ${_gb(usage.total)} belegt',
                                style: ui.style(13, color: ui.muted)),
                            const SizedBox(height: 6),
                            LinearProgressIndicator(
                              value: usage.used / usage.total,
                              color: ui.text,
                              backgroundColor: ui.line,
                            ),
                          ],
                        ],
                      ),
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
