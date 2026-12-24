import 'dart:async';

import 'package:volume_controller/volume_controller.dart';

/// Medienlautstärke des Geräts, 0 bis 1.
///
/// Das Paket volume_controller erlaubt nur einen Zuhörer gleichzeitig. Hier
/// hört genau einer zu und gibt die Werte an alle weiter.
class SystemVolume {
  static final SystemVolume instance = SystemVolume._();
  SystemVolume._();

  final StreamController<double> _changes = StreamController.broadcast();
  bool _listening = false;

  Stream<double> get changes {
    if (!_listening) {
      _listening = true;
      VolumeController.instance.addListener(_changes.add);
    }
    return _changes.stream;
  }

  Future<double> get() => VolumeController.instance.getVolume();
}
