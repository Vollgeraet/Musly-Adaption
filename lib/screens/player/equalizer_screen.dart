import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:volume_controller/volume_controller.dart';

import '../../providers/player_provider.dart';
import '../../services/equalizer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/musicolet_switch.dart';
import 'package:musly/utils/context_extensions.dart';

const _bg = AppTheme.darkBackground;
const _panel = Color(0xFF111111);
const _border = Color(0xFF5A5A5A);
const _line = Color(0xFF3A3A3A);
const _muted = Color(0xFF8A8A8A);
const _light = Color(0xFFD0D0D0);

TextStyle _font(double size, {Color color = _light, double? spacing}) =>
    TextStyle(
      fontFamily: 'MiSans',
      fontFamilyFallback: const ['MiSans VF', 'mipro', 'miui', 'sans-serif'],
      fontSize: size,
      fontWeight: FontWeight.w400,
      letterSpacing: spacing ?? 0,
      color: color,
    );

(String, String?, IconData) _deviceInfo(String key) => switch (key) {
      EqualizerService.speaker => (
          'Eingebaute Lautsprecher',
          null,
          Icons.smartphone_rounded
        ),
      EqualizerService.headphones => (
          'Lautsprecher/Kopfhörer',
          '(3.5-mm-Klinkenanschluss ohne Mikrofon)',
          Icons.speaker_rounded
        ),
      EqualizerService.headset => (
          'Headset/Kopfhörer',
          '(3.5-mm-Klinkenanschluss mit Mikrofon)',
          Icons.headset_rounded
        ),
      EqualizerService.usb => ('USB-Headset', null, Icons.usb_rounded),
      _ => (
          EqualizerService.bluetoothName(key),
          null,
          Icons.bluetooth_rounded
        ),
    };

/// 1.24.0: Equalizer (Musicolet-Vorbild) als eigener Vollbild-Screen. Unten
/// zwei Tabs: Schieberegler für die Frequenzbänder und Räder für Bass,
/// Surround, Vorverstärkung, Lautstärke und Balance.
class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => const EqualizerScreen()),
    );
  }

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  final EqualizerService _eq = EqualizerService.instance;
  final GlobalKey _boxKey = GlobalKey();

  /// Vom Nutzer gewähltes Gerät; null = immer das gerade benutzte.
  String? _picked;
  int _tab = 0;

  String get _key {
    final picked = _picked;
    return picked != null && _eq.deviceKeys.contains(picked)
        ? picked
        : _eq.activeKey;
  }

  @override
  void initState() {
    super.initState();
    _eq.refreshRoute();
    _eq.refreshMono();
  }

  void _edit(void Function(EqProfile p) change) => _eq.edit(_key, change);

  void _setEnabled(String key, bool on) {
    _eq.edit(key, (p) => p.enabled = on);
    final problem = _eq.problem;
    if (on && problem != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('Equalizer', style: _font(21, color: Colors.white)),
        actions: [
          PopupMenuButton<int>(
            icon: const Icon(Icons.more_vert),
            tooltip: 'Mehr',
            color: const Color(0xFF323232),
            constraints: const BoxConstraints(minWidth: 195),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            onSelected: (_) => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const EqualizerSettingsScreen()),
            ),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 0,
                child: Text('Einstellungen',
                    style: _font(16, color: Colors.white)),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: AnimatedBuilder(
          animation: _eq,
          builder: (context, _) {
            final key = _key;
            final p = _eq.profile(key);
            return Column(
              children: [
                _DeviceBox(
                  key: _boxKey,
                  deviceKey: key,
                  isActive: key == _eq.activeKey,
                  enabled: p.enabled,
                  onTap: _openDevices,
                  onChanged: (v) => _setEnabled(key, v),
                ),
                Expanded(
                  child: _tab == 0
                      ? _BandsTab(profile: p, edit: _edit)
                      : _WheelsTab(
                          profile: p,
                          edit: _edit,
                          surroundAvailable: _eq.surroundAvailable,
                          systemMono: _eq.systemMono,
                          onSwitchMono: _switchMono,
                        ),
                ),
                Container(width: 191, height: 1, color: _line),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _TabButton(
                      label: 'Schieberegler',
                      onTap: () => setState(() => _tab = 0),
                      painter: _SlidersIconPainter(_tab == 0),
                    ),
                    _TabButton(
                      label: 'Räder',
                      onTap: () => setState(() => _tab = 1),
                      painter: _WheelIconPainter(_tab == 1),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Geräteliste, klappt genau über dem Gerätefeld auf.
  Future<void> _openDevices() async {
    final box = _boxKey.currentContext!.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    final picked = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Geräteliste schließen',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      transitionBuilder: (_, anim, __, child) =>
          FadeTransition(opacity: anim, child: child),
      pageBuilder: (ctx, _, __) => Padding(
        padding: EdgeInsets.fromLTRB(
            8, top, 8, MediaQuery.paddingOf(ctx).bottom + 8),
        child: Align(
          alignment: Alignment.topCenter,
          child: Material(
            color: _panel,
            elevation: 8,
            borderRadius: BorderRadius.circular(4),
            clipBehavior: Clip.antiAlias,
            child: AnimatedBuilder(
              animation: _eq,
              builder: (_, __) => ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final k in _eq.deviceKeys)
                    _DeviceRow(
                      deviceKey: k,
                      isActive: k == _eq.activeKey,
                      enabled: _eq.profile(k).enabled,
                      onTap: () => Navigator.pop(ctx, k),
                      onChanged: (v) => _setEnabled(k, v),
                      onRemove: EqualizerService.isBluetooth(k)
                          ? () => _confirmRemove(ctx, k)
                          : null,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _picked = picked == _eq.activeKey ? null : picked);
  }

  /// 1.24.1: Mono schaltet Android selbst; hier nur der Weg dorthin.
  Future<void> _switchMono() async {
    final toMono = _eq.systemMono != true;
    final open = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF323232),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: Text(toMono ? 'Mono einschalten' : 'Mono ausschalten',
            style: _font(20, color: Colors.white)),
        content: Text(
          'Mono schaltet Android selbst, und zwar für alle Apps. Der '
          'Schalter heißt „Mono-Audio“ und steht in den Bedienungshilfen, '
          'meist unter „Hören“.',
          style: _font(16, color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('ABBRECHEN', style: _font(15, color: context.accentColor)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('ÖFFNEN', style: _font(15, color: context.accentColor)),
          ),
        ],
      ),
    );
    if (open != true) return;
    final ok = await _eq.openMonoSettings();
    if (ok || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
          content: Text('Die Bedienungshilfen ließen sich nicht öffnen.')));
  }

  Future<void> _confirmRemove(BuildContext context, String key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF323232),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        content: Text(
          '„${EqualizerService.bluetoothName(key)}“ samt '
          'Equalizer-Einstellungen entfernen?',
          style: _font(16, color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('ABBRECHEN', style: _font(15, color: context.accentColor)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('ENTFERNEN', style: _font(15, color: context.accentColor)),
          ),
        ],
      ),
    );
    if (ok == true) _eq.removeDevice(key);
  }
}

/// Einstellungen des Equalizers (⋮ → Einstellungen).
class EqualizerSettingsScreen extends StatelessWidget {
  const EqualizerSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: AppTheme.navBarDark,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('Musly-Equalizer', style: _font(21, color: Colors.white)),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 24, 24, 10),
            child: Text('Experimentell', style: _font(15, color: context.accentColor)),
          ),
          // Noch ohne Funktion, daher ausgegraut.
          Opacity(
            opacity: 0.4,
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(72, 12, 14, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Hall-Effekte',
                          style: _font(17, color: Colors.white)),
                    ),
                    MusicoletSwitch(value: false, onChanged: (_) {}),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Gerätefeld und Geräteliste ────────────────────────────────────────────

class _DeviceBox extends StatelessWidget {
  final String deviceKey;
  final bool isActive;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<bool> onChanged;

  const _DeviceBox({
    super.key,
    required this.deviceKey,
    required this.isActive,
    required this.enabled,
    required this.onTap,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final (title, _, icon) = _deviceInfo(deviceKey);
    final color = isActive ? context.accentColor : _light;
    return Container(
      height: 40,
      margin: const EdgeInsets.symmetric(horizontal: 9.5),
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onTap,
              child: Row(
                children: [
                  const SizedBox(width: 6),
                  Icon(icon, size: 21, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _font(15, color: color)),
                  ),
                  const Icon(Icons.keyboard_arrow_down_rounded,
                      size: 20, color: _light),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
          Container(width: 1, height: 24, color: _line),
          const SizedBox(width: 4),
          MusicoletSwitch(value: enabled, onChanged: onChanged),
          const SizedBox(width: 9),
        ],
      ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  final String deviceKey;
  final bool isActive;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onRemove;

  const _DeviceRow({
    required this.deviceKey,
    required this.isActive,
    required this.enabled,
    required this.onTap,
    required this.onChanged,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final (title, note, icon) = _deviceInfo(deviceKey);
    final color = isActive ? context.accentColor : _light;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            const SizedBox(width: 8),
            Icon(icon, size: 21, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text.rich(
                  TextSpan(
                    text: title,
                    children: [
                      if (note != null)
                        TextSpan(text: ' $note', style: _font(12, color: color)),
                    ],
                  ),
                  style: _font(15, color: color),
                ),
              ),
            ),
            if (onRemove != null)
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20, color: _light),
                tooltip: 'Entfernen',
                onPressed: onRemove,
              ),
            Container(width: 1, height: 24, color: _line),
            const SizedBox(width: 4),
            MusicoletSwitch(value: enabled, onChanged: onChanged),
            const SizedBox(width: 11),
          ],
        ),
      ),
    );
  }
}

// ── Tab 1: Schieberegler ──────────────────────────────────────────────────

class _BandsTab extends StatelessWidget {
  final EqProfile profile;
  final void Function(void Function(EqProfile p)) edit;

  const _BandsTab({required this.profile, required this.edit});

  static String _freqLabel(double f) {
    String trim(double v) =>
        v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
    if (f < 1000) return trim(f);
    final k = f / 1000;
    // 1.25 und 3.15 brauchen zwei Stellen.
    final twoDigits = (k * 10 - (k * 10).round()).abs() > 0.001;
    return '${twoDigits ? k.toStringAsFixed(2) : trim(k)} k';
  }

  @override
  Widget build(BuildContext context) {
    final freqs = profile.freqs;
    final gains = profile.gains;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Row(
            children: [
              _Chip(
                onTap: (_) => _chooseBands(context),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.waves_rounded, size: 19, color: _muted),
                    const SizedBox(width: 9),
                    Text(profile.bandMode, style: _font(15, color: _muted)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: _Chip(
                  padding: 29,
                  onTap: _choosePreset,
                  child: Text(profile.preset,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _font(15, color: _muted)),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              // Bis 10 Bänder passen auf die Breite, darüber wird
              // waagrecht gescrollt.
              final colW = math.max((c.maxWidth - 12) / freqs.length, 38.0);
              final roomy = c.maxHeight > 420;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  height: c.maxHeight,
                  child: Padding(
                    padding: EdgeInsets.only(
                        top: roomy ? 46 : 14, bottom: roomy ? 41 : 4),
                    child: Row(
                      children: [
                        for (var i = 0; i < freqs.length; i++)
                          SizedBox(
                            width: colW,
                            child: Column(
                              children: [
                                Text(_freqLabel(freqs[i]),
                                    maxLines: 1,
                                    softWrap: false,
                                    style: _font(12.5, color: _muted)),
                                Text(_gainLabel(gains[i]),
                                    maxLines: 1,
                                    softWrap: false,
                                    style: _font(12.5, color: _muted)),
                                const SizedBox(height: 5),
                                Expanded(
                                  child: _BandSlider(
                                    key: ValueKey('${profile.bandMode}_$i'),
                                    value: gains[i],
                                    onChanged: (v) =>
                                        edit((p) => p.setGain(i, v)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  static String _gainLabel(double g) {
    final s = g.toStringAsFixed(1);
    return s == '-0.0' ? '0.0' : s;
  }

  Future<void> _choosePreset(BuildContext chip) async {
    final box = chip.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(chip).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay);
    final accent = chip.accentColor;
    final picked = await showMenu<String>(
      context: chip,
      color: _panel,
      constraints: const BoxConstraints(minWidth: 134),
      position: RelativeRect.fromLTRB(
          at.dx + 14, at.dy, overlay.size.width - at.dx - 14, 0),
      items: [
        for (final name in [...kEqPresets.keys, kEqCustomPreset])
          PopupMenuItem(
            value: name,
            child: Text(name,
                style: _font(15,
                    color: name == profile.preset ? accent : _light)),
          ),
      ],
    );
    if (picked != null) edit((p) => p.preset = picked);
  }

  Future<void> _chooseBands(BuildContext context) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF323232),
        insetPadding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Row(
                  children: [
                    const Icon(Icons.waves_rounded,
                        size: 24, color: Colors.white),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text('Anzahl der Frequenzbänder',
                          style: _font(20, color: Colors.white)),
                    ),
                  ],
                ),
              ),
              for (final mode in kEqBands.keys)
                InkWell(
                  onTap: () => Navigator.pop(ctx, mode),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        const SizedBox(width: 28),
                        Icon(
                          mode == profile.bandMode
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          size: 24,
                          color: mode == profile.bandMode
                              ? context.accentColor
                              : _light,
                        ),
                        const SizedBox(width: 26),
                        Text(mode, style: _font(16)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) edit((p) => p.bandMode = picked);
  }
}

class _Chip extends StatelessWidget {
  final Widget child;
  final double padding;

  /// Bekommt den Context des Knopfs (für die Position des Menüs).
  final void Function(BuildContext context) onTap;

  const _Chip({required this.child, required this.onTap, this.padding = 14});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const StadiumBorder(side: BorderSide(color: Color(0xFF6A6A6A))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onTap(context),
        child: Container(
          height: 40,
          padding: EdgeInsets.symmetric(horizontal: padding),
          child: Center(widthFactor: 1, child: child),
        ),
      ),
    );
  }
}

/// Senkrechter Regler. Farben bleiben immer gleich; nur die Linie wird
/// dicker, solange man den Regler bewegt. Doppeltippen setzt auf 0.
class _BandSlider extends StatefulWidget {
  final double value;
  final ValueChanged<double> onChanged;

  const _BandSlider({super.key, required this.value, required this.onChanged});

  @override
  State<_BandSlider> createState() => _BandSliderState();
}

class _BandSliderState extends State<_BandSlider> {
  bool _dragging = false;
  double _raw = 0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final travel =
            math.max(1.0, c.maxHeight - _BandSliderPainter.knobHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: () => widget.onChanged(0),
          onVerticalDragStart: (_) => setState(() {
            _dragging = true;
            _raw = widget.value;
          }),
          onVerticalDragUpdate: (d) {
            _raw = (_raw - d.delta.dy / travel * 2 * kEqMaxGain)
                .clamp(-kEqMaxGain, kEqMaxGain)
                .toDouble();
            // Rastet in der Mitte leicht ein.
            widget.onChanged(
                _raw.abs() < 0.3 ? 0 : (_raw * 10).roundToDouble() / 10);
          },
          onVerticalDragEnd: (_) => setState(() => _dragging = false),
          onVerticalDragCancel: () => setState(() => _dragging = false),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: _dragging ? 5 : 2),
            duration: const Duration(milliseconds: 120),
            builder: (_, thickness, __) => CustomPaint(
              size: Size(c.maxWidth, c.maxHeight),
              painter: _BandSliderPainter(
                  0.5 - widget.value / (2 * kEqMaxGain), thickness),
            ),
          ),
        );
      },
    );
  }
}

class _BandSliderPainter extends CustomPainter {
  static const double knobHeight = 62;
  static const double knobWidth = 29;

  /// 0 = ganz oben, 1 = ganz unten.
  final double position;
  final double thickness;
  _BandSliderPainter(this.position, this.thickness);

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    const top = knobHeight / 2;
    final bottom = size.height - knobHeight / 2;
    final y = top + (bottom - top) * position;
    final paint = Paint()..strokeWidth = thickness;
    canvas.drawLine(Offset(x, top), Offset(x, y),
        paint..color = const Color(0xFF585858));
    canvas.drawLine(Offset(x, y), Offset(x, bottom),
        paint..color = const Color(0xFF929292));

    final knob = RRect.fromRectAndRadius(
      Rect.fromCenter(
          center: Offset(x, y), width: knobWidth, height: knobHeight),
      const Radius.circular(11),
    );
    canvas.drawRRect(knob, Paint()..color = _bg);
    canvas.drawRRect(
      knob,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF626262),
    );
    canvas.drawLine(
      Offset(x - 9, y),
      Offset(x + 9, y),
      Paint()
        ..strokeWidth = 2
        ..color = const Color(0xFF747474),
    );
  }

  @override
  bool shouldRepaint(_BandSliderPainter old) =>
      old.position != position || old.thickness != thickness;
}

// ── Tab 2: Räder ──────────────────────────────────────────────────────────

class _WheelsTab extends StatelessWidget {
  final EqProfile profile;
  final void Function(void Function(EqProfile p)) edit;
  final bool surroundAvailable;
  final bool? systemMono;
  final VoidCallback onSwitchMono;

  const _WheelsTab({
    required this.profile,
    required this.edit,
    required this.surroundAvailable,
    required this.systemMono,
    required this.onSwitchMono,
  });

  static const _divider = Divider(
      height: 1, thickness: 1, indent: 38, endIndent: 42, color: _line);

  @override
  Widget build(BuildContext context) {
    final on = profile.enabled;
    final text = on ? _light : _muted;
    final mode = profile.preamp;
    final preValue = switch (mode) {
      EqPreamp.headroom => profile.headroomDb / kEqMaxHeadroom,
      EqPreamp.off => 0.0,
      EqPreamp.boost => profile.boostDb / kEqMaxBoost,
    };
    return SingleChildScrollView(
      child: Column(
        children: [
          const SizedBox(height: 47),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Row(
              children: [
                Expanded(
                  child: _LabeledWheel(
                    value: profile.bass,
                    bright: on,
                    title: 'Bassverstärkung',
                    subtitle: '${(profile.bass * 100).round()}%',
                    textColor: text,
                    onChanged: (v) => edit((p) => p.bass = v),
                  ),
                ),
                Expanded(
                  child: _LabeledWheel(
                    value: profile.surround,
                    bright: on,
                    title: 'Surround-Sound',
                    subtitle: surroundAvailable
                        ? '${(profile.surround * 100).round()}%'
                        : 'nicht verfügbar',
                    textColor: text,
                    onChanged: (v) => edit((p) => p.surround = v),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _divider,
          const SizedBox(height: 10),
          Text('Vorverstärkung', style: _font(15, color: text)),
          const SizedBox(height: 13),
          _PreampChoice(profile: profile, edit: edit),
          const SizedBox(height: 14),
          _LineSlider(
            value: preValue,
            bright: on && mode != EqPreamp.off,
            onChanged: mode == EqPreamp.off
                ? null
                : (v) => edit((p) {
                      if (mode == EqPreamp.headroom) {
                        p.headroomDb = (v * kEqMaxHeadroom).roundToDouble();
                      } else {
                        p.boostDb = (v * kEqMaxBoost).roundToDouble();
                      }
                    }),
          ),
          const SizedBox(height: 18),
          _divider,
          const SizedBox(height: 10),
          Text('Lautstärke', style: _font(15)),
          const SizedBox(height: 7),
          const _VolumeLine(),
          const SizedBox(height: 20),
          _divider,
          const SizedBox(height: 34),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 35),
                    child: Center(
                      child: _StereoMono(
                          mono: systemMono, onSwitch: onSwitchMono),
                    ),
                  ),
                ),
                Expanded(
                  child: _LabeledWheel(
                    size: 116,
                    // Mitte = 0; rastet dort ein.
                    value: (profile.balance + 100) / 200,
                    resetTo: 0.5,
                    bright: true,
                    title: 'Audio-Balance',
                    subtitle: 'Links:${profile.leftPercent.round()}, '
                        'Rechts:${profile.rightPercent.round()}',
                    textColor: _light,
                    onChanged: (v) => edit((p) {
                      final b = (v * 200 - 100).roundToDouble();
                      p.balance = b.abs() < 4 ? 0 : b;
                    }),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }
}

class _LabeledWheel extends StatelessWidget {
  final double value;
  final double size;
  final double resetTo;
  final bool bright;
  final String title;
  final String subtitle;
  final Color textColor;
  final ValueChanged<double> onChanged;

  const _LabeledWheel({
    required this.value,
    this.size = 114,
    this.resetTo = 0,
    required this.bright,
    required this.title,
    required this.subtitle,
    required this.textColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _Wheel(
          value: value,
          size: size,
          bright: bright,
          resetTo: resetTo,
          onChanged: onChanged,
        ),
        const SizedBox(height: 22),
        Text(title,
            textAlign: TextAlign.center, style: _font(15, color: textColor)),
        const SizedBox(height: 3),
        Text(subtitle,
            textAlign: TextAlign.center, style: _font(15, color: textColor)),
      ],
    );
  }
}

/// Drehrad mit 270° Weg: man dreht den Finger um die Mitte.
/// Doppeltippen setzt auf [resetTo].
class _Wheel extends StatefulWidget {
  final double value; // 0..1
  final double size;
  final bool bright;
  final double resetTo;
  final ValueChanged<double> onChanged;

  const _Wheel({
    required this.value,
    required this.size,
    required this.bright,
    required this.resetTo,
    required this.onChanged,
  });

  @override
  State<_Wheel> createState() => _WheelState();
}

/// Gewinnt sofort gegen das Scrollen der Liste, sobald der Finger auf dem
/// Rad aufsetzt.
class _EagerPan extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _WheelState extends State<_Wheel> {
  static const double _sweep = math.pi * 1.5;
  double _raw = 0;
  double _lastAngle = 0;
  DateTime? _lastTap;
  double _moved = 0;

  double _angle(Offset p) =>
      (p - Offset(widget.size / 2, widget.size / 2)).direction;

  void _start(DragStartDetails d) {
    _raw = widget.value;
    _moved = 0;
    _lastAngle = _angle(d.localPosition);
  }

  void _update(DragUpdateDetails d) {
    final a = _angle(d.localPosition);
    var delta = a - _lastAngle;
    if (delta > math.pi) delta -= 2 * math.pi;
    if (delta < -math.pi) delta += 2 * math.pi;
    _lastAngle = a;
    _moved += d.delta.distance;
    if (_moved < 4) return; // Antippen verstellt nichts
    _raw = (_raw + delta / _sweep).clamp(0.0, 1.0).toDouble();
    widget.onChanged((_raw * 100).roundToDouble() / 100);
  }

  void _end(DragEndDetails d) {
    if (_moved >= 4) {
      _lastTap = null;
      return;
    }
    final now = DateTime.now();
    final last = _lastTap;
    if (last != null && now.difference(last).inMilliseconds < 350) {
      _lastTap = null;
      widget.onChanged(widget.resetTo);
    } else {
      _lastTap = now;
    }
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _EagerPan: GestureRecognizerFactoryWithHandlers<_EagerPan>(
          _EagerPan.new,
          (r) => r
            ..dragStartBehavior = DragStartBehavior.down
            ..onStart = _start
            ..onUpdate = _update
            ..onEnd = _end,
        ),
      },
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _WheelPainter(
            widget.value, widget.bright, context.accentColor),
      ),
    );
  }
}

class _WheelPainter extends CustomPainter {
  final double value;
  final bool bright;
  final Color accent;
  _WheelPainter(this.value, this.bright, this.accent);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 1;
    if (bright) {
      canvas.drawCircle(c, r, Paint()..color = const Color(0xFF212121));
    }
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = bright ? const Color(0xFF7C7C7C) : const Color(0xFF2E2E2E),
    );
    // 0 = links unten, 0.5 = oben, 1 = rechts unten.
    final a = math.pi * 0.75 + value * math.pi * 1.5;
    final dir = Offset(math.cos(a), math.sin(a));
    canvas.drawLine(
      c + dir * (r * 0.5),
      c + dir * (r * 0.75),
      Paint()
        ..strokeWidth = 2
        ..color = bright ? accent : const Color(0xFF505050),
    );
  }

  @override
  bool shouldRepaint(_WheelPainter old) =>
      old.accent != accent ||
      old.value != value || old.bright != bright;
}

/// Headroom | aus | Schub.
class _PreampChoice extends StatelessWidget {
  final EqProfile profile;
  final void Function(void Function(EqProfile p)) edit;

  const _PreampChoice({required this.profile, required this.edit});

  @override
  Widget build(BuildContext context) {
    final options = [
      (EqPreamp.headroom, 96.0, 'Headroom', _db(-profile.headroomDb)),
      (EqPreamp.off, 61.0, 'aus', '0 dB'),
      (EqPreamp.boost, 70.0, 'Schub', _db(profile.boostDb)),
    ];
    return Container(
      height: 40,
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (mode, width, title, value) in options)
            _Segment(
              width: width,
              selected: profile.preamp == mode,
              bright: profile.enabled,
              label: '$title\n$value',
              onTap: () => edit((p) => p.preamp = mode),
            ),
        ],
      ),
    );
  }

  static String _db(double v) {
    final n = v.round();
    return n > 0 ? '+$n dB' : '$n dB';
  }
}

class _Segment extends StatelessWidget {
  final double width;
  final double? height;
  final bool selected;
  final bool bright;
  final String label;
  final VoidCallback? onTap;

  const _Segment({
    required this.width,
    this.height,
    required this.selected,
    required this.bright,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? (bright ? context.accentColor : _light)
        : (bright ? _light : _muted);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: width,
        height: height,
        alignment: Alignment.center,
        decoration: selected
            ? BoxDecoration(
                color: context.accentTint(0.09, const Color(0xFF151515)),
                border:
                    Border.all(
                    color: bright
                        ? context.accentColor
                        : const Color(0xFF909090)),
                borderRadius: BorderRadius.circular(2),
              )
            : null,
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: _font(12.5, color: color, spacing: 0.8).copyWith(height: 1.25),
        ),
      ),
    );
  }
}

/// 1.24.1: Zeigt den Mono-Schalter der Android-Bedienungshilfen. Umlegen
/// darf ihn nur das System, daher führt Antippen dorthin. Ausgegraut, wenn
/// er sich nicht lesen lässt.
class _StereoMono extends StatelessWidget {
  final bool? mono;
  final VoidCallback onSwitch;

  const _StereoMono({required this.mono, required this.onSwitch});

  @override
  Widget build(BuildContext context) {
    final known = mono != null;
    final isMono = mono ?? false;
    return Container(
      width: 92,
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Segment(
            width: 92,
            height: 41,
            selected: !isMono,
            bright: true,
            label: 'Stereo',
            onTap: isMono ? onSwitch : null,
          ),
          Opacity(
            opacity: known ? 1 : 0.5,
            child: _Segment(
              width: 92,
              height: 41,
              selected: isMono,
              bright: known,
              label: 'Mono',
              onTap: known && !isMono ? onSwitch : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Waagrechter Regler mit rundem Knopf.
class _LineSlider extends StatelessWidget {
  final double value; // 0..1
  final bool bright;
  final ValueChanged<double>? onChanged;
  final VoidCallback? onStart;
  final VoidCallback? onEnd;

  const _LineSlider({
    required this.value,
    required this.bright,
    required this.onChanged,
    this.onStart,
    this.onEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(44, 0, 48, 0),
      child: LayoutBuilder(
        builder: (context, c) {
          const r = _LineSliderPainter.radius;
          void set(double dx) => onChanged?.call(
              ((dx - r) / (c.maxWidth - 2 * r)).clamp(0.0, 1.0).toDouble());
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (d) => set(d.localPosition.dx),
            onHorizontalDragStart: (d) {
              onStart?.call();
              set(d.localPosition.dx);
            },
            onHorizontalDragUpdate: (d) => set(d.localPosition.dx),
            onHorizontalDragEnd: (_) => onEnd?.call(),
            onHorizontalDragCancel: () => onEnd?.call(),
            child: CustomPaint(
              size: Size(c.maxWidth, 34),
              painter:
                  _LineSliderPainter(
                      value.clamp(0.0, 1.0).toDouble(),
                      bright,
                      context.accentColor,
                      context.accentTint(0.3, _panel)),
            ),
          );
        },
      ),
    );
  }
}

class _LineSliderPainter extends CustomPainter {
  static const double radius = 10;
  final double value;
  final bool bright;
  final Color accent, track;
  _LineSliderPainter(this.value, this.bright, this.accent, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final x = radius + (size.width - 2 * radius) * value;
    final paint = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(radius, y), Offset(size.width - radius, y),
        paint..color = bright ? track : const Color(0xFF4A4A4A));
    final active = bright ? accent : const Color(0xFF5A5A5A);
    canvas.drawLine(Offset(radius, y), Offset(x, y), paint..color = active);
    canvas.drawCircle(Offset(x, y), radius, Paint()..color = active);
  }

  @override
  bool shouldRepaint(_LineSliderPainter old) =>
      old.accent != accent ||
      old.value != value || old.bright != bright;
}

/// Lautstärke wie im Schnellregler des Players (Systemlautstärke, bei
/// Cast/DLNA die des Zielgeräts).
class _VolumeLine extends StatefulWidget {
  const _VolumeLine();

  @override
  State<_VolumeLine> createState() => _VolumeLineState();
}

class _VolumeLineState extends State<_VolumeLine> {
  bool _dragging = false;
  double _dragValue = 0;
  double _system = 0;

  @override
  void initState() {
    super.initState();
    VolumeController.instance.showSystemUI = false;
    VolumeController.instance.getVolume().then((v) {
      if (mounted) setState(() => _system = v);
    });
    VolumeController.instance.addListener((v) {
      if (mounted && !_dragging) setState(() => _system = v);
    });
  }

  @override
  void dispose() {
    VolumeController.instance.removeListener();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final remote = player.isRemotePlayback;
    return _LineSlider(
      value: _dragging ? _dragValue : (remote ? player.volume : _system),
      bright: true,
      onStart: () => _dragging = true,
      onEnd: () {
        if (mounted) setState(() => _dragging = false);
      },
      onChanged: (v) {
        setState(() {
          _dragValue = v;
          _system = v;
        });
        if (!remote) VolumeController.instance.setVolume(v);
        player.setVolume(v);
      },
    );
  }
}

// ── Tab-Leiste unten ──────────────────────────────────────────────────────

class _TabButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final CustomPainter painter;

  const _TabButton(
      {required this.label, required this.onTap, required this.painter});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 32,
        child: SizedBox(
          width: 96,
          height: 56,
          child: Center(
            child: CustomPaint(size: const Size.square(22), painter: painter),
          ),
        ),
      ),
    );
  }
}

Color _tabColor(bool selected) =>
    selected ? Colors.white : const Color(0xFF7A7A7A);

/// Drei senkrechte Schieberegler.
class _SlidersIconPainter extends CustomPainter {
  final bool selected;
  _SlidersIconPainter(this.selected);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = _tabColor(selected)
      ..strokeWidth = 2.2;
    final w = size.width, h = size.height;
    for (final (x, y) in [(0.17, 0.66), (0.5, 0.34), (0.83, 0.6)]) {
      canvas.drawLine(Offset(w * x, h * 0.03), Offset(w * x, h * 0.97), p);
      canvas.drawLine(
          Offset(w * (x - 0.15), h * y), Offset(w * (x + 0.15), h * y), p);
    }
  }

  @override
  bool shouldRepaint(_SlidersIconPainter old) => old.selected != selected;
}

/// Gefülltes Rad mit kleiner Kerbe links oben.
class _WheelIconPainter extends CustomPainter {
  final bool selected;
  _WheelIconPainter(this.selected);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = _tabColor(selected));
    const dir = Offset(-0.6, -0.8);
    canvas.drawLine(c + dir * (r * 0.5), c + dir * (r * 0.85),
        Paint()
          ..color = _bg
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_WheelIconPainter old) => old.selected != selected;
}
