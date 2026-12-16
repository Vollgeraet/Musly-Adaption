import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/song.dart';
import '../../services/player_ui_settings_service.dart';

/// Selbst erstellte / bearbeitete Songtexte, lokal pro Song gespeichert.
class CustomLyricsStore {
  static String _key(String songId) => 'custom_lyrics_$songId';

  static Future<String?> load(String songId) async {
    final prefs = await SharedPreferences.getInstance();
    final text = prefs.getString(_key(songId));
    return (text == null || text.trim().isEmpty) ? null : text;
  }

  static Future<void> save(String songId, String text) async {
    final prefs = await SharedPreferences.getInstance();
    if (text.trim().isEmpty) {
      await prefs.remove(_key(songId));
    } else {
      await prefs.setString(_key(songId), text);
    }
  }
}

/// Dateiname des Songs für den Hinweis "kein Songtext".
String lyricsFileNameFor(Song song) {
  final path = song.path;
  if (path != null && path.trim().isNotEmpty) {
    final parts = path.split(RegExp(r'[\\/]'));
    if (parts.last.isNotEmpty) return parts.last;
  }
  final suffix = (song.suffix ?? '').isNotEmpty ? '.${song.suffix}' : '';
  return '${song.title}$suffix';
}

/// Textstil für Songtexte aus den gemerkten Einstellungen
/// (Größe klein/mittel/groß, Schriftart Standard/Serif).
TextStyle lyricsTextStyle({
  double baseSize = 24,
  FontWeight weight = FontWeight.bold,
  Color color = Colors.white,
  double? height,
}) {
  final s = PlayerUiSettingsService();
  return TextStyle(
    fontSize: baseSize * s.getLyricsFontScale(),
    fontWeight: weight,
    color: color,
    height: height,
    fontFamily: s.getLyricsSerif() ? 'serif' : null,
  );
}

TextAlign lyricsTextAlign() {
  switch (PlayerUiSettingsService().getLyricsAlignment()) {
    case 'center':
      return TextAlign.center;
    case 'right':
      return TextAlign.right;
    default:
      return TextAlign.left;
  }
}

Color _red(BuildContext context) => Theme.of(context).colorScheme.primary;

// ---------------------------------------------------------------------------
// Segment-Leiste: gemeinsamer Rahmen, gerade Trennwände, nur die äußeren
// Ecken gerundet; der aktive Teil hat roten Rand und leicht rote Füllung.
// ---------------------------------------------------------------------------
class _SegmentRow extends StatelessWidget {
  final List<Widget Function(Color color)> children;
  final int selected;
  final ValueChanged<int> onSelect;

  const _SegmentRow({
    required this.children,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _red(context);
    final border = scheme.onSurface.withValues(alpha: 0.25);
    final n = children.length;
    // v87: Rahmen per CustomPainter (Flutter erlaubt keine gerundeten Ecken
    // bei unterschiedlich gefärbten Rändern – das ließ die Segmente leer).
    return SizedBox(
      height: 50,
      child: CustomPaint(
        painter: _SegmentPainter(
          count: n,
          selected: selected,
          border: border,
          accent: accent,
        ),
        child: Row(
          children: List.generate(n, (i) {
            final active = i == selected;
            return Expanded(
              child: InkWell(
                onTap: () => onSelect(i),
                child: Center(
                  child: children[i](active ? accent : scheme.onSurface),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _SegmentPainter extends CustomPainter {
  final int count;
  final int selected;
  final Color border;
  final Color accent;

  _SegmentPainter({
    required this.count,
    required this.selected,
    required this.border,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const r = Radius.circular(6);
    const w = 1.0;
    final l = w / 2, t = w / 2, rt = size.width - w / 2, b = size.height - w / 2;
    final seg = size.width / count;
    final grey = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = border;
    canvas.drawRRect(RRect.fromLTRBR(l, t, rt, b, r), grey);
    for (var i = 1; i < count; i++) {
      canvas.drawLine(Offset(seg * i, t), Offset(seg * i, b), grey);
    }
    final x0 = selected == 0 ? l : seg * selected;
    final x1 = selected == count - 1 ? rt : seg * (selected + 1);
    final rr = RRect.fromLTRBAndCorners(
      x0, t, x1, b,
      topLeft: selected == 0 ? r : Radius.zero,
      bottomLeft: selected == 0 ? r : Radius.zero,
      topRight: selected == count - 1 ? r : Radius.zero,
      bottomRight: selected == count - 1 ? r : Radius.zero,
    );
    canvas.drawRRect(rr, Paint()..color = accent.withValues(alpha: 0.14));
    canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w
          ..color = accent);
  }

  @override
  bool shouldRepaint(covariant _SegmentPainter old) =>
      old.selected != selected ||
      old.count != count ||
      old.border != border ||
      old.accent != accent;
}

/// Dialog "Songtext-Auftritt": Größe, Ausrichtung, Schriftart.
/// Alles wird sofort gemerkt und gilt für alle Songtexte.
Future<void> showLyricsAppearanceDialog(
    BuildContext context, VoidCallback onChanged) {
  final s = PlayerUiSettingsService();
  return showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) {
        final size = s.getLyricsTextSize();
        final align = switch (s.getLyricsAlignment()) {
          'center' => 1,
          'right' => 2,
          _ => 0,
        };
        final serif = s.getLyricsSerif();
        return AlertDialog(
          title: const Text('Songtext-Auftritt'),
          contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SegmentRow(
                selected: size,
                onSelect: (i) async {
                  await s.setLyricsTextSize(i);
                  setD(() {});
                  onChanged();
                },
                children: [
                  (c) => Text('T', style: TextStyle(fontSize: 15, color: c)),
                  (c) => Text('T', style: TextStyle(fontSize: 21, color: c)),
                  (c) => Text('T', style: TextStyle(fontSize: 29, color: c)),
                ],
              ),
              const SizedBox(height: 14),
              _SegmentRow(
                selected: align,
                onSelect: (i) async {
                  await s.setLyricsAlignment(
                      const ['left', 'center', 'right'][i]);
                  setD(() {});
                  onChanged();
                },
                children: [
                  (c) => Icon(Icons.format_align_left, color: c),
                  (c) => Icon(Icons.format_align_center, color: c),
                  (c) => Icon(Icons.format_align_right, color: c),
                ],
              ),
              const SizedBox(height: 14),
              _SegmentRow(
                selected: serif ? 1 : 0,
                onSelect: (i) async {
                  await s.setLyricsSerif(i == 1);
                  setD(() {});
                  onChanged();
                },
                children: [
                  (c) => Text('Abc', style: TextStyle(fontSize: 18, color: c)),
                  (c) => Text('Abc',
                      style: TextStyle(
                          fontSize: 18, color: c, fontFamily: 'serif')),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('SCHLIESSEN', style: TextStyle(color: _red(ctx))),
            ),
          ],
        );
      },
    ),
  );
}

/// Suchmaschinen für die Songtext-Suche; die Auswahl wird jedes Mal abgefragt.
const _searchEngines = <String, String>{
  'Google': 'https://www.google.com/search?q=',
  'DuckDuckGo': 'https://duckduckgo.com/?q=',
  'Startpage': 'https://www.startpage.com/do/search?q=',
  'Bing': 'https://www.bing.com/search?q=',
  'Ecosia': 'https://www.ecosia.org/search?q=',
};

Future<void> searchLyricsOnline(BuildContext context, Song song) async {
  final engine = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Suchmaschine wählen'),
      children: _searchEngines.keys
          .map((name) => SimpleDialogOption(
                onPressed: () => Navigator.of(ctx).pop(name),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(name, style: const TextStyle(fontSize: 16)),
                ),
              ))
          .toList(),
    ),
  );
  if (engine == null) return;
  final query = '${song.artist ?? ''} ${song.title} lyrics'.trim();
  final uri = Uri.parse(_searchEngines[engine]! + Uri.encodeQueryComponent(query));
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Vollbild-Editor zum Erstellen/Bearbeiten des Songtexts.
/// Gibt den gespeicherten Text zurück (oder null bei Abbruch).
class LyricsEditorScreen extends StatefulWidget {
  final Song song;
  final String initialText;

  const LyricsEditorScreen({
    super.key,
    required this.song,
    required this.initialText,
  });

  static Future<String?> open(
      BuildContext context, Song song, String initialText) {
    return Navigator.of(context, rootNavigator: true).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => LyricsEditorScreen(song: song, initialText: initialText),
      ),
    );
  }

  @override
  State<LyricsEditorScreen> createState() => _LyricsEditorScreenState();
}

class _LyricsEditorScreenState extends State<LyricsEditorScreen> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialText);
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Tastatur zuerst schließen, dann den Editor – vermeidet kurzes
  /// Überlaufen der Seite darunter.
  Future<void> _close(String? result) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (mounted) Navigator.of(context).pop(result);
  }

  void _selectAll() {
    _focus.requestFocus();
    _ctrl.selection =
        TextSelection(baseOffset: 0, extentOffset: _ctrl.text.length);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final clip = data?.text;
    if (clip == null || clip.isEmpty) return;
    final sel = _ctrl.selection;
    final text = _ctrl.text;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final newText = text.replaceRange(start, end, clip);
    _ctrl.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + clip.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _red(context);
    final border = scheme.onSurface.withValues(alpha: 0.35);

    Widget squareButton({required Widget child, required VoidCallback onTap}) {
      return OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(60, 46),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          side: BorderSide(color: border),
          foregroundColor: scheme.onSurface,
        ),
        child: child,
      );
    }

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: () => _close(null),
                    icon: const Icon(Icons.close),
                    iconSize: 26,
                  ),
                  Expanded(
                    child: Text(
                      widget.song.title,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 16,
                          color: scheme.onSurface.withValues(alpha: 0.8)),
                    ),
                  ),
                  IconButton.filled(
                    onPressed: () => _close(_ctrl.text),
                    style: IconButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.check),
                    iconSize: 28,
                  ),
                ],
              ),
              const SizedBox(height: 28),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  style: const TextStyle(fontSize: 18),
                  decoration: InputDecoration(
                    hintText: 'Eingebetteter Songtext',
                    contentPadding: const EdgeInsets.all(18),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: accent),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  squareButton(
                    onTap: () => searchLyricsOnline(context, widget.song),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.search, color: accent),
                        const SizedBox(width: 6),
                        const Text('Suche', style: TextStyle(fontSize: 17)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Tooltip(
                    message: 'Alles auswählen',
                    child: squareButton(
                      onTap: _selectAll,
                      child: const Icon(Icons.select_all),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Tooltip(
                    message: 'Einfügen',
                    child: squareButton(
                      onTap: _paste,
                      child: const Icon(Icons.content_paste),
                    ),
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
