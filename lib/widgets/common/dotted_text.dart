import 'package:flutter/material.dart';

/// 1.37.10: Einzeiliger Text, der bei Platzmangel mit ". ." endet (Vorbild
/// Musicolet). Der zweite Punkt sitzt immer genau am rechten Rand.
class DottedText extends StatelessWidget {
  static const _dots = '. .';

  final String text;
  final TextStyle style;

  const DottedText(this.text, {super.key, required this.style});

  /// Wie viele Zeichen von [text] vor [limit] enden, oder null bei Text, der
  /// von rechts nach links läuft.
  static String? _cut(TextPainter painter, String text, double limit) {
    double endOf(String prefix) => painter
        .getOffsetForCaret(TextPosition(offset: prefix.length), Rect.zero)
        .dx;
    if (endOf(text) <= endOf('')) return null;
    // Nach sichtbaren Zeichen, damit kein Emoji zerschnitten wird.
    final chars = text.characters;
    var low = 0, high = chars.length;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (endOf(chars.take(middle).string) <= limit) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return chars.take(low).string.trimRight();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    // Genau so rechnet auch das Text-Widget.
    var full = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      full = full.copyWith(fontWeight: FontWeight.bold);
    }
    TextPainter layout(String value) => TextPainter(
          text: TextSpan(text: value, style: full),
          textDirection: direction,
          textScaler: scaler,
          maxLines: 1,
        )..layout();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final painter = layout(text);
        String? visible;
        if (painter.width > width) {
          final dots = layout(_dots);
          visible = _cut(painter, text, width - dots.width);
          dots.dispose();
        }
        painter.dispose();

        if (visible == null) {
          return Text(text,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
        }
        return Semantics(
          label: text,
          excludeSemantics: true,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(visible,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: style),
              ),
              Text(_dots, maxLines: 1, softWrap: false, style: style),
            ],
          ),
        );
      },
    );
  }
}
