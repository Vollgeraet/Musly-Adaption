import 'dart:async';
import 'package:flutter/material.dart';

/// Kurze "Systemmeldung", die über der Bedienung schwebt (etwa über dem
/// Play-Button). Sie ist NICHT interagierbar und blockiert keine Eingaben:
/// Tippen darauf trifft das, was darunter liegt (z. B. den Play-Button).
///
/// Im Gegensatz zur SnackBar landet sie im Root-Overlay, hat keine Aktion und
/// lässt sich nicht wegwischen. Eine neue Meldung ersetzt die alte sofort.
class FloatingToast {
  FloatingToast._();

  static OverlayEntry? _entry;

  /// Zeigt die Meldung. Der Overlay-Zustand sollte VOR einem etwaigen
  /// Schließen eines Menüs geholt werden (siehe [overlayOf]), damit spätere
  /// Meldungen (z. B. "fertig") noch funktionieren.
  static OverlayState? overlayOf(BuildContext context) =>
      Overlay.maybeOf(context, rootOverlay: true);

  static void show(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) {
    final overlay = overlayOf(context);
    if (overlay == null) return;
    showOn(overlay, message, duration: duration);
  }

  static void showOn(
    OverlayState overlay,
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) {
    if (!overlay.mounted) return;
    _removeCurrent();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => _ToastView(
        message: message,
        duration: duration,
        onDone: () {
          if (_entry == entry) _entry = null;
          try {
            entry.remove();
          } catch (_) {}
        },
      ),
    );
    _entry = entry;
    overlay.insert(entry);
  }

  static void _removeCurrent() {
    final old = _entry;
    _entry = null;
    if (old != null) {
      try {
        old.remove();
      } catch (_) {}
    }
  }
}

class _ToastView extends StatefulWidget {
  final String message;
  final Duration duration;
  final VoidCallback onDone;

  const _ToastView({
    required this.message,
    required this.duration,
    required this.onDone,
  });

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _fade.forward();
    _timer = Timer(widget.duration, () async {
      if (!mounted) return;
      try {
        await _fade.reverse();
      } catch (_) {
        return; // Meldung wurde inzwischen ersetzt/entfernt
      }
      if (!mounted) return;
      widget.onDone();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Positioned(
      left: 24,
      right: 24,
      // Etwa über dem Play-Button der Player-Ansicht (oberhalb der
      // Navigationsleiste).
      bottom: bottomPad + 190,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: _fade,
          child: Center(
            child: Material(
              color: Colors.black.withValues(alpha: 0.82),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
