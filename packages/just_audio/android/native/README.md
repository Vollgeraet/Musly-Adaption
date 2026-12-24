# Musly-Decoder

`musly_decoder.c` verbindet den Player mit FFmpeg. Die fertige Bibliothek liegt in
`../src/main/jniLibs/arm64-v8a/libmusly_decoder.so`. Zum Bauen von Musly wird dieser Ordner nicht
gebraucht, nur wenn die Bibliothek selbst geändert werden soll.

## Bestandteile

- FFmpeg n7.1.1 (https://github.com/FFmpeg/FFmpeg), nur Demuxer, Decoder und Parser für Ton.
  Lizenz: LGPL 2.1 oder neuer, siehe `COPYING.LGPLv2.1`. Keine GPL-Teile.
- Einzige Änderung an FFmpeg: in `libavutil/avsscanf.c` steht `1000000000.0` statt `1000000000.0L`.
  Sonst bräuchte der Linker Hilfsfunktionen für 128-Bit-Zahlen.

## Neu bauen

Gebraucht werden clang, lld, llvm und ein JDK. Die Skripte erwarten FFmpeg in `/tmp/ffsrc`, die
Bionic-Quellen (https://github.com/aosp-mirror/platform_bionic) in `/tmp/bionic` und arbeiten in
`/tmp/ndk`.

1. `python3 mksys.py`: Header und Link-Bibliotheken für Android 7 (API 24), arm64.
2. `configure_ffmpeg.sh arm64` in `/tmp/ndk/b_arm` und `configure_ffmpeg.sh host` in
   `/tmp/ndk/b_host`, danach jeweils `make`. `ldwrap.sh` gehört nach `/tmp/ndk`.
3. `link.sh <Pfad zu packages/just_audio/android>`

Statt `mksys.py` geht auch das Android-NDK.
