import 'package:flutter/material.dart';
import '../../services/player_ui_settings_service.dart';

class PlaybackProgressSlider extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onChanged;
  final Color accentColor;

  /// Optional: Abstand vom linken/rechten Rand des Elements bis zum Anfang/Ende
  /// der Leiste (sonst 10 dp neben den Zeitfeldern).
  final double? barStartInset;
  final double? barEndInset;

  const PlaybackProgressSlider({
    super.key,
    required this.position,
    required this.duration,
    required this.onChanged,
    required this.accentColor,
    this.barStartInset,
    this.barEndInset,
  });

  @override
  State<PlaybackProgressSlider> createState() => _PlaybackProgressSliderState();
}

class _PlaybackProgressSliderState extends State<PlaybackProgressSlider> {
  bool _isDragging = false;
  double _dragValue = 0.0;

  /// Zeit ohne führende Null bei den Minuten: 0:00, 4:25, 12:03 (ab einer
  /// Stunde 1:05:09).
  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      final minutes = twoDigits(duration.inMinutes.remainder(60));
      return "${duration.inHours}:$minutes:$seconds";
    }
    return "${duration.inMinutes}:$seconds";
  }

  @override
  Widget build(BuildContext context) {
    final maxDuration = widget.duration.inMilliseconds.toDouble();
    final currentDuration =
        _isDragging ? _dragValue : widget.position.inMilliseconds.toDouble();

    final safeMax = maxDuration > 0 ? maxDuration : 1.0;
    final progress = (currentDuration / safeMax).clamp(0.0, 1.0);

    final labelStyle = TextStyle(
      color: Colors.white.withValues(alpha: 0.7),
      fontSize: 12,
      fontWeight: FontWeight.w500,
    );
    // v146: optional verbleibende statt gespielter Zeit.
    final remaining = PlayerUiSettingsService().npRemainingTime.value;
    final positionLabel = remaining
        ? '-${_formatDuration(Duration(milliseconds: (maxDuration - currentDuration).clamp(0.0, double.infinity).toInt()))}'
        : _formatDuration(Duration(milliseconds: currentDuration.toInt()));
    final totalLabel = _formatDuration(widget.duration);
    // Beide Zeitfelder gleich breit (nach der Gesamtzeit bemessen), damit die
    // Leiste beim Hochzählen nicht hin- und herspringt.
    final labelWidth = totalLabel.length * 7.2 + 2;
    // Mit "-" ist die linke Zeit ein Zeichen länger; die Leiste bleibt
    // trotzdem an ihrem Platz (siehe leftGap), nur der Text ragt etwas mehr.
    // Abstand zwischen Zeitfeld und Leiste: Standard 10, oder so, dass die
    // Leiste [barStartInset]/[barEndInset] vom jeweiligen Rand entfernt
    // beginnt/endet.
    final leftGap = widget.barStartInset != null
        ? (widget.barStartInset! - labelWidth).clamp(10.0, 400.0)
        : 10.0;
    final rightGap = widget.barEndInset != null
        ? (widget.barEndInset! - labelWidth).clamp(10.0, 400.0)
        : 10.0;

    return SizedBox(
      height: 30,
      child: Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(
              positionLabel,
              style: labelStyle,
              textAlign: TextAlign.left,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
            ),
          ),
          SizedBox(width: leftGap),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (details) {
                    setState(() {
                      _isDragging = true;
                    });
                  },
                  onHorizontalDragUpdate: (details) {
                    final dx = details.localPosition.dx.clamp(0.0, w);
                    setState(() {
                      _dragValue = (dx / w) * safeMax;
                    });
                  },
                  onHorizontalDragEnd: (details) {
                    setState(() {
                      _isDragging = false;
                    });
                    widget.onChanged(Duration(milliseconds: _dragValue.toInt()));
                  },
                  onTapDown: (details) {
                    final dx = details.localPosition.dx.clamp(0.0, w);
                    final tapValue = (dx / w) * safeMax;
                    widget.onChanged(Duration(milliseconds: tapValue.toInt()));
                  },
                  child: SizedBox(
                    height: 30,
                    child: CustomPaint(
                      size: Size(w, 30),
                      painter: _SliderPainter(
                        progress: progress,
                        isDragging: _isDragging,
                        activeColor: widget.accentColor,
                        inactiveColor: Colors.white.withValues(alpha: 0.3),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SizedBox(width: rightGap),
          SizedBox(
            width: labelWidth,
            child: Text(
              totalLabel,
              style: labelStyle,
              textAlign: TextAlign.right,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
            ),
          ),
        ],
      ),
    );
  }
}

class _SliderPainter extends CustomPainter {
  final double progress;
  final bool isDragging;
  final Color activeColor;
  final Color inactiveColor;

  _SliderPainter({
    required this.progress,
    required this.isDragging,
    required this.activeColor,
    required this.inactiveColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final trackHeight = isDragging ? 8.0 : 4.0;
    final trackRadius = Radius.circular(trackHeight / 2);

    final centerY = size.height / 2;

    final inactivePaint = Paint()
      ..color = inactiveColor
      ..style = PaintingStyle.fill;

    final inactiveRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, centerY - trackHeight / 2, size.width, trackHeight),
      trackRadius,
    );
    canvas.drawRRect(inactiveRect, inactivePaint);

    final activeWidth = size.width * progress;
    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.fill;

    final activeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, centerY - trackHeight / 2, activeWidth, trackHeight),
      trackRadius,
    );
    canvas.drawRRect(activeRect, activePaint);

    {
      final thumbRadius = isDragging ? trackHeight + 6 : 10.0;
      final thumbPaint = Paint()..color = Colors.white;
      canvas.drawCircle(Offset(activeWidth, centerY), thumbRadius, thumbPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SliderPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isDragging != isDragging ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor;
  }
}
