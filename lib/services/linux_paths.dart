import 'package:path_provider_linux/path_provider_linux.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// 1.40.0: Ordner von Musly unter Linux.
///
/// Voreingestellt wären /tmp (liegt meist im RAM, geladene Titel würden ihn
/// füllen und wären nach dem Neustart weg) und der Dokumente-Ordner.
class LinuxPaths extends PathProviderLinux {
  static void install() => PathProviderPlatform.instance = LinuxPaths();

  /// ~/.cache/com.devid.musly
  @override
  Future<String?> getTemporaryPath() async =>
      await getApplicationCachePath() ?? await super.getTemporaryPath();

  /// ~/.local/share/com.devid.musly
  @override
  Future<String?> getApplicationDocumentsPath() async =>
      await getApplicationSupportPath() ??
      await super.getApplicationDocumentsPath();
}
