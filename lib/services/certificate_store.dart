import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 1.39.0: Bewahrt die ausgewählte Root-CA dauerhaft auf. Die Dateiauswahl
/// liefert auf Android nur eine Kopie im Cache, die jederzeit gelöscht werden
/// darf.
class CertificateStore {
  CertificateStore._();

  static Future<Directory> _folder() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/certificates').create(recursive: true);
  }

  /// Prüft [path] und kopiert die Datei in den eigenen Ordner der App. Wirft
  /// eine [FormatException], wenn kein Zertifikat darin steht.
  static Future<String> import(String path) async {
    final bytes = toPem(await File(path).readAsBytes());
    try {
      SecurityContext(withTrustedRoots: false)
          .setTrustedCertificatesBytes(bytes);
    } catch (_) {
      throw const FormatException('Die Datei enthält kein Zertifikat.');
    }
    final name = path.split(RegExp(r'[\\/]')).last;
    final folder = (await _folder()).path;
    var target = File('$folder/$name');
    if (target.path == path) return path;
    // Gleicher Name, anderer Inhalt: neue Datei, damit die Änderung auffällt.
    if (await target.exists() && !listEquals(await target.readAsBytes(), bytes)) {
      target = File('$folder/${DateTime.now().millisecondsSinceEpoch}_$name');
    }
    await target.writeAsBytes(bytes, flush: true);
    return target.path;
  }

  /// Übernimmt ein vor 1.39.0 gewähltes Zertifikat, solange es noch da ist.
  static Future<String?> adopt(String? path) async {
    if (path == null || path.isEmpty) return path;
    try {
      if (path.startsWith((await _folder()).path)) return path;
      if (await File(path).exists()) return await import(path);
    } catch (_) {}
    return path;
  }

  /// Dart liest nur das Textformat (PEM), .cer und .der sind oft binär.
  static Uint8List toPem(Uint8List bytes) {
    const begin = '-----BEGIN CERTIFICATE-----';
    if (latin1.decode(bytes).contains(begin)) return bytes;
    final text = base64.encode(bytes);
    final lines = [
      for (var i = 0; i < text.length; i += 64)
        text.substring(i, i + 64 > text.length ? text.length : i + 64),
    ];
    return utf8
        .encode('$begin\n${lines.join('\n')}\n-----END CERTIFICATE-----\n');
  }
}
