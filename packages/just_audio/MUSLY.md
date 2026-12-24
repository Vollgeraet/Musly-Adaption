# just_audio 0.9.46, angepasst für die Musly-Adaption

Zweck: bitgenaue Ausgabe über einen USB-DAC (ab Android 14). Ohne DAC oder bei
ausgeschalteter Funktion verhält sich das Paket wie das Original.

Neue Dateien (android/src/main/java):
- com/ryanheise/just_audio/MuslyOutput.java – Einstellungen, DAC-Suche, Mixer, Lautstärke
- com/ryanheise/just_audio/MuslyDspProcessor.java – Zielformat, Equalizer, App-Lautstärke
- androidx/media3/exoplayer/audio/MuslyAudioSink.java – Kopie von DefaultAudioSink (media3 1.4.1), Änderungen mit "Musly:" markiert
- androidx/media3/exoplayer/audio/MuslyTrimmingProcessor.java – Kopie von TrimmingAudioProcessor für alle Bit-Tiefen

Geänderte Dateien:
- com/ryanheise/just_audio/AudioPlayer.java – benutzt MuslyAudioSink, kann den Decoder neu starten
- lib/just_audio.dart – Getter `platformId`

Bei einem Update von just_audio muss die media3-Version in android/build.gradle
zu den beiden Kopien passen. Ordner example und test wurden weggelassen.
