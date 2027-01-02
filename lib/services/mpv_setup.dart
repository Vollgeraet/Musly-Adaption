import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as libmpv;
// media_kit bietet keinen anderen Weg, Optionen vor dem Start zu setzen.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/initializer.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// 1.40.3: Hält mpv davon ab, seine eingebauten Lua-Skripte (Konsole, Menüs,
/// Tastenkürzel) zu starten. Musly braucht keines davon.
///
/// Mit ihnen stürzt Musly unter Linux ab: LuaJIT wirft intern Ausnahmen über
/// `_Unwind_RaiseException`. Diese Funktion steckt in libgcc und noch einmal
/// in libflutter_linux_gtk.so. Flutter ist zuerst geladen, also landet LuaJIT
/// bei der falschen (SIGSEGV im Thread "lua/...").
///
/// Die Skripte starten in `mpv_initialize`. Sie danach abzuschalten reicht
/// nicht, bis dahin kann es schon gekracht haben.
///
/// Aufrufen nach `JustAudioMediaKit.ensureInitialized`, vor dem ersten Player.
void disableMpvScripts() {
  // media_kit behält die erste Instanz und nimmt sie für jeden Player.
  Initializer(_MuslyMpv(DynamicLibrary.open(NativeLibrary.path)));
}

class _MuslyMpv extends libmpv.MPV {
  _MuslyMpv(super.dynamicLibrary);

  /// Ältere Versionen kennen nicht alle, unbekannte ignoriert mpv.
  static const _off = [
    'osc',
    'ytdl',
    'load-scripts',
    'load-stats-overlay',
    'load-console',
    'load-osd-console',
    'load-auto-profiles',
    'load-select',
    'load-positioning',
    'load-commands',
    'load-context-menu',
  ];

  @override
  int mpv_initialize(Pointer<libmpv.mpv_handle> ctx) {
    final no = 'no'.toNativeUtf8();
    for (final option in _off) {
      final name = option.toNativeUtf8();
      mpv_set_option_string(ctx, name.cast(), no.cast());
      malloc.free(name);
    }
    malloc.free(no);
    return super.mpv_initialize(ctx);
  }
}
