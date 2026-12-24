import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'package:musly/services/theme_service.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:provider/provider.dart';

/// 1.27.0: Popup mit der Farbpalette von Musicolet, einer frei wählbaren Farbe
/// und Material You als letzter Option.
Future<void> showAccentColorDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _AccentColorDialog(),
  );
}

/// Verlauf des Material-You-Kreises (in Einstellungen und Popup gleich).
const accentDynamicGradient = SweepGradient(
  colors: [
    Color(0xFF6750A4),
    Color(0xFF006C50),
    Color(0xFF7D5260),
    Color(0xFF00639B),
    Color(0xFF6750A4),
  ],
);

const _hueColors = [
  Color(0xFFFF0000),
  Color(0xFFFFFF00),
  Color(0xFF00FF00),
  Color(0xFF00FFFF),
  Color(0xFF0000FF),
  Color(0xFFFF00FF),
  Color(0xFFFF0000),
];

/// Halb so groß wie die Kreise in Musicolet (dort 56).
const double _dotSize = 28;

class _AccentColorDialog extends StatefulWidget {
  const _AccentColorDialog();

  @override
  State<_AccentColorDialog> createState() => _AccentColorDialogState();
}

class _AccentColorDialogState extends State<_AccentColorDialog> {
  /// false: Palette, true: Farbkreis.
  bool _wheel = false;

  @override
  Widget build(BuildContext context) {
    final service = context.watch<ThemeService>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF323232) : Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 312),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 12),
                child: Text(
                  _wheel ? 'Eigene Farbe' : 'Akzentfarbe',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                ),
              ),
              if (_wheel)
                _ColorWheelEditor(
                  initial: service.accentValue,
                  isDark: isDark,
                  onCancel: () => setState(() => _wheel = false),
                  onDone: (color) {
                    service.setCustomAccent(color);
                    Navigator.of(context).pop();
                  },
                )
              else
                _buildPalette(context, service, isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPalette(
      BuildContext context, ThemeService service, bool isDark) {
    final custom = service.customAccent;
    // Aus dem Farbkreis, also keine Farbe der Palette?
    final own =
        custom != null && !ThemeService.accentPalette.contains(custom)
            ? custom
            : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridView.count(
          crossAxisCount: 6,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final color in ThemeService.accentPalette)
              InkResponse(
                radius: 22,
                onTap: () {
                  service.setCustomAccent(color);
                  Navigator.of(context).pop();
                },
                child: Center(
                  child: _Dot(
                    color: color,
                    selected: custom == color,
                    isDark: isDark,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: _labelled(
                isDark: isDark,
                label: 'Eigene Farbe',
                dot: _Dot(
                  color: own,
                  gradient: own == null
                      ? const SweepGradient(colors: _hueColors)
                      : null,
                  icon: Icons.colorize_rounded,
                  selected: own != null,
                  isDark: isDark,
                ),
                onTap: () => setState(() => _wheel = true),
              ),
            ),
            Expanded(
              child: Tooltip(
                message: AppLocalizations.of(context)?.dynamicColor ??
                    'Material You (Dynamic Color)',
                child: _labelled(
                  isDark: isDark,
                  label: 'Material You',
                  dot: _Dot(
                    gradient: accentDynamicGradient,
                    icon: Icons.auto_awesome,
                    selected: service.accentIsDynamic,
                    isDark: isDark,
                  ),
                  onTap: () {
                    service.setAccentColor(AccentColor.dynamicColor);
                    Navigator.of(context).pop();
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _labelled({
    required Widget dot,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
        child: Row(
          children: [
            dot,
            const SizedBox(width: 8),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({
    this.color,
    this.gradient,
    this.icon,
    required this.selected,
    required this.isDark,
  });

  final Color? color;
  final Gradient? gradient;
  final IconData? icon;
  final bool selected;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final c = color;
    final iconColor = c == null ? Colors.white : AppTheme.onAccent(c);
    return Container(
      width: _dotSize,
      height: _dotSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c,
        gradient: gradient,
        border: selected
            ? Border.all(
                color: isDark ? Colors.white : Colors.black87, width: 2)
            : null,
      ),
      child: selected
          ? Icon(Icons.check, size: 15, color: iconColor)
          : (icon == null ? null : Icon(icon, size: 14, color: iconColor)),
    );
  }
}

/// Farbkreis (Farbton als Winkel, Sättigung als Abstand zur Mitte), darunter
/// die Helligkeit und der Farbcode zum Eintippen.
class _ColorWheelEditor extends StatefulWidget {
  const _ColorWheelEditor({
    required this.initial,
    required this.isDark,
    required this.onCancel,
    required this.onDone,
  });

  final Color initial;
  final bool isDark;
  final VoidCallback onCancel;
  final ValueChanged<Color> onDone;

  @override
  State<_ColorWheelEditor> createState() => _ColorWheelEditorState();
}

class _ColorWheelEditorState extends State<_ColorWheelEditor> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _hex =
      TextEditingController(text: _code(widget.initial));

  static String _code(Color c) => ThemeService.accentToKey(c).substring(1);

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _set(HSVColor hsv) {
    setState(() => _hsv = hsv);
    _hex.text = _code(hsv.toColor());
  }

  void _onHex(String text) {
    final color = ThemeService.accentFromKey('#$text');
    if (color != null) setState(() => _hsv = HSVColor.fromColor(color));
  }

  @override
  Widget build(BuildContext context) {
    final color = _hsv.toColor();
    final textColor = widget.isDark ? Colors.white : Colors.black;
    final buttonStyle = TextButton.styleFrom(foregroundColor: textColor);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: SizedBox.square(
            dimension: 208,
            child: LayoutBuilder(builder: (context, box) {
              final size = box.biggest;
              return _DragArea(
                onDrag: (p) {
                  final (hue, saturation) =
                      accentWheelAt(p, size.shortestSide);
                  _set(_hsv.withHue(hue).withSaturation(saturation));
                },
                child: CustomPaint(
                  size: size,
                  painter: _WheelPainter(_hsv),
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 32,
          child: LayoutBuilder(builder: (context, box) {
            final size = box.biggest;
            return _DragArea(
              onDrag: (p) => _set(_hsv.withValue(
                  ((p.dx - _barInset) / (size.width - 2 * _barInset))
                      .clamp(0.0, 1.0))),
              child: CustomPaint(
                size: size,
                painter: _BrightnessPainter(_hsv),
              ),
            );
          }),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const SizedBox(width: 8),
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: textColor.withValues(alpha: 0.25)),
              ),
              child: Icon(Icons.check, color: AppTheme.onAccent(color)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: TextField(
                controller: _hex,
                onChanged: _onHex,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
                  LengthLimitingTextInputFormatter(6),
                ],
                cursorColor: textColor,
                style: TextStyle(fontSize: 16, color: textColor),
                decoration: InputDecoration(
                  isDense: true,
                  prefixText: '# ',
                  prefixStyle: TextStyle(
                      fontSize: 16, color: textColor.withValues(alpha: 0.6)),
                  enabledBorder: UnderlineInputBorder(
                    borderSide:
                        BorderSide(color: textColor.withValues(alpha: 0.3)),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: textColor),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              style: buttonStyle,
              onPressed: widget.onCancel,
              child: const Text('ZURÜCK'),
            ),
            TextButton(
              style: buttonStyle,
              onPressed: () => widget.onDone(color),
              child: const Text('ÜBERNEHMEN'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Farbton (0–360) und Sättigung (0–1) an der Stelle [p] eines Kreises mit dem
/// Durchmesser [size]. Außerhalb des Kreises gilt der Rand.
(double, double) accentWheelAt(Offset p, double size) {
  final radius = size / 2;
  final d = p - Offset(radius, radius);
  final hue = (math.atan2(d.dy, d.dx) * 180 / math.pi) % 360;
  return (hue, math.min(d.distance / radius, 1.0));
}

/// Meldet jede Fingerposition sofort und hält das Scrollen des Popups fern.
class _DragArea extends StatelessWidget {
  const _DragArea({required this.onDrag, required this.child});

  final ValueChanged<Offset> onDrag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        EagerGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                EagerGestureRecognizer.new, (_) {}),
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          FocusScope.of(context).unfocus();
          onDrag(e.localPosition);
        },
        onPointerMove: (e) => onDrag(e.localPosition),
        child: child,
      ),
    );
  }
}

void _paintKnob(Canvas canvas, Offset center, Color color) {
  canvas.drawCircle(center, 11, Paint()..color = Colors.black45);
  canvas.drawCircle(center, 10, Paint()..color = Colors.white);
  canvas.drawCircle(center, 7.5, Paint()..color = color);
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2;
    final center = Offset(radius, radius);
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const SweepGradient(colors: _hueColors).createShader(rect),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [Colors.white, Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = Colors.black.withValues(alpha: 1 - hsv.value),
    );

    final angle = hsv.hue * math.pi / 180;
    _paintKnob(
      canvas,
      center +
          Offset(math.cos(angle), math.sin(angle)) * (hsv.saturation * radius),
      hsv.toColor(),
    );
  }

  @override
  bool shouldRepaint(_WheelPainter old) => old.hsv != hsv;
}

const double _barInset = 14;

class _BrightnessPainter extends CustomPainter {
  const _BrightnessPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(_barInset, size.height / 2 - 6,
        size.width - 2 * _barInset, 12);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.inflate(1), const Radius.circular(7)),
      Paint()..color = Colors.grey,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.black, hsv.withValue(1).toColor()],
        ).createShader(rect),
    );
    _paintKnob(
      canvas,
      Offset(rect.left + rect.width * hsv.value, size.height / 2),
      hsv.toColor(),
    );
  }

  @override
  bool shouldRepaint(_BrightnessPainter old) => old.hsv != hsv;
}
