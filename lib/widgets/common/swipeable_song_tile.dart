import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class SwipeableSongTile extends StatefulWidget {
  final Widget child;
  final VoidCallback onSwipeToQueue;
  final bool enabled;

  const SwipeableSongTile({
    super.key,
    required this.child,
    required this.onSwipeToQueue,
    this.enabled = true,
  });

  @override
  State<SwipeableSongTile> createState() => _SwipeableSongTileState();
}

class _SwipeableSongTileState extends State<SwipeableSongTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _animation;
  double _dragOffset = 0.0;
  bool _thresholdReached = false;
  static const double _threshold = 72.0;
  static const double _maxDrag = 110.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _animation = Tween<double>(begin: 0, end: 0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    )..addListener(() {
        setState(() {
          _dragOffset = _animation.value;
        });
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;

    final newOffset =
        (_dragOffset + details.primaryDelta!).clamp(0.0, _maxDrag);
    if (newOffset != _dragOffset) {
      final wasReached = _thresholdReached;
      final isReached = newOffset >= _threshold;

      if (!wasReached && isReached) {
        HapticFeedback.mediumImpact();
      }

      setState(() {
        _dragOffset = newOffset;
        _thresholdReached = isReached;
      });
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (!widget.enabled) return;

    if (_thresholdReached) {
      widget.onSwipeToQueue();
      HapticFeedback.lightImpact();
    }

    _animation = Tween<double>(begin: _dragOffset, end: 0.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutBack),
    );
    _controller.forward(from: 0.0);
    _thresholdReached = false;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    final progress = (_dragOffset / _threshold).clamp(0.0, 1.0);
    final iconScale = 0.6 + (0.5 * progress) + (_thresholdReached ? 0.15 : 0.0);
    final primary = Theme.of(context).colorScheme.primary;
    final iconColor = _thresholdReached ? Colors.white : primary;
    final bgColor =
        _thresholdReached ? primary : primary.withValues(alpha: 0.18);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: _dragOffset > 0 ? _dragOffset : 0,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 18),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(10),
              ),
              child: _dragOffset > 15
                  ? Transform.scale(
                      scale: iconScale,
                      child: Icon(
                        CupertinoIcons.text_badge_plus,
                        color: iconColor,
                        size: 22,
                      ),
                    )
                  : null,
            ),
          ),
        ),
        Transform.translate(
          offset: Offset(_dragOffset, 0),
          // Nur ein Wischen nach RECHTS (zur Warteschlange) gehört der Kachel.
          // Wischen nach links wird abgelehnt und geht damit an die
          // wischbare Tab-Ansicht (z. B. Alle Songs -> Player).
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: <Type, GestureRecognizerFactory>{
              _RightOnlyDragRecognizer:
                  GestureRecognizerFactoryWithHandlers<_RightOnlyDragRecognizer>(
                () => _RightOnlyDragRecognizer(),
                (instance) {
                  instance
                    ..onUpdate = _onHorizontalDragUpdate
                    ..onEnd = _onHorizontalDragEnd;
                },
              ),
            },
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

/// Horizontale Wischgeste, die sich selbst ablehnt, sobald die Bewegung nach
/// links geht. So bleibt Wischen nach links für übergeordnete Gesten frei.
class _RightOnlyDragRecognizer extends HorizontalDragGestureRecognizer {
  final Map<int, double> _dx = <int, double>{};

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _dx[event.pointer] = 0;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _dx.remove(event.pointer);
    } else if (event is PointerMoveEvent) {
      final acc = _dx[event.pointer];
      if (acc != null) {
        final next = acc + event.delta.dx;
        if (next < -8) {
          _dx.remove(event.pointer);
          resolvePointer(event.pointer, GestureDisposition.rejected);
          return;
        } else if (next > 18) {
          _dx.remove(event.pointer); // Richtung "rechts" ist entschieden
        } else {
          _dx[event.pointer] = next;
        }
      }
    }
    super.handleEvent(event);
  }
}
