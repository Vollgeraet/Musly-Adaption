import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/subsonic_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/floating_toast.dart';
import 'package:musly/utils/context_extensions.dart';

/// v145: Audio-Cutter (Musicolet-Vorbild). Tonspur, Start/Ende per roter
/// Griffe oder ±-Knöpfe, weißer Abspielknopf, Formatwahl. Schneiden und
/// Umwandeln übernimmt der Tag-Editor-Dienst (ffmpeg) auf dem Server.
class AudioCutterScreen extends StatefulWidget {
  final Song song;
  const AudioCutterScreen({super.key, required this.song});

  static Future<void> open(BuildContext context, Song song) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => AudioCutterScreen(song: song)),
    );
  }

  @override
  State<AudioCutterScreen> createState() => _AudioCutterScreenState();
}

const _border = Color(0xFF3D3D3D);
const _steps = [0.01, 0.1, 0.25, 1.0, 5.0];
const _formats = [
  ('m4a128', 'M4A', '128 kbps'),
  ('m4a320', 'M4A', '320 kbps'),
  ('flac', 'FLAC', 'lossless'),
];

String _fmtTime(double secs) {
  if (secs < 0) secs = 0;
  final totalCs = (secs * 100).round();
  final m = totalCs ~/ 6000;
  final s = (totalCs ~/ 100) % 60;
  final cs = totalCs % 100;
  return '$m:${s.toString().padLeft(2, '0')}.${cs.toString().padLeft(2, '0')}';
}

String _fmtShort(double secs) {
  final t = secs.round();
  return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
}

String _fmtSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

String _stepLabel(double s) =>
    s < 1 ? '${s.toString().replaceFirst('0.', '.')} s' : '${s.toInt()} s';

class _AudioCutterScreenState extends State<AudioCutterScreen> {
  late final SubsonicService _subsonic =
      Provider.of<SubsonicService>(context, listen: false);
  late final PlayerProvider _main =
      Provider.of<PlayerProvider>(context, listen: false);
  late final LibraryProvider _library =
      Provider.of<LibraryProvider>(context, listen: false);

  // Eigene Player wie bei der Song-Vorschau (ohne Audiofokus-Verwaltung).
  final AudioPlayer _player = AudioPlayer(
    handleInterruptions: false,
    handleAudioSessionActivation: false,
  );
  final AudioPlayer _prepPlayer = AudioPlayer(
    handleInterruptions: false,
    handleAudioSessionActivation: false,
  );
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<PlayerState>? _prepStateSub;

  String? _path;
  String? _error;
  bool _loading = true;
  double _duration = 0;
  List<double> _peaks = const [];

  double _start = 0;
  double _end = 0;
  double _pos = 0;
  bool _playing = false;
  double _startStep = 0.25;
  double _endStep = 0.25;
  String _format = 'm4a320';

  bool _preparing = false;
  Map<String, dynamic>? _prep;
  String? _prepLocal;
  bool _prepPlaying = false;
  bool _committing = false;

  String get _fileName {
    final p = _path ?? widget.song.path ?? widget.song.title;
    final i = p.lastIndexOf('/');
    return i >= 0 ? p.substring(i + 1) : p;
  }

  @override
  void initState() {
    super.initState();
    if (_main.isPlaying) _main.pause();
    _init();
  }

  Future<void> _init() async {
    try {
      String? path = widget.song.path;
      try {
        final fresh = await _subsonic.fetchSongPath(widget.song.id);
        if (fresh != null && fresh.isNotEmpty) path = fresh;
      } catch (_) {}
      if (path == null || path.isEmpty) {
        throw Exception('Pfad des Titels unbekannt.');
      }
      _path = path;
      final wf = await _subsonic.cutterWaveform(path);
      final source = await _main.buildAudioSourceForSong(widget.song);
      await _player.setAudioSource(source);
      _posSub = _player.positionStream.listen((p) {
        if (!mounted || _dragging == _Handle.play) return;
        setState(() => _pos = p.inMilliseconds / 1000.0);
      });
      _stateSub = _player.playerStateStream.listen((s) {
        if (!mounted) return;
        final playing =
            s.playing && s.processingState != ProcessingState.completed;
        if (playing != _playing) setState(() => _playing = playing);
        if (s.processingState == ProcessingState.completed) {
          _player.pause();
          _player.seek(Duration.zero);
        }
      });
      _prepStateSub = _prepPlayer.playerStateStream.listen((s) {
        if (!mounted) return;
        final playing =
            s.playing && s.processingState != ProcessingState.completed;
        if (playing != _prepPlaying) setState(() => _prepPlaying = playing);
        if (s.processingState == ProcessingState.completed) {
          _prepPlayer.pause();
          _prepPlayer.seek(Duration.zero);
        }
      });
      if (!mounted) return;
      setState(() {
        _duration = wf.duration > 0
            ? wf.duration
            : (widget.song.duration ?? 0).toDouble();
        _peaks = wf.peaks;
        _start = 0;
        _end = _duration;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _stateSub?.cancel();
    _prepStateSub?.cancel();
    _player.dispose();
    _prepPlayer.dispose();
    _discardPrep();
    super.dispose();
  }

  void _discardPrep() {
    final prep = _prep;
    if (prep != null && !_committing) {
      _subsonic.cutterDiscard(prep['id'].toString());
    }
    final local = _prepLocal;
    if (local != null) {
      try {
        File(local).deleteSync();
      } catch (_) {}
    }
    _prep = null;
    _prepLocal = null;
  }

  /// Jede Änderung an Start/Ende/Format macht die Vorbereitung ungültig.
  void _changed(VoidCallback fn) {
    setState(() {
      fn();
      if (_prep != null) {
        _prepPlayer.stop();
        _discardPrep();
      }
    });
  }

  void _setStart(double v) => _changed(() {
        final hi = (_end - 0.1) < 0 ? 0.0 : _end - 0.1;
        _start = v.clamp(0.0, hi).toDouble();
      });

  void _setEnd(double v) => _changed(() {
        final lo = (_start + 0.1) > _duration ? _duration : _start + 0.1;
        _end = v.clamp(lo, _duration).toDouble();
      });

  Future<void> _seek(double secs) async {
    final v = secs.clamp(0.0, _duration).toDouble();
    setState(() => _pos = v);
    await _player.seek(Duration(milliseconds: (v * 1000).round()));
  }

  void _togglePlay() {
    if (_prepPlaying) _prepPlayer.pause();
    _playing ? _player.pause() : _player.play();
  }

  // ---------------------------------------------------------------- Ziehen
  _Handle? _dragging;

  double _xToSecs(double x, double width) =>
      (x / width).clamp(0.0, 1.0) * _duration;

  _Handle _nearest(Offset local, double width, double height) {
    double dx(double secs) => (local.dx - secs / _duration * width).abs();
    final topHalf = local.dy < height / 2;
    final candidates = <_Handle, double>{
      _Handle.start: dx(_start) + (topHalf ? 0 : 12),
      _Handle.end: dx(_end) + (topHalf ? 0 : 12),
      _Handle.play: dx(_pos) + (topHalf ? 12 : 0),
    };
    final best =
        candidates.entries.reduce((a, b) => a.value <= b.value ? a : b);
    return best.value < 36 ? best.key : _Handle.play;
  }

  void _dragTo(_Handle h, double secs) {
    switch (h) {
      case _Handle.start:
        _setStart(secs);
        break;
      case _Handle.end:
        _setEnd(secs);
        break;
      case _Handle.play:
        setState(() => _pos = secs);
        break;
    }
  }

  // ------------------------------------------------------------ Vorbereiten
  Future<void> _prepare() async {
    if (_path == null) return;
    _player.pause();
    setState(() => _preparing = true);
    try {
      final prep = await _subsonic.cutterPrepare(
        relativePath: _path!,
        start: _start,
        end: _end,
        format: _format,
      );
      final id = prep['id']?.toString();
      if (id == null) throw Exception('Vorbereiten fehlgeschlagen.');
      final dir = await getTemporaryDirectory();
      final local = '${dir.path}/cut_$id';
      await _subsonic.cutterDownload(id, local);
      await _prepPlayer.setAudioSource(AudioSource.file(local));
      if (!mounted) return;
      setState(() {
        _prep = prep;
        _prepLocal = local;
        _preparing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _preparing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  void _togglePrepPlay() {
    if (_playing) _player.pause();
    _prepPlaying ? _prepPlayer.pause() : _prepPlayer.play();
  }

  Future<void> _saveNew() async {
    final prep = _prep;
    if (prep == null || _path == null) return;
    final overlay = FloatingToast.overlayOf(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _committing = true);
    try {
      final newPath = await _subsonic.cutterCommit(
          id: prep['id'].toString(), relativePath: _path!, mode: 'new');
      final name = (newPath ?? '').split('/').last;
      if (overlay != null) {
        FloatingToast.showOn(overlay, 'Gespeichert: $name');
      }
      _afterCommit(null);
      navigator.pop();
    } catch (e) {
      setState(() => _committing = false);
      messenger.showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _replaceOriginal() async {
    final prep = _prep;
    if (prep == null || _path == null) return;
    final deletes = (prep['replace_deletes'] is List)
        ? (prep['replace_deletes'] as List).map((e) => e.toString()).toList()
        : <String>[];
    final changesExt = prep['replace_changes_ext'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Originaldatei ersetzen'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('„$_fileName“ wird durch den Schnitt ersetzt.'),
              if (deletes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                    deletes.length == 1
                        ? 'Dabei wird diese Datei gelöscht:'
                        : 'Dabei werden ${deletes.length} Dateien gelöscht:',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                for (final d in deletes) Text('• $d'),
              ],
              if (changesExt) ...[
                const SizedBox(height: 12),
                const Text(
                    'Das Format ändert sich. Der Titel bleibt in allen '
                    'Wiedergabelisten an seiner Stelle; Wiedergabezahlen '
                    'beginnen neu.'),
              ],
              const SizedBox(height: 12),
              const Text('Das lässt sich nicht rückgängig machen.'),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('ABBRECHEN')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('ERSETZEN')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final overlay = FloatingToast.overlayOf(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _committing = true);

    // Bei Formatwechsel ändert Navidrome die ID: Wiedergabelisten vorher
    // merken, danach mit der neuen ID an gleicher Stelle wiederherstellen.
    Map<String, List<String>> memberships = {};
    if (changesExt) {
      memberships = await _collectMemberships(widget.song.id);
    }
    try {
      final newPath = await _subsonic.cutterCommit(
          id: prep['id'].toString(), relativePath: _path!, mode: 'replace');
      if (overlay != null) {
        FloatingToast.showOn(overlay, '„${widget.song.title}“ ersetzt');
      }
      _afterCommit(changesExt
          ? _ReplaceInfo(widget.song, newPath ?? '', memberships)
          : null);
      navigator.pop();
    } catch (e) {
      setState(() => _committing = false);
      messenger.showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<Map<String, List<String>>> _collectMemberships(String songId) async {
    final out = <String, List<String>>{};
    for (final p in _library.playlists) {
      try {
        final full = await _subsonic.getPlaylist(p.id);
        final ids = (full.songs ?? const <Song>[]).map((s) => s.id).toList();
        if (ids.contains(songId)) out[p.id] = ids;
      } catch (_) {}
    }
    return out;
  }

  /// Im Hintergrund: Server neu einlesen, ggf. Wiedergabelisten/Favorit/
  /// Bewertung auf die neue ID übertragen, Bibliothek aktualisieren.
  void _afterCommit(_ReplaceInfo? info) {
    final subsonic = _subsonic;
    final library = _library;
    () async {
      try {
        await subsonic.startScanAndWait();
        if (info != null && info.newPath.isNotEmpty) {
          final old = info.oldSong;
          String? newId;
          final res = await subsonic.search(old.tagTitle,
              artistCount: 0, albumCount: 0, songCount: 50);
          for (final s in res.songs) {
            String? p = s.path;
            if (p == null || p.isEmpty) {
              try {
                p = await subsonic.fetchSongPath(s.id);
              } catch (_) {}
            }
            if (p != null &&
                (p == info.newPath || p.endsWith('/${info.newPath}'))) {
              newId = s.id;
              break;
            }
          }
          if (newId != null) {
            for (final e in info.memberships.entries) {
              final ids =
                  e.value.map((id) => id == old.id ? newId! : id).toList();
              try {
                await subsonic.replacePlaylistSongs(e.key, ids);
              } catch (_) {}
            }
            if (old.starred == true) {
              try {
                await subsonic.star(id: newId);
              } catch (_) {}
            }
            final rating = old.userRating ?? 0;
            if (rating > 0) {
              try {
                await subsonic.setRating(newId, rating);
              } catch (_) {}
            }
          }
        }
        await library.reloadLibrary();
      } catch (_) {}
    }();
  }

  // ------------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Audio-Cutter', style: TextStyle(fontSize: 18)),
            Text(_fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!, textAlign: TextAlign.center),
                  ),
                )
              : _buildBody(),
    );
  }

  Widget _buildBody() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
      child: Column(
        children: [
          _buildWaveform(),
          const SizedBox(height: 24),
          _buildTransport(),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: _TimeBox(
                  label: 'Fang hier an',
                  value: _start,
                  step: _startStep,
                  onStep: (s) => setState(() => _startStep = s),
                  onMinus: () => _setStart(_start - _startStep),
                  onPlus: () => _setStart(_start + _startStep),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _TimeBox(
                  label: 'Ende hier',
                  value: _end,
                  step: _endStep,
                  onStep: (s) => setState(() => _endStep = s),
                  onMinus: () => _setEnd(_end - _endStep),
                  onPlus: () => _setEnd(_end + _endStep),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          const Text('Format',
              style: TextStyle(fontSize: 16, color: Colors.white70)),
          const SizedBox(height: 8),
          _buildFormats(),
          const SizedBox(height: 36),
          if (_prep == null) ...[
            _filledButton(
              onTap: _preparing ? null : _prepare,
              child: _preparing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Vorbereiten', style: TextStyle(fontSize: 17)),
                        SizedBox(width: 8),
                        Icon(Icons.chevron_right_rounded, size: 22),
                      ],
                    ),
            ),
          ] else ...[
            _buildPreviewButton(),
            const SizedBox(height: 28),
            _filledButton(
              onTap: _committing ? null : _saveNew,
              child: const Text('Als neue Datei speichern',
                  style: TextStyle(fontSize: 17)),
            ),
            const SizedBox(height: 14),
            _outlinedButton(
              onTap: _committing ? null : _replaceOriginal,
              wide: true,
              child: Text(
                'Originaldatei ersetzen\n$_fileName',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.accentColor, fontSize: 16),
              ),
            ),
          ],
          const SizedBox(height: 14),
          _outlinedButton(
            onTap: () => Navigator.pop(context),
            child: const Text('Abbrechen',
                style: TextStyle(fontSize: 17, color: Colors.white70)),
          ),
        ],
      ),
    );
  }

  Widget _buildWaveform() {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      const h = 150.0;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _seek(_xToSecs(d.localPosition.dx, w)),
        onHorizontalDragStart: (d) {
          _dragging = _nearest(d.localPosition, w, h);
        },
        onHorizontalDragUpdate: (d) {
          final h0 = _dragging;
          if (h0 != null) _dragTo(h0, _xToSecs(d.localPosition.dx, w));
        },
        onHorizontalDragEnd: (_) {
          if (_dragging == _Handle.play) _seek(_pos);
          _dragging = null;
        },
        child: SizedBox(
          width: w,
          height: h,
          child: CustomPaint(
            painter: _WavePainter(
              peaks: _peaks,
              start: _duration > 0 ? _start / _duration : 0,
              end: _duration > 0 ? _end / _duration : 1,
              pos: _duration > 0 ? _pos / _duration : 0,
              accent: context.accentColor,
              tint: context.accentTint(0.34, const Color(0xFF151515)),
            ),
          ),
        ),
      );
    });
  }

  Widget _square(Widget child, VoidCallback onTap, {double width = 50}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: width,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(4),
        ),
        child: child,
      ),
    );
  }

  Widget _buildTransport() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _square(
          Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: Colors.white),
          _togglePlay,
        ),
        const SizedBox(width: 16),
        _square(const Icon(Icons.fast_rewind_rounded, color: Colors.white),
            () => _seek(_pos - 5)),
        const SizedBox(width: 16),
        _square(const Icon(Icons.fast_forward_rounded, color: Colors.white),
            () => _seek(_pos + 5)),
        const SizedBox(width: 16),
        PopupMenuButton<int>(
          color: const Color(0xFF333333),
          offset: const Offset(0, 48),
          onSelected: (v) => v == 0 ? _setStart(_pos) : _setEnd(_pos),
          itemBuilder: (_) => [
            PopupMenuItem(
                value: 0,
                child: Text('Fang hier an: ${_fmtTime(_pos)}',
                    style: const TextStyle(fontSize: 17))),
            PopupMenuItem(
                value: 1,
                child: Text('Ende hier: ${_fmtTime(_pos)}',
                    style: const TextStyle(fontSize: 17))),
          ],
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_fmtTime(_pos),
                    style: const TextStyle(
                        fontSize: 17,
                        color: Colors.white70,
                        fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: Colors.white70),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFormats() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final f in _formats)
          GestureDetector(
            onTap: () => _changed(() => _format = f.$1),
            child: Container(
              width: 104,
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                border: Border.all(color: _format == f.$1 ? context.accentColor : _border),
                borderRadius: BorderRadius.circular(2),
              ),
              child: Column(
                children: [
                  Text(f.$2,
                      style: TextStyle(
                          fontSize: 16,
                          letterSpacing: 0.8,
                          color: _format == f.$1 ? context.accentColor : Colors.white60)),
                  Text(f.$3,
                      style: TextStyle(
                          fontSize: 16,
                          letterSpacing: 0.8,
                          color: _format == f.$1 ? context.accentColor : Colors.white60)),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPreviewButton() {
    final prep = _prep!;
    final dur = (prep['duration'] as num?)?.toDouble() ?? (_end - _start);
    final size = (prep['size'] as num?)?.toInt() ?? 0;
    return _outlinedButton(
      onTap: _togglePrepPlay,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
              _prepPlaying
                  ? Icons.pause_circle_outline_rounded
                  : Icons.play_circle_outline_rounded,
              color: context.accentColor,
              size: 30),
          const SizedBox(width: 22),
          Column(
            children: [
              const Text('Vorschau',
                  style: TextStyle(fontSize: 16, color: Colors.white)),
              Text('${_fmtShort(dur)} | ${_fmtSize(size)}',
                  style: const TextStyle(fontSize: 16, color: Colors.white)),
            ],
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }

  Widget _filledButton({required VoidCallback? onTap, required Widget child}) {
    final accent = context.accentColor;
    final onAccent = AppTheme.onAccent(accent);
    return Material(
      color: onTap == null ? accent.withValues(alpha: 0.6) : accent,
      borderRadius: BorderRadius.circular(3),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(3),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          alignment: Alignment.center,
          child: DefaultTextStyle.merge(
            style: TextStyle(color: onAccent),
            child: IconTheme.merge(
              data: IconThemeData(color: onAccent),
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  Widget _outlinedButton(
      {required VoidCallback? onTap, required Widget child, bool wide = false}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(3),
      child: Container(
        width: wide ? double.infinity : null,
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        alignment: wide ? Alignment.center : null,
        decoration: BoxDecoration(
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(3),
        ),
        child: child,
      ),
    );
  }
}

enum _Handle { start, end, play }

class _ReplaceInfo {
  final Song oldSong;
  final String newPath;
  final Map<String, List<String>> memberships;
  _ReplaceInfo(this.oldSong, this.newPath, this.memberships);
}

/// Start/Ende-Kasten: Beschriftung, Zeit, darunter − | Schrittweite | +.
class _TimeBox extends StatelessWidget {
  final String label;
  final double value;
  final double step;
  final ValueChanged<double> onStep;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  const _TimeBox({
    required this.label,
    required this.value,
    required this.step,
    required this.onStep,
    required this.onMinus,
    required this.onPlus,
  });

  @override
  Widget build(BuildContext context) {
    Widget cell(Widget child, VoidCallback? onTap) => Expanded(
          child: InkWell(
            onTap: onTap,
            child: SizedBox(height: 56, child: Center(child: child)),
          ),
        );
    const divider = SizedBox(
        width: 1, height: 56, child: ColoredBox(color: _border));
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: _border, width: 1.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Text(label,
              style: const TextStyle(fontSize: 16, color: Colors.white70)),
          const SizedBox(height: 4),
          Text(_fmtTime(value),
              style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                  fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(height: 10),
          const Divider(height: 1.5, thickness: 1.5, color: _border),
          Row(
            children: [
              cell(const Text('−', style: TextStyle(fontSize: 20)), onMinus),
              divider,
              Expanded(
                child: PopupMenuButton<double>(
                  color: const Color(0xFF333333),
                  initialValue: step,
                  onSelected: onStep,
                  itemBuilder: (_) => [
                    for (final s in _steps)
                      PopupMenuItem(value: s, child: Text(_stepLabel(s))),
                  ],
                  child: SizedBox(
                    height: 56,
                    child: Center(
                      child: Text(_stepLabel(step),
                          style: const TextStyle(
                              fontSize: 15, color: Colors.white70)),
                    ),
                  ),
                ),
              ),
              divider,
              cell(const Text('+', style: TextStyle(fontSize: 20)), onPlus),
            ],
          ),
        ],
      ),
    );
  }
}

/// Tonspur: innerhalb Start..Ende rot auf dunkelrotem Grund, außerhalb grau.
/// Rote Griffe oben, weißer Abspielknopf unten.
class _WavePainter extends CustomPainter {
  final List<double> peaks;
  final double start, end, pos;
  final Color accent, tint;
  _WavePainter({
    required this.peaks,
    required this.start,
    required this.end,
    required this.pos,
    required this.accent,
    required this.tint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const knob = 9.0;
    final top = knob;
    final bottom = size.height - knob;
    final h = bottom - top;
    final mid = top + h / 2;
    final w = size.width;
    final sx = start * w, ex = end * w;

    // Hintergrund
    canvas.drawRect(Rect.fromLTRB(0, top, w, bottom),
        Paint()..color = const Color(0xFF3C3C3C));
    canvas.drawRect(Rect.fromLTRB(sx, top, ex, bottom),
        Paint()..color = tint);

    // Tonspur
    if (peaks.isNotEmpty) {
      final n = peaks.length;
      final bar = w / n;
      final inside = Paint()..color = accent;
      final outside = Paint()..color = const Color(0xFF8E8E8E);
      for (var i = 0; i < n; i++) {
        final x = i * bar;
        final amp = (peaks[i].clamp(0.0, 1.0)) * h / 2 * 0.95;
        final p = (x + bar / 2 >= sx && x + bar / 2 <= ex) ? inside : outside;
        canvas.drawRect(
            Rect.fromLTRB(x, mid - amp, x + bar + 0.3, mid + amp), p);
      }
    }

    // Grenzen + Griffe oben
    final line = Paint()
      ..color = accent
      ..strokeWidth = 1.2;
    canvas.drawLine(Offset(sx, top), Offset(sx, bottom), line);
    canvas.drawLine(Offset(ex, top), Offset(ex, bottom), line);
    canvas.drawCircle(Offset(sx, top), knob, Paint()..color = accent);
    canvas.drawCircle(Offset(ex, top), knob, Paint()..color = accent);

    // Abspielposition: weiße Linie + Knopf unten
    final px = pos * w;
    canvas.drawLine(Offset(px, top), Offset(px, bottom),
        Paint()
          ..color = Colors.white70
          ..strokeWidth = 1);
    canvas.drawCircle(Offset(px, bottom), knob, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.accent != accent ||
      old.peaks != peaks ||
      old.start != start ||
      old.end != end ||
      old.pos != pos;
}
