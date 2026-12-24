import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 1.37.1: Gedrückt halten, das etwas früher anspringt als in Flutter üblich
/// (500 ms). Darin darf kein InkWell mit eigenem onLongPress stecken.
class QuickLongPress extends StatelessWidget {
  static const duration = Duration(milliseconds: 350);

  final VoidCallback onLongPress;
  final Widget child;

  const QuickLongPress({
    super.key,
    required this.onLongPress,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        gestures: {
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: duration),
            (recognizer) => recognizer.onLongPress = () {
              Feedback.forLongPress(context);
              onLongPress();
            },
          ),
        },
        child: child,
      );
}
