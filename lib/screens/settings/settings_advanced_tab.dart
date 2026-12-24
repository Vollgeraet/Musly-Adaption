import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/services/advanced_settings.dart';
import 'package:musly/utils/song_sorting.dart';
import 'package:musly/widgets/settings/settings_icon_badge.dart';
import 'package:musly/widgets/settings/settings_section_card.dart';
import 'package:musly/widgets/settings/settings_switch_tile.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import 'local_music/local_music_ui.dart';

const _blue = [Color(0xFF007AFF), Color(0xFF5AC8FA)];
const _green = [Color(0xFF34C759), Color(0xFF30D158)];
const _orange = [Color(0xFFFF9500), Color(0xFFFFCC00)];
const _red = [Color(0xFFFF2D55), Color(0xFFFF6B6B)];
const _purple = [Color(0xFF5856D6), Color(0xFFAF52DE)];
const _grey = [Color(0xFF8E8E93), Color(0xFFAEAEB2)];

/// 1.35.0: Tab "Erweitert" (Vorbild Musicolet).
class SettingsAdvancedTab extends StatelessWidget {
  const SettingsAdvancedTab({super.key});

  static String _minutes(int minutes) {
    if (minutes == 0) return 'Nie';
    if (minutes < 60) return 'Nach $minutes Minuten';
    return minutes == 60 ? 'Nach 1 Stunde' : 'Nach ${minutes ~/ 60} Stunden';
  }

  @override
  Widget build(BuildContext context) {
    final s = AdvancedSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          ..._display(context, s),
          ..._app(s),
          ..._playback(s),
          ..._queues(s),
          ..._search(s),
          ..._sorting(s),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  static List<Widget> _section(String title, List<Widget> tiles) => [
        SettingsSectionCard(
          title: title,
          children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SettingsDivider(),
              tiles[i],
            ],
          ],
        ),
        const SizedBox(height: 24),
      ];

  List<Widget> _app(AdvancedSettings s) => _section('App', [
        SettingsSwitchTile(
          icon: CupertinoIcons.hand_draw_fill,
          colors: _red,
          title: 'Beim Wegwischen beenden',
          subtitle: 'Wischst du Musly aus der App-Übersicht, stoppt die Musik.',
          value: s.stopOnSwipe,
          onChanged: s.setStopOnSwipe,
        ),
        _ChoiceTile<int>(
          icon: CupertinoIcons.timer,
          colors: _orange,
          title: 'Automatisch schließen',
          info: 'Wenn nichts läuft und Musly nicht zu sehen ist.',
          value: s.autoCloseMinutes,
          values: const [0, 5, 10, 15, 30, 60, 120, 240],
          label: _minutes,
          onChanged: s.setAutoCloseMinutes,
        ),
        const _BackgroundTile(),
        _ChoiceTile<BackAction>(
          icon: CupertinoIcons.arrow_left,
          colors: _blue,
          title: 'Zurück-Taste im Hauptbildschirm',
          value: s.backAction,
          values: BackAction.values,
          label: (v) => v.label,
          onChanged: s.setBackAction,
        ),
        SettingsSwitchTile(
          icon: CupertinoIcons.square_arrow_left,
          colors: _blue,
          title: 'Beenden bestätigen',
          subtitle: 'Musly schließt erst, wenn du zweimal Zurück drückst.',
          value: s.confirmExit,
          onChanged: s.setConfirmExit,
        ),
        SettingsSwitchTile(
          icon: CupertinoIcons.play_fill,
          colors: _green,
          title: 'Beim Öffnen abspielen',
          subtitle: 'Startet die Wiedergabe zusammen mit der App.',
          value: s.playOnStart,
          onChanged: s.setPlayOnStart,
        ),
      ]);

  List<Widget> _playback(AdvancedSettings s) {
    const steps = [3, 5, 10, 15, 20, 30, 45, 60];
    final remember = s.rememberPosition;
    return _section('Wiedergabe', [
      _ChoiceTile<int>(
        icon: CupertinoIcons.backward_end_fill,
        colors: _blue,
        title: 'Knopf „Vorheriger Titel“',
        value: s.restartAfterSeconds,
        values: const [0, 3, 10],
        label: (v) => v == 0
            ? 'Immer zum vorherigen Titel'
            : 'Nach mehr als $v Sekunden zuerst von vorn',
        onChanged: s.setRestartAfterSeconds,
      ),
      _ChoiceTile<OutsideSkip>(
        icon: CupertinoIcons.arrow_right_arrow_left,
        colors: _blue,
        title: '„Weiter“ und „Zurück“ als Spulen',
        info: 'Gilt für Benachrichtigung, Sperrbildschirm, Widgets und '
            'Kopfhörer, nicht für die Knöpfe in Musly.',
        value: s.outsideSkip,
        values: OutsideSkip.values,
        label: (v) => v.label,
        description: (v) => v.description,
        onChanged: s.setOutsideSkip,
      ),
      _ChoiceTile<int>(
        icon: CupertinoIcons.forward_fill,
        colors: _green,
        title: 'Vorspulen',
        value: s.forwardStep.inSeconds,
        values: steps,
        label: (v) => '$v Sekunden',
        onChanged: s.setForwardSeconds,
      ),
      _ChoiceTile<int>(
        icon: CupertinoIcons.backward_fill,
        colors: _green,
        title: 'Zurückspulen',
        value: s.rewindStep.inSeconds,
        values: steps,
        label: (v) => '$v Sekunden',
        onChanged: s.setRewindSeconds,
      ),
      _ChoiceTile<int>(
        icon: CupertinoIcons.number,
        colors: _orange,
        title: 'Ab wann ein Titel als gespielt gilt',
        info: 'Erst dann zählt der Server ihn mit.',
        value: s.playedPercent,
        values: const [0, 10, 30, 50, 90],
        label: (v) => v == 0
            ? 'Nach der Hälfte oder 4 Minuten'
            : 'Nach $v % der Laufzeit',
        onChanged: s.setPlayedPercent,
      ),
      _ChoiceTile<RememberPosition>(
        icon: CupertinoIcons.bookmark_fill,
        colors: _purple,
        title: 'Position der Titel merken',
        info: 'Für Hörbücher, Podcasts und lange Mixe. Startest du einen '
            'Titel erneut, geht es dort weiter, wo du aufgehört hast.',
        value: remember,
        values: RememberPosition.values,
        label: (v) => v.label,
        onChanged: s.setRememberPosition,
      ),
      _ChoiceTile<int>(
        icon: CupertinoIcons.clock_fill,
        colors: _purple,
        title: 'Als langer Titel zählt',
        value: s.longTrackMinutes,
        values: const [5, 10, 15, 20, 30, 45, 60],
        label: (v) => 'Ab $v Minuten',
        onChanged:
            remember == RememberPosition.long ? s.setLongTrackMinutes : null,
      ),
      SettingsSwitchTile(
        icon: CupertinoIcons.question,
        colors: _purple,
        title: 'Vor dem Weitermachen fragen',
        subtitle: 'Sonst springt Musly sofort an die gemerkte Stelle.',
        value: s.askToResume,
        onChanged: remember == RememberPosition.off ? null : s.setAskToResume,
      ),
    ]);
  }

  List<Widget> _queues(AdvancedSettings s) {
    String range(bool all) => all
        ? 'Alle Titel der Warteschlange mischen'
        : 'Nur die folgenden Titel mischen';
    return _section('Warteschlangen', [
      _ChoiceTile<bool>(
        icon: CupertinoIcons.shuffle,
        colors: _orange,
        title: 'Beim Einschalten der Zufallswiedergabe',
        value: s.shuffleAll,
        values: const [false, true],
        label: range,
        onChanged: s.setShuffleAll,
      ),
      _ChoiceTile<bool>(
        icon: CupertinoIcons.sort_down,
        colors: _orange,
        title: 'Beim Sortieren nach „Zufällig“',
        value: s.randomizeAll,
        values: const [false, true],
        label: range,
        onChanged: s.setRandomizeAll,
      ),
      _ChoiceTile<SameNameQueue>(
        icon: CupertinoIcons.square_on_square,
        colors: _blue,
        title: 'Warteschlange mit gleichem Namen',
        info: 'Du startest eine Liste, zu der es schon eine Warteschlange '
            'gibt.',
        value: s.sameNameQueue,
        values: SameNameQueue.values,
        label: (v) => v.label,
        onChanged: s.setSameNameQueue,
      ),
    ]);
  }

  List<Widget> _search(AdvancedSettings s) =>
      _section('Suche mit anderen Apps', [
        _ChoiceTile<String?>(
          icon: CupertinoIcons.globe,
          colors: _blue,
          title: 'Suchmaschine',
          info: 'Für die Suche nach Songtexten im Internet.',
          value: s.searchEngine,
          values: [null, ...searchEngines.keys],
          label: (v) => v ?? 'Jedes Mal fragen',
          onChanged: s.setSearchEngine,
        ),
        _TextTile(
          icon: CupertinoIcons.text_quote,
          colors: _green,
          title: 'Suchtext für Songtexte',
          info: '<t> steht für den Titel, <al> für das Album und <ar> für den '
              'Interpreten.',
          value: s.lyricsQuery,
          onChanged: s.setLyricsQuery,
          reset: AdvancedSettings.defaultLyricsQuery,
        ),
      ]);

  List<Widget> _sorting(AdvancedSettings s) {
    final words = s.ignoredWords;
    return _section('Sortieren', [
      Builder(
        builder: (context) => _LinkTile(
          icon: CupertinoIcons.shuffle_medium,
          colors: _orange,
          title: 'Erweitertes Mischen',
          subtitle: 'Reihenfolge innerhalb von Alben, Interpreten, Genres '
              'und Ordnern',
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const GroupOrderPage())),
        ),
      ),
      _TextTile(
        icon: CupertinoIcons.textformat_abc,
        colors: _purple,
        title: 'Wörter am Anfang ignorieren',
        info: 'Mit Leerzeichen trennen. „The Beatles“ steht dann unter B.',
        hint: 'the a an der die das',
        emptyLabel: 'Keine',
        value: words.join(' '),
        onChanged: s.setIgnoredWords,
      ),
      _FieldsTile(settings: s, enabled: words.isNotEmpty),
      SettingsSwitchTile(
        icon: CupertinoIcons.textformat_123,
        colors: _purple,
        title: 'Zahlen nach ihrem Wert sortieren',
        subtitle: '„Teil 2“ steht dann vor „Teil 10“.',
        value: s.naturalSort,
        onChanged: s.setNaturalSort,
      ),
    ]);
  }

  List<Widget> _display(BuildContext context, AdvancedSettings s) {
    final player = context.read<PlayerProvider>();
    return _section('Anzeige', [
      SettingsSwitchTile(
        icon: CupertinoIcons.doc_text_fill,
        colors: _blue,
        title: 'Dateinamen statt Titel anzeigen',
        subtitle: 'Überall in der App, in der Benachrichtigung und in den '
            'Widgets.',
        value: s.showFileNames,
        onChanged: (v) async {
          await s.setShowFileNames(v);
          player.tagDisplayChanged();
          _redrawApp();
        },
      ),
      SettingsSwitchTile(
        icon: CupertinoIcons.photo_fill,
        colors: _green,
        title: 'Album-Cover laden',
        subtitle: 'Ausgeschaltet lädt und zeigt Musly keine Cover. Das spart '
            'Daten und Speicher.',
        value: s.loadCovers,
        onChanged: (v) async {
          await s.setLoadCovers(v);
          player.coversChanged();
          _redrawApp();
        },
      ),
    ]);
  }

  /// Titel und Cover stehen auf fast jedem offenen Bildschirm. Einmal alles
  /// neu zeichnen ist einfacher, als jede Liste auf die Schalter hören zu
  /// lassen.
  static void _redrawApp() {
    void visit(Element element) {
      element.markNeedsBuild();
      element.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
  }
}

/// Reihenfolge innerhalb der Gruppen beim erweiterten Mischen.
class GroupOrderPage extends StatelessWidget {
  const GroupOrderPage({super.key});

  static const _orders = <SongSortOption?>[
    null,
    SongSortOption.trackAsc,
    SongSortOption.titleAsc,
    SongSortOption.titleDesc,
    SongSortOption.filenameAsc,
    SongSortOption.albumAsc,
    SongSortOption.artistAsc,
    SongSortOption.yearAsc,
    SongSortOption.yearDesc,
    SongSortOption.durationAsc,
    SongSortOption.addedDesc,
    SongSortOption.mostPlayed,
  ];

  @override
  Widget build(BuildContext context) {
    final s = AdvancedSettings.instance;
    return LocalPage(
      title: 'Erweitertes Mischen',
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
              child: Text(
                'Das erweiterte Mischen bringt zum Beispiel die Alben einer '
                'Wiedergabeliste in zufällige Reihenfolge. Hier stellst du '
                'ein, wie die Titel innerhalb eines Albums sortiert sind.',
                style: settingsSubtitleStyle(context),
              ),
            ),
            ...SettingsAdvancedTab._section('Sortierung bei', [
              for (final group in ShuffleGroup.values)
                _ChoiceTile<SongSortOption?>(
                  icon: CupertinoIcons.shuffle_medium,
                  colors: _orange,
                  title: '„${group.label}“',
                  info: 'Reihenfolge je ${group.unit}',
                  value: s.groupOrder(group),
                  values: _orders,
                  label: (v) => v == null
                      ? 'Wie in der Wiedergabeliste'
                      : kSongSortLabels[v]!,
                  onChanged: (v) => s.setGroupOrder(group, v),
                ),
              const _MissingTile(
                icon: CupertinoIcons.shuffle_medium,
                title: '„Alben-Künstler mischen“ und „Komponisten mischen“',
                subtitle: 'Musly liest diese beiden Tags noch nicht aus.',
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Zeile mit aktuellem Wert; ein Tipp öffnet etwas.
class _LinkTile extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final String title;
  final String subtitle;

  /// null = ausgegraut.
  final VoidCallback? onTap;

  const _LinkTile({
    required this.icon,
    required this.colors,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: ListTile(
          contentPadding: settingsTilePadding,
          leading: SettingsIconBadge(icon: icon, gradientColors: colors),
          title: Text(title, style: const TextStyle(fontSize: 16)),
          subtitle: Text(subtitle, style: settingsSubtitleStyle(context)),
          trailing: const Icon(CupertinoIcons.chevron_right, size: 18),
          onTap: onTap,
        ),
      );
}

class _MissingTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;

  const _MissingTile({required this.icon, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: 0.4,
        child: ListTile(
          contentPadding: settingsTilePadding,
          leading: SettingsIconBadge(icon: icon, gradientColors: _grey),
          title: Text(title, style: const TextStyle(fontSize: 16)),
          subtitle: subtitle == null
              ? null
              : Text(subtitle!, style: settingsSubtitleStyle(context)),
        ),
      );
}

/// Auswahl aus einer Liste.
class _ChoiceTile<T> extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final String title;

  /// Erklärung über der Auswahl.
  final String? info;
  final T value;
  final List<T> values;
  final String Function(T value) label;

  /// Erklärung unter den einzelnen Möglichkeiten.
  final String Function(T value)? description;
  final ValueChanged<T>? onChanged;

  const _ChoiceTile({
    required this.icon,
    required this.colors,
    required this.title,
    this.info,
    required this.value,
    required this.values,
    required this.label,
    this.description,
    required this.onChanged,
  });

  Future<void> _choose(BuildContext context) => showDialog<void>(
        context: context,
        builder: (context) {
          final ui = LocalUi.of(context);
          return LocalDialog(
            title: title,
            actions: [
              LocalTextButton('Abbrechen',
                  onPressed: () => Navigator.of(context).pop()),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (info != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(info!, style: ui.style(14, color: ui.muted)),
                  ),
                for (final v in values) ...[
                  LocalChoiceRow(
                    label: label(v),
                    selected: v == value,
                    radio: true,
                    onTap: () {
                      Navigator.of(context).pop();
                      onChanged!(v);
                    },
                  ),
                  if (description != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 44, bottom: 8),
                      child: Text(description!(v),
                          style: ui.style(13, color: ui.muted)),
                    ),
                ],
              ],
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) => _LinkTile(
        icon: icon,
        colors: colors,
        title: title,
        subtitle: label(value),
        onTap: onChanged == null ? null : () => _choose(context),
      );
}

/// Bei welchen Angaben die Wörter ignoriert werden.
class _FieldsTile extends StatelessWidget {
  final AdvancedSettings settings;
  final bool enabled;

  const _FieldsTile({required this.settings, required this.enabled});

  void _choose(BuildContext context) {
    final chosen = Set<SortField>.of(settings.ignoreIn);
    showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => LocalDialog(
          title: 'Ignorieren bei',
          actions: [
            LocalTextButton('Abbrechen',
                onPressed: () => Navigator.of(context).pop()),
            LocalTextButton('OK', onPressed: () {
              Navigator.of(context).pop();
              settings.setIgnoreIn(chosen);
            }),
          ],
          child: Column(
            children: [
              for (final field in SortField.selectable)
                LocalChoiceRow(
                  label: field.label,
                  selected: chosen.contains(field),
                  onTap: () => setState(() {
                    if (!chosen.remove(field)) chosen.add(field);
                  }),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fields = [
      for (final f in SortField.selectable)
        if (settings.ignoreIn.contains(f)) f.label,
    ];
    return _LinkTile(
      icon: CupertinoIcons.tag_fill,
      colors: _purple,
      title: 'Wörter ignorieren bei',
      subtitle: fields.isEmpty ? 'Nichts ausgewählt' : fields.join(', '),
      onTap: enabled ? () => _choose(context) : null,
    );
  }
}

/// Texteingabe.
class _TextTile extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final String title;
  final String info;
  final String? hint;
  final String value;
  final String emptyLabel;
  final ValueChanged<String> onChanged;

  /// Mit "Zurücksetzen" wieder dieser Text.
  final String? reset;

  const _TextTile({
    required this.icon,
    required this.colors,
    required this.title,
    required this.info,
    this.hint,
    required this.value,
    this.emptyLabel = '',
    required this.onChanged,
    this.reset,
  });

  @override
  Widget build(BuildContext context) => _LinkTile(
        icon: icon,
        colors: colors,
        title: title,
        subtitle: value.isEmpty ? emptyLabel : value,
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => _TextDialog(this),
        ),
      );
}

class _TextDialog extends StatefulWidget {
  final _TextTile tile;
  const _TextDialog(this.tile);

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.tile.value);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.of(context).pop();
    widget.tile.onChanged(_text.text);
  }

  @override
  Widget build(BuildContext context) {
    final ui = LocalUi.of(context);
    final tile = widget.tile;
    return LocalDialog(
      title: tile.title,
      actions: [
        if (tile.reset != null)
          LocalTextButton('Zurücksetzen',
              onPressed: () => _text.text = tile.reset!),
        LocalTextButton('Abbrechen',
            onPressed: () => Navigator.of(context).pop()),
        LocalTextButton('OK', onPressed: _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tile.info, style: ui.style(14, color: ui.muted)),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            autofocus: true,
            autocorrect: false,
            inputFormatters: [LengthLimitingTextInputFormatter(200)],
            cursorColor: ui.accent,
            style: ui.style(16),
            decoration: InputDecoration(
              hintText: tile.hint,
              hintStyle: ui.style(16, color: ui.muted),
              enabledBorder:
                  UnderlineInputBorder(borderSide: BorderSide(color: ui.muted)),
              focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: ui.accent, width: 2)),
            ),
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
    );
  }
}

/// Führt zu den App-Einstellungen von Android. Umstellen kann das nur der
/// Nutzer selbst.
class _BackgroundTile extends StatelessWidget {
  const _BackgroundTile();

  @override
  Widget build(BuildContext context) => _LinkTile(
        icon: CupertinoIcons.battery_100,
        colors: _green,
        title: 'Wiedergabe im Hintergrund erlauben',
        subtitle: 'Falls die Musik bei ausgeschaltetem Display stoppt',
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) => LocalDialog(
            title: 'Wiedergabe im Hintergrund erlauben',
            actions: [
              LocalTextButton('Abbrechen',
                  onPressed: () => Navigator.of(context).pop()),
              LocalTextButton('Öffnen', onPressed: () {
                Navigator.of(context).pop();
                openAppSettings();
              }),
            ],
            child: Text(
              'Android beendet manchmal Apps, um Akku zu sparen. In den '
              'App-Einstellungen von Musly kannst du das ausschalten.\n\n'
              'Bei Xiaomi (HyperOS): Autostart einschalten und beim '
              'Akku-Verbrauch „Keine Beschränkungen“ wählen.\n\n'
              'Bei anderen Handys: unter „Akku“ die Einstellung '
              '„Uneingeschränkt“ wählen.',
              style: LocalUi.of(context).style(15),
            ),
          ),
        ),
      );
}
