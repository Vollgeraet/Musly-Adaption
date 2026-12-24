# just_audio 0.9.46, angepasst für die Musly-Adaption

Zweck:
- bitgenaue Ausgabe über einen USB-DAC (seit 1.26.0, ab Android 14)
- eigener Decoder auf Basis von FFmpeg (seit 1.32.0, nur arm64)

Ohne DAC und mit System-Decoder verhält sich das Paket wie das Original.

Neue Dateien (android/src/main/java):
- com/ryanheise/just_audio/MuslyOutput.java – Einstellungen, DAC-Suche, Mixer, Lautstärke
- com/ryanheise/just_audio/MuslyDspProcessor.java – Zielformat, Equalizer, App-Lautstärke
- androidx/media3/exoplayer/audio/MuslyAudioSink.java – Kopie von DefaultAudioSink (media3 1.4.1), Änderungen mit "Musly:" markiert
- androidx/media3/exoplayer/audio/MuslyTrimmingProcessor.java – Kopie von TrimmingAudioProcessor für alle Bit-Tiefen
- com/ryanheise/just_audio/MuslyDecoder.java – Verbindung zu libmusly_decoder.so
- com/ryanheise/just_audio/MuslyExtractor.java – hängt den Decoder in ExoPlayer ein

Außerdem: android/src/main/jniLibs (fertige Bibliothek), android/native (Quelltext,
Bauanleitung, Lizenz), android/consumer-rules.pro

Geänderte Dateien:
- com/ryanheise/just_audio/AudioPlayer.java – benutzt MuslyAudioSink, kann den Decoder neu starten und wählt ihn aus
- com/ryanheise/just_audio/MainMethodCallHandler.java – Aufruf `muslyDecoder`
- android/build.gradle – consumer-rules.pro
- lib/just_audio.dart – Getter `platformId`

Bei einem Update von just_audio muss die media3-Version in android/build.gradle
zu den beiden Kopien passen. Ordner example und test wurden weggelassen.
