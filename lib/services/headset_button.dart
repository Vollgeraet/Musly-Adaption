import 'dart:async';

import 'headset_settings.dart';
import 'advanced_settings.dart';

/// Zählt die Klicks auf die Kopfhörertaste. Aus dem Audio-Handler
/// herausgelöst in 1.30.0.
///
/// Viele Kopfhörer schicken bei zwei oder drei Klicks einfach mehrere
/// Play/Pause-Befehle und überlassen das Erkennen dem Handy. Der erste Klick
/// wirkt sofort (Musicolet wartet hier 0,7 s), weitere werden gezählt:
/// 2 und 3 lösen die eingestellten Aktionen aus, ab dem vierten wird mit
/// jedem Klick vorgespult.
class HeadsetButton {
  /// Erlaubte Pause zwischen den Klicks, Werte wie in Musicolet.
  static const window = Duration(milliseconds: 700);
  static const seekWindow = Duration(seconds: 3);

  /// Manche Geräte melden einen Klick doppelt (als Taste UND als Befehl der
  /// Mediensitzung). So kurz hintereinander klickt kein Mensch.
  static const sameEvent = Duration(milliseconds: 200);

  static Duration get seekStep => AdvancedSettings.instance.forwardStep;

  final bool Function() isPlaying;
  final Future<void> Function() play;
  final Future<void> Function() pause;
  final Future<void> Function(HeadsetAction action) perform;
  final Future<void> Function(Duration step) seekForward;
  final HeadsetAction Function(int clicks) actionFor;

  HeadsetButton({
    required this.isPlaying,
    required this.play,
    required this.pause,
    required this.perform,
    required this.seekForward,
    required this.actionFor,
  });

  int _count = 0;
  Timer? _timer;
  bool _wasPlaying = false;
  final Stopwatch _sinceLast = Stopwatch();

  /// Gerade wird gezählt.
  bool get isCounting => _timer != null;

  /// Klicks der letzten abgeschlossenen Zählung und wie lange sie her ist.
  int lastClicks = 0;
  final Stopwatch sinceFinished = Stopwatch();

  Future<void> press(Future<void> Function() firstAction) async {
    final repeated = _count > 0 && _sinceLast.elapsed < sameEvent;
    _sinceLast
      ..reset()
      ..start();
    if (repeated) return;

    _count++;
    _timer?.cancel();
    _timer = Timer(_count >= 4 ? seekWindow : window, _finish);

    if (_count == 1) {
      _wasPlaying = isPlaying();
      await firstAction();
    } else if (_count >= 4) {
      // Der erste Klick hatte pausiert.
      if (_count == 4) await _restore();
      await seekForward(seekStep);
    }
  }

  /// Bricht die Zählung ab, weil der Kopfhörer selbst "Weiter" oder "Zurück"
  /// geschickt hat, und führt nur [skip] aus.
  Future<void> replaceWith(Future<void> Function() skip) async {
    _timer?.cancel();
    _timer = null;
    _count = 0;
    await skip();
    await _restore();
  }

  Future<void> _finish() async {
    final clicks = _count;
    _count = 0;
    _timer = null;
    if (clicks != 2 && clicks != 3) return;
    lastClicks = clicks;
    sinceFinished
      ..reset()
      ..start();
    final action = actionFor(clicks);
    if (action == HeadsetAction.nothing) {
      // Als wäre nichts gewesen, also auch den ersten Klick zurücknehmen.
      if (!_wasPlaying && isPlaying()) await pause();
    } else {
      await perform(action);
    }
    await _restore();
  }

  Future<void> _restore() async {
    if (_wasPlaying && !isPlaying()) await play();
  }
}
