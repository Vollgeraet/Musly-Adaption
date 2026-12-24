import 'package:flutter/material.dart';

import '../../services/usb_dac_service.dart';
import '../common/musicolet_switch.dart';
import 'package:musly/utils/context_extensions.dart';

const _bg = Color(0xFF323232);
const _card = Color(0xFF383838);
const _border = Color(0xFF5A5A5A);
const _text = Color(0xFFD0D0D0);

TextStyle _font(double size,
        {Color color = _text,
        FontWeight weight = FontWeight.w400,
        FontStyle? style}) =>
    TextStyle(
      fontFamily: 'MiSans',
      fontFamilyFallback: const ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
      fontSize: size,
      fontWeight: weight,
      fontStyle: style,
      letterSpacing: 0,
      height: 1.3,
      color: color,
    );

/// 1.26.0: "Bitgenaue Audiowiedergabe über USB-DAC" (Musicolet-Vorbild),
/// nur über das Menü der Player-Ansicht erreichbar.
class UsbDacDialog extends StatefulWidget {
  const UsbDacDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
        context: context,
        builder: (_) => const UsbDacDialog(),
      );

  @override
  State<UsbDacDialog> createState() => _UsbDacDialogState();
}

class _UsbDacDialogState extends State<UsbDacDialog> {
  final UsbDacService _dac = UsbDacService.instance;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _dac.refresh();
  }

  /// Der Knopf bleibt grau, solange gesucht wird – mindestens kurz, damit
  /// man es sieht.
  Future<void> _search() async {
    setState(() => _searching = true);
    await Future.wait([
      _dac.refresh(),
      Future<void>.delayed(const Duration(milliseconds: 900)),
    ]);
    if (mounted) setState(() => _searching = false);
  }

  Future<void> _setVolume(DacVolume v) async {
    if (v == DacVolume.none && _dac.volume != v) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _bg,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: Text('Volle Lautstärke',
              style: _font(20, color: Colors.white)),
          content: Text(
            'Der DAC bekommt dann immer die volle Lautstärke, die '
            'Lautstärketasten wirken nicht. Drehen Sie den Regler am DAC '
            'vorher herunter und setzen Sie Kopfhörer erst danach auf.',
            style: _font(16, color: Colors.white),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('ABBRECHEN', style: _font(15, color: context.accentColor)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('OK', style: _font(15, color: context.accentColor)),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _dac.setVolume(v);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _bg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      clipBehavior: Clip.antiAlias,
      child: AnimatedBuilder(
        animation: _dac,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(23, 26, 23, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _content(),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('SCHLIESSEN', style: _font(15, color: context.accentColor)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _content() {
    final on = _dac.enabled;
    return [
      _Card(
        child: Row(
          children: [
            Expanded(child: Text(_dac.status, style: _font(14))),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: _searching ? null : _search,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(56, 38),
                padding: EdgeInsets.zero,
                side: const BorderSide(color: _border),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4)),
              ),
              child: Icon(Icons.refresh_rounded,
                  size: 22,
                  semanticLabel: 'Neu suchen',
                  color: _searching ? const Color(0xFF7A7A7A) : context.accentColor),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      InkWell(
        onTap: () => _dac.setEnabled(!on),
        child: Row(
          children: [
            Expanded(
              child: Text('Bitgenaue Audiowiedergabe über USB-DAC',
                  style:
                      _font(16, color: Colors.white, weight: FontWeight.w500)),
            ),
            const SizedBox(width: 8),
            MusicoletSwitch(value: on, onChanged: _dac.setEnabled),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Text(
        'Wenn diese Funktion aktiviert ist und ein USB-DAC angeschlossen '
        'wird:',
        style: _font(14),
      ),
      const SizedBox(height: 8),
      const _Point(true, 'Die App leitet das Audiosignal direkt an den USB-DAC '
          'weiter.'),
      const _Point(true, 'Die Audiodatei wird mit ihrer ursprünglichen '
          'Abtastrate (Sample-Rate) wiedergegeben.'),
      const _Point(true, 'Umgeht den standardmäßigen Audio-Mixer und die '
          'Resampling-Pipeline des Android-Betriebssystems.'),
      const _Point(true, 'Das Android-Betriebssystem oder andere Apps können '
          'das Audiosignal nicht verarbeiten.'),
      const SizedBox(height: 14),
      Text('Die folgenden Funktionen der App werden deaktiviert:',
          style: _font(14)),
      const SizedBox(height: 8),
      const _Point(
          false, 'Bei Wiedergabe einblenden, Bei Pause ausblenden'),
      const _Point(false, 'System-Equalizer'),
      const _Point(false, 'Wiedergabegeschwindigkeit und Tonhöhe'),
      const SizedBox(height: 14),
      _Greyed(
        grey: !on,
        child: _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Option(
                icon: _dac.noProcessing
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                selected: _dac.noProcessing,
                title: 'Deaktivierung der durch die App erfolgenden '
                    'Audioverarbeitung',
                onTap: () => _dac.setNoProcessing(!_dac.noProcessing),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 0, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        'Die folgenden Funktionen der App werden '
                        'deaktiviert:',
                        style: _font(14)),
                    const SizedBox(height: 6),
                    const _Point(false, 'Musly-Equalizer'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      _Greyed(
        grey: !on,
        child: _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Lautstärkeregelung',
                  style: _font(14.5,
                      color: Colors.white, weight: FontWeight.w500)),
              const SizedBox(height: 4),
              _volumeOption(
                  DacVolume.software,
                  'Softwareseitige Lautstärkeregelung (durch die App)',
                  '(Die zuverlässigste Methode)'),
              _volumeOption(
                  DacVolume.hardware,
                  'Hardwareseitige Lautstärkeregelung des DACs',
                  '(Wenn Sie die Lautstärketasten an Ihrem Smartphone '
                      'betätigen, versucht die App, die hardwareseitige '
                      'Lautstärkeregelungsfunktion des DACs zu nutzen. Dies '
                      'funktioniert möglicherweise nicht mit allen DACs.)'),
              _volumeOption(
                  DacVolume.none,
                  'Keine Lautstärkeregelung',
                  '(Die Lautstärketasten Ihres Smartphones haben keinen '
                      'Einfluss auf die Lautstärke des DACs. Sie können '
                      'stattdessen die Lautstärketasten oder den '
                      'Lautstärkeregler am DAC selbst verwenden.)'),
              const SizedBox(height: 8),
              Text(
                'Bei der zweiten und dritten Option überträgt die App die '
                'ursprünglichen Audiodaten unverändert an den DAC (bei voller '
                'Lautstärke).',
                style: _font(12.5, style: FontStyle.italic),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      _Greyed(
        grey: !on,
        child: _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Bevorzugte Bit-Tiefe für die Ausgabe',
                  style: _font(14.5,
                      color: Colors.white, weight: FontWeight.w500)),
              const SizedBox(height: 4),
              for (final (bits, title) in const [
                (0, 'Automatische Erkennung der optimalen Option'),
                (32, '32-bit'),
                (24, '24-bit'),
                (16, '16-bit'),
              ])
                _Option(
                  icon: _radio(_dac.bits == bits),
                  selected: _dac.bits == bits,
                  title: title,
                  onTap: () => _dac.setBits(bits),
                ),
              const SizedBox(height: 8),
              Text(
                'Die Konvertierung von Audio-Samples mit geringerer Bit-Tiefe '
                'in Samples mit höherer Bit-Tiefe verändert oder verringert '
                'die Qualität des ursprünglichen Audiomaterials nicht.',
                style: _font(12.5, style: FontStyle.italic),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  static IconData _radio(bool selected) => selected
      ? Icons.radio_button_checked_rounded
      : Icons.radio_button_unchecked_rounded;

  Widget _volumeOption(DacVolume v, String title, String note) => _Option(
        icon: _radio(_dac.volume == v),
        selected: _dac.volume == v,
        title: title,
        note: note,
        onTap: () => _setVolume(v),
      );
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        decoration: BoxDecoration(
          color: _card,
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(5),
        ),
        child: child,
      );
}

/// Ausgegraut und ohne Wirkung, solange die Funktion aus ist.
class _Greyed extends StatelessWidget {
  final bool grey;
  final Widget child;
  const _Greyed({required this.grey, required this.child});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: grey,
        child: Opacity(opacity: grey ? 0.45 : 1, child: child),
      );
}

class _Point extends StatelessWidget {
  final bool good;
  final String text;
  const _Point(this.good, this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text.rich(
          TextSpan(children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(good ? Icons.check_rounded : Icons.close_rounded,
                    size: 15, color: _text),
              ),
            ),
            TextSpan(text: text),
          ]),
          style: _font(14),
        ),
      );
}

class _Option extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final String title;
  final String? note;
  final VoidCallback onTap;

  const _Option({
    required this.icon,
    required this.selected,
    required this.title,
    this.note,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 23, color: selected ? context.accentColor : _text),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: _font(14)),
                    if (note != null) Text(note!, style: _font(11.5)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}
