import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:musly/utils/context_extensions.dart';
import 'package:musly/widgets/settings/settings_search_entry.dart';
import 'package:musly/widgets/settings/settings_section_card.dart';

/// Eine Seite, die durchsucht wird: ein Tab der Einstellungen oder eine
/// Unterseite.
class SettingsSearchPage {
  /// Weg dorthin, z. B. ['Speicher', 'Erweitert'].
  final List<String> path;
  final IconData icon;

  /// Nummer des Tabs, null bei einer Unterseite.
  final int? tab;
  final Widget page;

  const SettingsSearchPage(this.path, this.icon, this.page, {this.tab});
}

class SettingsHit {
  final SettingsSearchPage page;
  final String? section;
  final String title;
  final String? hint;

  const SettingsHit(this.page, this.section, this.title, this.hint);

  String get path => [
    ...page.path,
    if (section != null) _readable(section!),
    '',
  ].join(' › ').trimRight();

  /// Manche Überschriften sind ganz in Großbuchstaben.
  static String _readable(String text) => text != text.toUpperCase()
      ? text
      : text.toLowerCase().replaceAllMapped(
          RegExp(r'(^|[\s\-/])(\S)'),
          (m) => '${m[1]}${m[2]!.toUpperCase()}',
        );
}

String? _textOf(Widget? widget) =>
    widget is Text ? widget.data ?? widget.textSpan?.toPlainText() : null;

/// Geht alle Einstellungszeilen unter [root] durch, bis [onRow] true liefert.
/// So bleibt die Suche ohne eigene Liste immer auf dem Stand der Tabs.
void _visitRows(
  Element root,
  bool Function(Element row, String? section, String title, String? hint) onRow,
) {
  var done = false;
  void visit(Element element, String? section) {
    if (done) return;
    final widget = element.widget;
    String? title, hint;
    if (widget is SettingsSectionCard) {
      section = widget.title;
    } else if (widget is SettingsSearchEntry) {
      title = widget.title;
      hint = widget.hint;
    } else if (widget is ListTile) {
      title = _textOf(widget.title);
      hint = _textOf(widget.subtitle);
    }
    if (title != null) {
      done = onRow(element, section, title, hint);
      return;
    }
    element.visitChildren((child) => visit(child, section));
  }

  visit(root, null);
}

/// Trefferliste unter dem Suchfeld. Baut alle Seiten einmal unsichtbar auf und
/// liest daraus, welche Einstellungen es gibt.
class SettingsSearchResults extends StatefulWidget {
  final List<SettingsSearchPage> pages;
  final String query;
  final ValueChanged<SettingsHit> onSelected;

  /// Tipp neben die Liste.
  final VoidCallback onDismiss;

  const SettingsSearchResults({
    super.key,
    required this.pages,
    required this.query,
    required this.onSelected,
    required this.onDismiss,
  });

  @override
  State<SettingsSearchResults> createState() => _SettingsSearchResultsState();
}

class _SettingsSearchResultsState extends State<SettingsSearchResults> {
  /// Hoch genug, dass eine ListView alle ihre Zeilen baut.
  static const _hiddenHeight = 14000.0;

  late final _keys = [for (final _ in widget.pages) GlobalKey()];
  final _scroll = ScrollController();
  bool _hiddenBuilt = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Erst nach dem Aufklappen der Tastatur, sonst ruckelt sie.
    _timer = Timer(const Duration(milliseconds: 300), () {
      setState(() => _hiddenBuilt = true);
      // Nach dem ersten Aufbau und noch einmal, wenn die Tabs ihre
      // gespeicherten Werte geladen haben.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {});
        _timer = Timer(const Duration(milliseconds: 400), () {
          if (mounted) setState(() {});
        });
      });
    });
  }

  @override
  void didUpdateWidget(SettingsSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query && _scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  List<SettingsHit> _search() {
    final words = widget.query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return const [];
    bool matches(String text) {
      final lower = text.toLowerCase();
      return words.every(lower.contains);
    }

    // Treffer im Namen zuerst, danach die nur in der Beschreibung.
    final inTitle = <SettingsHit>[], inHint = <SettingsHit>[];
    for (var i = 0; i < widget.pages.length; i++) {
      final root = _keys[i].currentContext;
      if (root == null) continue;
      _visitRows(root as Element, (_, section, title, hint) {
        final hit = SettingsHit(widget.pages[i], section, title, hint);
        if (matches(title)) {
          inTitle.add(hit);
        } else if (matches('$title ${hint ?? ''} ${section ?? ''}')) {
          inHint.add(hit);
        }
        return false;
      });
    }
    return [...inTitle, ...inHint];
  }

  @override
  Widget build(BuildContext context) {
    final hits = _search();
    final typed = widget.query.trim().isNotEmpty;
    return Stack(
      children: [
        if (_hiddenBuilt) Positioned.fill(child: _hidden()),
        Positioned.fill(
          child: GestureDetector(
            onTap: widget.onDismiss,
            child: ColoredBox(
              color: context.isDark
                  ? const Color(0xF2151515)
                  : const Color(0xB3000000),
            ),
          ),
        ),
        if (typed && _hiddenBuilt)
          Padding(
            padding: const EdgeInsets.only(left: 42),
            child: Material(
              color: context.isDark ? const Color(0xFF121212) : Colors.white,
              elevation: 8,
              child: hits.isEmpty
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      child: Text(
                        'Keine Einstellung gefunden',
                        style: TextStyle(fontSize: 15, color: _muted),
                      ),
                    )
                  : _list(hits),
            ),
          ),
      ],
    );
  }

  Color get _muted =>
      context.isDark ? AppTheme.darkSecondaryText : AppTheme.lightSecondaryText;

  Widget _list(List<SettingsHit> hits) => Scrollbar(
    controller: _scroll,
    thumbVisibility: true,
    child: ListView.builder(
      controller: _scroll,
      shrinkWrap: true,
      padding: EdgeInsets.only(
        top: 6,
        bottom: 6 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: hits.length,
      itemBuilder: (context, i) {
        final hit = hits[i];
        return InkWell(
          onTap: () => widget.onSelected(hit),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 11, 18, 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hit.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: _muted),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(hit.page.icon, size: 20),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Text(
                        hit.title,
                        style: const TextStyle(fontSize: 15),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _hidden() => Offstage(
    child: TickerMode(
      enabled: false,
      child: ExcludeFocus(
        child: HeroMode(
          enabled: false,
          child: PrimaryScrollController.none(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minHeight: _hiddenHeight,
              maxHeight: _hiddenHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (var i = 0; i < widget.pages.length; i++)
                    KeyedSubtree(key: _keys[i], child: widget.pages[i].page),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Rollt auf der sichtbaren Seite unter [root] zur Zeile von [hit] und lässt
/// sie kurz aufleuchten.
Future<void> revealSetting(BuildContext root, SettingsHit hit) async {
  Element? find() {
    if (!root.mounted) return null;
    Element? found;
    _visitRows(root as Element, (row, section, title, _) {
      if (section != hit.section || title != hit.title) return false;
      found = row;
      return true;
    });
    return found;
  }

  var row = find();
  if (row == null) {
    // Eine ListView baut nur, was in der Nähe ist: seitenweise suchen.
    final position = _verticalPosition(root as Element);
    if (position == null) return;
    position.jumpTo(0);
    for (var i = 0; i < 40; i++) {
      await WidgetsBinding.instance.endOfFrame;
      row = find();
      if (row != null || !root.mounted) break;
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo(
        math.min(
          position.maxScrollExtent,
          position.pixels + position.viewportDimension * 0.9,
        ),
      );
    }
  }
  if (row == null || !row.mounted) return;
  await Scrollable.ensureVisible(
    row,
    alignment: 0.25,
    duration: const Duration(milliseconds: 250),
    curve: Curves.easeOut,
  );
  if (row.mounted) _flash(row);
}

ScrollPosition? _verticalPosition(Element root) {
  ScrollPosition? found;
  void visit(Element element) {
    if (found != null) return;
    if (element is StatefulElement && element.state is ScrollableState) {
      final state = element.state as ScrollableState;
      if (axisDirectionToAxis(state.axisDirection) == Axis.vertical) {
        found = state.position;
        return;
      }
    }
    element.visitChildren(visit);
  }

  visit(root);
  return found;
}

void _flash(BuildContext row) {
  final box = row.findRenderObject();
  final overlay = Overlay.maybeOf(row, rootOverlay: true);
  if (box is! RenderBox || !box.hasSize || overlay == null) return;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final color = row.accentColor;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.4, end: 0),
          duration: const Duration(milliseconds: 1100),
          curve: Curves.easeIn,
          onEnd: () => entry.remove(),
          builder: (context, alpha, _) =>
              ColoredBox(color: color.withValues(alpha: alpha)),
        ),
      ),
    ),
  );
  overlay.insert(entry);
}
