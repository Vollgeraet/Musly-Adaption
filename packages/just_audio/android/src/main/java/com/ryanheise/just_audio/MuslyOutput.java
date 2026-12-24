package com.ryanheise.just_audio;

import android.annotation.TargetApi;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.media.AudioAttributes;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioMixerAttributes;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * Musly-Adaption 1.26.0: bitgenaue Ausgabe ueber einen USB-DAC.
 *
 * <p>Gemeinsamer Zustand fuer die App (Einstellungen, Equalizer), den Haupt-Player und die
 * Tonausgabe (MuslyAudioSink). Solange die Funktion aus ist oder kein DAC steckt, bleibt alles beim
 * Verhalten von just_audio.
 *
 * <p>Android 14+ leitet eine Wiedergabe unveraendert an den DAC, wenn Abtastrate, Kanaele und
 * Bit-Tiefe genau zu den vorher gesetzten "Preferred Mixer Attributes" passen.
 */
public final class MuslyOutput {
    private static final String TAG = "MuslyOutput";

    public static final int VOLUME_SOFTWARE = 0;
    public static final int VOLUME_HARDWARE = 1;
    public static final int VOLUME_NONE = 2;

    /** Anzahl und Lage der Stuetzpunkte, mit denen die App die Equalizer-Kurve schickt. */
    private static final double CURVE_LOW = 20, CURVE_SPAN = Math.log(1000);

    public interface Listener {
        /**
         * Kurz vor dem Oeffnen (true) bzw. nach dem Schliessen (false) der bitgenauen Ausgabe, auf
         * dem Wiedergabe-Thread. Android-Effekte auf der Session muessen bei true sofort weg, sonst
         * verweigert das System die Ausgabe.
         */
        void onDirectChanged(boolean direct);

        /** Irgendetwas am Zustand hat sich geaendert, auf dem Haupt-Thread. */
        void onStateChanged();
    }

    /** Ausgabeziel fuer einen Titel. */
    public static final class Target {
        final AudioDeviceInfo device;
        final Object mixerAttributes; // AudioMixerAttributes, ab Android 14
        public final int encoding; // AudioFormat.ENCODING_PCM_*
        public final int sampleRate;

        Target(AudioDeviceInfo device, Object mixerAttributes, int encoding, int sampleRate) {
            this.device = device;
            this.mixerAttributes = mixerAttributes;
            this.encoding = encoding;
            this.sampleRate = sampleRate;
        }

        String key() {
            return device.getId() + "/" + sampleRate + "/" + encoding;
        }

        public boolean sameAs(Target other) {
            return other != null && key().equals(other.key());
        }
    }

    /** Was die App am Ton veraendern soll. Unveraenderlich, wird als Ganzes ersetzt. */
    public static final class Dsp {
        public final boolean active;
        final double[] curveDb;
        public final double left;
        public final double right;
        public final boolean limiter;

        Dsp(boolean active, double[] curveDb, double left, double right, boolean limiter) {
            this.active = active;
            this.curveDb = curveDb;
            this.left = left;
            this.right = right;
            this.limiter = limiter;
        }

        /** Verstaerkung in dB bei f Hz. */
        public double gainDbAt(double f) {
            int n = curveDb.length;
            if (n == 0) return 0;
            double x = Math.log(f / CURVE_LOW) / CURVE_SPAN * (n - 1);
            if (x <= 0) return curveDb[0];
            if (x >= n - 1) return curveDb[n - 1];
            int i = (int) x;
            return curveDb[i] + (curveDb[i + 1] - curveDb[i]) * (x - i);
        }
    }

    private static final Dsp DSP_OFF = new Dsp(false, new double[0], 1, 1, false);

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static final List<Listener> listeners = new CopyOnWriteArrayList<>();
    private static final Map<String, Runnable> restarters = new HashMap<>();
    private static final Set<String> failed = Collections.synchronizedSet(new HashSet<String>());

    private static Context context;
    private static AudioManager audioManager;
    private static volatile String mainPlayer;

    // Einstellungen
    private static volatile boolean enabled;
    private static volatile boolean processingDisabled;
    private static volatile int volumeMode = VOLUME_SOFTWARE;
    private static volatile int bitDepth; // 0 = automatisch

    // Gefundenes Geraet
    private static volatile AudioDeviceInfo device;
    private static volatile boolean routed;
    private static volatile List<Object> mixers = Collections.emptyList();

    // Laufende Ausgabe
    private static volatile Target open;
    private static AudioDeviceInfo claimedDevice;

    private static volatile Dsp dsp = DSP_OFF;
    private static volatile double softwareGain = 1;
    private static int volumeBefore = -1;
    private static volatile int generation;
    private static boolean lastWanted;

    private MuslyOutput() {}

    // -- App-Seite (Haupt-Thread) -----------------------------------------------------------------

    public static void init(Context appContext) {
        if (context != null) return;
        context = appContext.getApplicationContext();
        audioManager = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        if (!isSupportedAndroid()) return;
        audioManager.registerAudioDeviceCallback(new AudioDeviceCallback() {
            @Override
            public void onAudioDevicesAdded(AudioDeviceInfo[] added) {
                refreshSoon();
            }

            @Override
            public void onAudioDevicesRemoved(AudioDeviceInfo[] removed) {
                refreshSoon();
            }
        }, main);
        Api34.registerVolumeReceiver(context);
        refresh();
    }

    public static boolean isSupportedAndroid() {
        return Build.VERSION.SDK_INT >= 34;
    }

    public static void addListener(Listener listener) {
        if (!listeners.contains(listener)) listeners.add(listener);
    }

    /** Nur der Haupt-Player gibt bitgenau aus, Vorschau und Audio-Cutter nicht. */
    public static void setMainPlayer(String id) {
        if (id == null || id.equals(mainPlayer)) return;
        mainPlayer = id;
        generation++;
        restartIfNeeded();
    }

    public static void configure(boolean on, boolean noProcessing, int volume, int bits) {
        boolean changed = on != enabled || bits != bitDepth;
        enabled = on;
        processingDisabled = noProcessing;
        volumeMode = volume;
        bitDepth = bits;
        updateVolume();
        if (changed) {
            failed.clear();
            generation++;
            restartIfNeeded();
        }
        notifyState();
    }

    public static void setEqualizer(
            boolean active, double[] curveDb, double leftDb, double rightDb, boolean limiter) {
        dsp = active
            ? new Dsp(true, curveDb.clone(), dbToGain(leftDb), dbToGain(rightDb), limiter)
            : DSP_OFF;
    }

    private static double dbToGain(double db) {
        return db <= -99 ? 0 : Math.pow(10, db / 20);
    }

    /** Android schaltet erst kurz nach dem Anstecken um, deshalb mehrfach nachsehen. */
    private static void refreshSoon() {
        for (long delay : new long[] {0, 700, 2000}) {
            main.postDelayed(new Runnable() {
                @Override
                public void run() {
                    refresh();
                }
            }, delay);
        }
    }

    /** Sucht den USB-DAC neu. */
    public static void refresh() {
        if (audioManager == null || !isSupportedAndroid()) return;
        AudioDeviceInfo found = null;
        for (AudioDeviceInfo d : audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
            if (isUsb(d)) {
                found = d;
                break;
            }
        }
        List<Object> foundMixers =
            found == null ? Collections.emptyList() : Api34.bitPerfectMixers(audioManager, found);
        boolean foundRouted = found != null && Api34.isRoutedTo(audioManager, found);
        AudioDeviceInfo old = device;
        boolean sameDevice = old == null ? found == null : found != null && old.getId() == found.getId();
        boolean changed = !sameDevice || foundRouted != routed || foundMixers.size() != mixers.size();
        device = found;
        mixers = foundMixers;
        routed = foundRouted;
        updateVolume();
        if (changed) {
            if (!sameDevice) failed.clear();
            generation++;
            restartIfNeeded();
            notifyState();
        }
    }

    public static Map<String, Object> state() {
        Map<String, Object> m = new HashMap<>();
        AudioDeviceInfo d = device;
        Target t = open;
        m.put("android", isSupportedAndroid());
        m.put("device", d == null ? null : deviceName(d));
        m.put("bitPerfect", !mixers.isEmpty());
        m.put("routed", routed);
        m.put("direct", t != null);
        m.put("sampleRate", t == null ? 0 : t.sampleRate);
        m.put("bits", t == null ? 0 : bitsOf(t.encoding));
        m.put("failed", !failed.isEmpty());
        return m;
    }

    private static String deviceName(AudioDeviceInfo d) {
        CharSequence name = d.getProductName();
        return name == null || name.length() == 0 ? "USB-DAC" : name.toString();
    }

    private static boolean isUsb(AudioDeviceInfo d) {
        int type = d.getType();
        return type == AudioDeviceInfo.TYPE_USB_DEVICE || type == AudioDeviceInfo.TYPE_USB_HEADSET;
    }

    private static void notifyState() {
        main.post(new Runnable() {
            @Override
            public void run() {
                for (Listener l : listeners) l.onStateChanged();
            }
        });
    }

    // -- Player -----------------------------------------------------------------------------------

    static void registerPlayer(String id, Runnable restartAudio) {
        restarters.put(id, restartAudio);
    }

    static void unregisterPlayer(String id) {
        restarters.remove(id);
    }

    /**
     * Ob der Decoder in voller Aufloesung (Float) liefern soll, wird nur beim Start des Decoders
     * festgelegt. Aendert sich das, muss er neu anlaufen.
     */
    private static void restartIfNeeded() {
        boolean wanted = isWanted(mainPlayer);
        if (wanted == lastWanted) return;
        lastWanted = wanted;
        Runnable restart = restarters.get(mainPlayer);
        if (restart != null) restart.run();
    }

    // -- Tonausgabe (Wiedergabe-Thread) -----------------------------------------------------------

    /** Aendert sich, wenn die Ausgabe neu gewaehlt werden muss. */
    public static int generation() {
        return generation;
    }

    /** Funktion an, DAC da und fuer diesen Player zustaendig. */
    public static boolean isWanted(String playerId) {
        return enabled && playerId != null && playerId.equals(mainPlayer)
            && device != null && routed && !mixers.isEmpty();
    }

    /** Passendes Ziel, oder null fuer die normale Ausgabe. */
    public static Target targetFor(String playerId, int sampleRate, int channelCount) {
        if (!isWanted(playerId) || channelCount < 1 || channelCount > 2) return null;
        AudioDeviceInfo d = device;
        Target t = d == null ? null : Api34.choose(d, mixers, sampleRate, bitDepth);
        return t == null || failed.contains(t.key()) ? null : t;
    }

    /** Vor dem Anlegen des AudioTrack: Effekte weg, Mixer umstellen. */
    public static boolean open(Target target) {
        open = target;
        for (Listener l : listeners) l.onDirectChanged(true);
        boolean ok = Api34.claim(audioManager, target);
        if (!ok) {
            Log.w(TAG, "Mixer-Einstellung abgelehnt: " + target.key());
            fail(target);
            return false;
        }
        claimedDevice = target.device;
        updateVolumeSoon();
        notifyState();
        return true;
    }

    /** Dieses Ziel bis zur naechsten Aenderung nicht mehr versuchen. */
    public static void fail(Target target) {
        failed.add(target.key());
        close();
    }

    public static void close() {
        AudioDeviceInfo claimed = claimedDevice;
        claimedDevice = null;
        if (claimed != null) Api34.release(audioManager, claimed);
        if (open == null) return;
        open = null;
        for (Listener l : listeners) l.onDirectChanged(false);
        updateVolumeSoon();
        notifyState();
    }

    private static void updateVolumeSoon() {
        main.post(new Runnable() {
            @Override
            public void run() {
                updateVolume();
            }
        });
    }

    public static boolean isDirect() {
        return open != null;
    }

    /** Equalizer und Balance, falls die App den Ton bearbeiten darf. */
    public static Dsp dsp() {
        return processingDisabled ? DSP_OFF : dsp;
    }

    /** Lautstaerke, die die App selbst einrechnet; bei den anderen beiden Arten 1. */
    public static double appVolume(float playerVolume) {
        return volumeMode == VOLUME_SOFTWARE ? softwareGain * playerVolume : 1;
    }

    // -- Lautstaerke ------------------------------------------------------------------------------

    private static void updateVolume() {
        AudioDeviceInfo d = device;
        if (d == null || audioManager == null) return;
        try {
            int stream = AudioManager.STREAM_MUSIC;
            int max = audioManager.getStreamMaxVolume(stream);
            int index = audioManager.getStreamVolume(stream);
            if (open != null && volumeMode == VOLUME_NONE) {
                // Volle Lautstaerke; Android merkt sie sich je Ausgabegeraet.
                if (volumeBefore < 0) volumeBefore = index;
                if (index != max) audioManager.setStreamVolume(stream, max, 0);
                return;
            }
            if (volumeBefore >= 0 && routed) {
                // Zurueck auf den alten Wert, sonst bliebe der DAC auf voller Lautstaerke.
                index = volumeBefore;
                volumeBefore = -1;
                audioManager.setStreamVolume(stream, index, 0);
            }
            softwareGain = index <= 0 || audioManager.isStreamMute(stream)
                ? 0
                : index >= max ? 1 : Api34.volumeGain(audioManager, index, d.getType());
        } catch (RuntimeException e) {
            Log.w(TAG, "Lautstaerke: " + e);
        }
    }

    static int bitsOf(int encoding) {
        switch (encoding) {
            case AudioFormat.ENCODING_PCM_32BIT:
                return 32;
            case AudioFormat.ENCODING_PCM_24BIT_PACKED:
                return 24;
            case AudioFormat.ENCODING_PCM_16BIT:
                return 16;
            default:
                return 0;
        }
    }

    @TargetApi(34)
    private static final class Api34 {
        private static final AudioAttributes MEDIA = new AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build();

        static void registerVolumeReceiver(Context context) {
            context.registerReceiver(new BroadcastReceiver() {
                @Override
                public void onReceive(Context c, Intent intent) {
                    updateVolume();
                }
            }, new IntentFilter("android.media.VOLUME_CHANGED_ACTION"), Context.RECEIVER_NOT_EXPORTED);
        }

        static List<Object> bitPerfectMixers(AudioManager am, AudioDeviceInfo d) {
            List<Object> result = new ArrayList<>();
            for (AudioMixerAttributes a : am.getSupportedMixerAttributes(d)) {
                if (a.getMixerBehavior() == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
                        && a.getFormat().getChannelMask() == AudioFormat.CHANNEL_OUT_STEREO
                        && bitsOf(a.getFormat().getEncoding()) != 0) {
                    result.add(a);
                }
            }
            return result;
        }

        static boolean isRoutedTo(AudioManager am, AudioDeviceInfo d) {
            for (AudioDeviceInfo r : am.getAudioDevicesForAttributes(MEDIA)) {
                if (r.getId() == d.getId() || (isUsb(r) && r.getType() == d.getType())) return true;
            }
            return false;
        }

        /**
         * Automatisch = hoechste Bit-Tiefe des DACs; Auffuellen mit Nullen aendert nichts am Ton.
         * Fehlt die gewuenschte Tiefe, die naechsthoehere, sonst die hoechste.
         */
        static Target choose(AudioDeviceInfo d, List<Object> mixers, int sampleRate, int wantedBits) {
            AudioMixerAttributes best = null;
            int bestBits = 0;
            for (Object o : mixers) {
                AudioMixerAttributes a = (AudioMixerAttributes) o;
                if (a.getFormat().getSampleRate() != sampleRate) continue;
                int bits = bitsOf(a.getFormat().getEncoding());
                boolean better;
                if (best == null) {
                    better = true;
                } else if (wantedBits == 0) {
                    better = bits > bestBits;
                } else {
                    boolean enough = bits >= wantedBits;
                    boolean bestEnough = bestBits >= wantedBits;
                    better = enough != bestEnough ? enough : enough ? bits < bestBits : bits > bestBits;
                }
                if (better) {
                    best = a;
                    bestBits = bits;
                }
            }
            return best == null
                ? null
                : new Target(d, best, best.getFormat().getEncoding(), sampleRate);
        }

        static boolean claim(AudioManager am, Target t) {
            try {
                return am.setPreferredMixerAttributes(
                    MEDIA, t.device, (AudioMixerAttributes) t.mixerAttributes);
            } catch (RuntimeException e) {
                Log.w(TAG, "setPreferredMixerAttributes: " + e);
                return false;
            }
        }

        static void release(AudioManager am, AudioDeviceInfo d) {
            try {
                am.clearPreferredMixerAttributes(MEDIA, d);
            } catch (RuntimeException e) {
                Log.w(TAG, "clearPreferredMixerAttributes: " + e);
            }
        }

        static double volumeGain(AudioManager am, int index, int deviceType) {
            float db = am.getStreamVolumeDb(AudioManager.STREAM_MUSIC, index, deviceType);
            return Float.isNaN(db) || db <= -200 ? 0 : Math.min(1, Math.pow(10, db / 20));
        }
    }
}
