import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/advanced_settings.dart';

/// Größe des Play-Knopfs (dp). Wird auch von der Player-Ansicht gebraucht, um
/// die Fortschrittsleiste auf die Knöpfe abzustimmen.
const double playButtonSize = 77.4; // 86 - 10 %

/// v146: Breite der beiden Schnellspul-Tasten samt Abstand (links + rechts
/// vom Play-Knopf). Die Player-Ansicht verschiebt damit die Leiste.
const double fastSeekButtonBox = 32;
const double fastSeekExtraWidth = 2 * (fastSeekButtonBox + 2);

/// Abstand der Tastenreihe zum Rand, an der Zeitangabe ausgerichtet: links
/// endet das Lautstärke-Symbol an der letzten Null der Startzeit ("0:00"),
/// rechts der Equalizer am ":" der Gesamtzeit (z. B. "4:25").
EdgeInsets playbackControlsPadding(BuildContext context) {
  const sideMargin = 17.0; // Rand von Leiste und Aktionsreihe
  const iconInset = 12.0; // Innenabstand der Symbolknöpfe
  const buttonBox = 48.0;
  final style = DefaultTextStyle.of(context)
      .style
      .merge(const TextStyle(fontSize: 12, fontWeight: FontWeight.w500));
  double widthOf(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  return EdgeInsets.only(
    // Lautstärke-Symbol: 21 breit, mittig im 24er-Feld, rechte Kante bei
    // 21/24. Equalizer: rechte Kante bei 22 von 24.
    left: sideMargin +
        widthOf('0:00') -
        (iconInset + (24.0 - 21.0) / 2 + 21.0 * 21.0 / 24.0),
    right: sideMargin + widthOf('25') - (buttonBox - iconInset - 22.0),
  );
}

class PlaybackControls extends StatelessWidget {
  final bool isPlaying;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback onVolumeTap;
  final VoidCallback onEqualizerTap;
  final bool isVolumePopupActive;
  final bool isRepeatEnabled;
  final VoidCallback onRepeatToggle;
  final Color accentColor;

  /// v146: Tasten für schnellen Vor-/Rücklauf (±10 s) neben Play.
  final bool showFastSeek;

  /// v146: Spulen (Schnellspul-Tasten, langes Drücken auf Zurück/Weiter).
  final void Function(Duration delta)? onSeekBy;

  /// 1.38.0: false = Zurück/Weiter ausgegraut (Radio).
  final bool canSkip;

  const PlaybackControls({
    super.key,
    required this.isPlaying,
    required this.onPlayPause,
    required this.onNext,
    required this.onPrevious,
    required this.onVolumeTap,
    required this.onEqualizerTap,
    this.isVolumePopupActive = false,
    required this.isRepeatEnabled,
    required this.onRepeatToggle,
    this.accentColor = Colors.white,
    this.showFastSeek = false,
    this.onSeekBy,
    this.canSkip = true,
  });

  @override
  Widget build(BuildContext context) {
    // spaceBetween: Lautstärke links und Equalizer rechts sitzen fest am
    // Rand (unabhängig davon, ob gerade Play oder Pause gezeigt wird); die
    // Mitte (Play) bleibt dank der symmetrischen Knöpfe zentriert.
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _SecondaryControlButton(
          icon: Icons.volume_up_rounded,
          iconSize: 21, // v51: ca. 12,5 % kleiner
          isActive: isVolumePopupActive,
          activeColor: accentColor,
          onTap: onVolumeTap,
        ),
        _MainControlButton(
          icon: Icons.skip_previous_sharp,
          size: 48,
          iconSize: 40.5, // 45 - 10 % (Feld bleibt 48)
          onTap: onPrevious,
          enabled: canSkip,
          // v146: gedrückt halten = zurückspulen
          onHoldTick: onSeekBy == null
              ? null
              : () => onSeekBy!(const Duration(seconds: -5)),
        ),
        // Symbol 69,1 dp = 1,2 x 57,6 (das waren 1,2 x 48): insgesamt ca. 44 %
        // größer als Zurück/Weiter.
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showFastSeek) ...[
              _FastSeekButton(
                icon: Icons.fast_rewind_rounded,
                onTap: () => onSeekBy?.call(-AdvancedSettings.instance.rewindStep),
              ),
              const SizedBox(width: 2),
            ],
            _PlayPauseButton(
              isPlaying: isPlaying,
              onTap: onPlayPause,
              size: playButtonSize,
              iconSize: playButtonSize * 0.76,
            ),
            if (showFastSeek) ...[
              const SizedBox(width: 2),
              _FastSeekButton(
                icon: Icons.fast_forward_rounded,
                onTap: () => onSeekBy?.call(AdvancedSettings.instance.forwardStep),
              ),
            ],
          ],
        ),
        _MainControlButton(
          icon: Icons.skip_next_sharp,
          size: 48,
          iconSize: 40.5, // 45 - 10 % (Feld bleibt 48)
          onTap: onNext,
          enabled: canSkip,
          // v146: gedrückt halten = vorspulen
          onHoldTick: onSeekBy == null
              ? null
              : () => onSeekBy!(const Duration(seconds: 5)),
        ),
        // 1.24.0: öffnet den Equalizer. (Der Wiederholen-Schalter sitzt in
        // der Aktionsreihe über der Leiste.)
        _SecondaryControlButton(
          icon: Icons.equalizer_rounded,
          isActive: false,
          activeColor: accentColor,
          onTap: onEqualizerTap,
        ),
      ],
    );
  }
}

class _PlayPauseButton extends StatefulWidget {
  final bool isPlaying;
  final VoidCallback onTap;
  final double size;
  final double? iconSize;

  const _PlayPauseButton({
    required this.isPlaying,
    required this.onTap,
    this.size = 72,
    this.iconSize,
  });

  @override
  State<_PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<_PlayPauseButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) {
        setState(() => _isPressed = true);
        HapticFeedback.lightImpact();
      },
      onTapUp: (_) {
        setState(() => _isPressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _isPressed = false),
      child: AnimatedScale(
        scale: _isPressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          // Grauer Ring nur kurz beim Drücken, danach blendet er aus.
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: _isPressed ? 0.2 : 0.0),
          ),
          child: Icon(
            widget.isPlaying ? Icons.pause_sharp : Icons.play_arrow_sharp,
            size: widget.iconSize ?? widget.size * 0.6,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _MainControlButton extends StatefulWidget {
  final IconData icon;
  final double size;
  final double? iconSize;
  final VoidCallback onTap;
  final VoidCallback? onHoldTick;
  final bool enabled;

  const _MainControlButton({
    required this.icon,
    required this.onTap,
    this.size = 48,
    this.iconSize,
    this.onHoldTick,
    this.enabled = true,
  });

  @override
  State<_MainControlButton> createState() => _MainControlButtonState();
}

class _MainControlButtonState extends State<_MainControlButton> {
  bool _isPressed = false;
  Timer? _hold;

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  void _stopHold() {
    _hold?.cancel();
    _hold = null;
    if (mounted) setState(() => _isPressed = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return SizedBox.square(
        dimension: widget.size,
        child: Icon(widget.icon,
            size: widget.iconSize ?? widget.size,
            color: Colors.white.withValues(alpha: 0.2)),
      );
    }
    final hold = widget.onHoldTick;
    return GestureDetector(
      onLongPressStart: hold == null
          ? null
          : (_) {
              setState(() => _isPressed = true);
              hold();
              _hold = Timer.periodic(
                  const Duration(milliseconds: 250), (_) => hold());
            },
      onLongPressEnd: hold == null ? null : (_) => _stopHold(),
      onLongPressCancel: hold == null ? null : _stopHold,
      onTapDown: (_) {
        setState(() => _isPressed = true);
        HapticFeedback.lightImpact();
      },
      onTapUp: (_) {
        setState(() => _isPressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _isPressed = false),
      child: AnimatedScale(
        scale: _isPressed ? 0.85 : 1.0,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          // Ring ragt über die Größe des Symbols hinaus, ohne das Layout zu
          // verändern.
          child: OverflowBox(
            minWidth: widget.size + 20,
            maxWidth: widget.size + 20,
            minHeight: widget.size + 20,
            maxHeight: widget.size + 20,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: _isPressed ? 0.2 : 0.0),
              ),
              child: Center(
                child: Icon(
                  widget.icon,
                  size: widget.iconSize ?? widget.size,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SecondaryControlButton extends StatelessWidget {
  final IconData icon;
  final bool isActive;
  final Color activeColor;
  final VoidCallback onTap;
  final bool enabled;
  final double iconSize;

  const _SecondaryControlButton({
    required this.icon,
    this.iconSize = 24,
    required this.isActive,
    required this.activeColor,
    required this.onTap,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          // 24er-Feld bleibt, das Symbol sitzt mittig darin.
          SizedBox(
            width: 24,
            height: 24,
            child: Center(
              child: Icon(
                icon,
                color: !enabled
                    ? Colors.white.withValues(alpha: 0.2)
                    : (isActive
                        ? activeColor
                        : Colors.white.withValues(alpha: 0.5)),
                size: iconSize,
              ),
            ),
          ),
          if (isActive)
            Positioned(
              bottom: -6,
              child: Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: activeColor,
                ),
              ),
            ),
        ],
      ),
      onPressed: !enabled
          ? null
          : () {
              HapticFeedback.lightImpact();
              onTap();
            },
    );
  }
}

/// v146: kleine Taste für schnellen Vor-/Rücklauf (±10 s).
class _FastSeekButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _FastSeekButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: SizedBox(
        width: fastSeekButtonBox,
        height: fastSeekButtonBox + 16,
        child: Center(child: Icon(icon, size: 26, color: Colors.white70)),
      ),
    );
  }
}
