package com.ryanheise.just_audio;

import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.net.Uri;
import android.util.Log;
import androidx.annotation.Keep;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * Musly-Adaption 1.32.0: eigener Decoder auf Basis von FFmpeg (native/musly_decoder.c). Liest
 * Container und Codec selbst und liefert fertiges PCM.
 */
@Keep
public final class MuslyDecoder {
    private static final String TAG = "MuslyDecoder";

    /** Rueckgabewerte von {@link #next}. */
    static final int EOF = -1, FAILED = -3;
    private static final int IO_FAILED = -2;

    /** Woher die Datei kommt. */
    interface Input {
        /** Bytes, oder -1 am Ende. */
        int read(byte[] target, int size) throws IOException;

        void seek(long position) throws IOException;
    }

    private static volatile boolean enabled;
    private static Boolean available;

    static void setEnabled(boolean on) {
        enabled = on;
    }

    /** Die Bibliothek liegt nur fuer 64-Bit-Handys (arm64) bei. */
    static synchronized boolean isAvailable() {
        if (available == null) {
            try {
                System.loadLibrary("musly_decoder");
                available = true;
            } catch (Throwable e) {
                Log.w(TAG, "nicht verfuegbar: " + e);
                available = false;
            }
        }
        return available;
    }

    /**
     * Titel aus der Mediathek kommen als Datei oder ueber den Zwischenspeicher von just_audio
     * (127.0.0.1). Alles andere, etwa Radiosender, bleibt beim System-Decoder.
     */
    static boolean useFor(Uri uri) {
        if (!enabled || !isAvailable()) return false;
        String scheme = uri.getScheme();
        if (scheme == null || scheme.equals("file") || scheme.equals("content")) return true;
        String host = uri.getHost();
        return "127.0.0.1".equals(host) || "localhost".equals(host);
    }

    /** Dateiendungen, die Android auf diesem Geraet selbst abspielt. */
    static List<String> systemFormats() {
        Set<String> types = new HashSet<>();
        try {
            for (MediaCodecInfo codec : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
                if (codec.isEncoder()) continue;
                for (String type : codec.getSupportedTypes()) types.add(type.toLowerCase(Locale.ROOT));
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "systemFormats: " + e);
        }
        List<String> result = new ArrayList<>();
        // Unkomprimiert, dafuer braucht es keinen Codec.
        result.add("wav");
        String[][] known = {
            {"audio/mpeg", "mp3"},
            {"audio/mp4a-latm", "aac", "m4a", "m4b", "mp4"},
            {"audio/flac", "flac"},
            {"audio/vorbis", "ogg", "oga", "mka", "webm"},
            {"audio/opus", "opus"},
            {"audio/3gpp", "amr", "3gp"},
            {"audio/ac3", "ac3"},
            {"audio/eac3", "ec3"},
            {"audio/vnd.dts", "dts"},
        };
        for (String[] k : known) {
            if (types.contains(k[0])) result.addAll(Arrays.asList(k).subList(1, k.length));
        }
        return result;
    }

    // -- Ein geoeffneter Titel --------------------------------------------------------------------

    private final Input input;
    private final long[] time = new long[1];
    private long handle;
    private IOException failure;

    int sampleRate;
    int channelCount;
    int encoding;
    /** In Mikrosekunden, -1 = unbekannt. */
    long durationUs;

    MuslyDecoder(Input input) {
        this.input = input;
    }

    /** false = Format unbekannt. */
    boolean open(long length) throws IOException {
        failure = null;
        handle = nativeOpen(length);
        throwFailure();
        if (handle == 0) return false;
        long[] info = nativeInfo(handle);
        sampleRate = (int) info[0];
        channelCount = (int) info[1];
        encoding = (int) info[2];
        durationUs = info[3];
        return true;
    }

    /**
     * Dekodiert das naechste Stueck in den direkten Puffer. Rueckgabe: Bytes ab Position 0, 0 =
     * nochmal rufen, sonst {@link #EOF} oder {@link #FAILED}.
     */
    int next(ByteBuffer target) throws IOException {
        int n = nativeRead(handle, target, time);
        if (n == IO_FAILED) {
            throwFailure();
            throw new IOException("Lesefehler");
        }
        return n;
    }

    /** Zeit des zuletzt gelieferten Stuecks. */
    long timeUs() {
        return time[0];
    }

    /** false = in dieser Datei nicht moeglich. */
    boolean seekTo(long us) throws IOException {
        failure = null;
        boolean ok = nativeSeek(handle, us);
        throwFailure();
        return ok;
    }

    void skipUntil(long us) {
        nativeSkipUntil(handle, us);
    }

    void close() {
        if (handle != 0) nativeClose(handle);
        handle = 0;
    }

    private void throwFailure() throws IOException {
        IOException e = failure;
        failure = null;
        if (e == null) return;
        throw e;
    }

    /** Wird aus C gerufen. -1 = Ende, -2 = Fehler. */
    @Keep
    private int read(byte[] target, int size) {
        if (failure != null) return -2;
        try {
            return input.read(target, size);
        } catch (IOException e) {
            failure = e;
        } catch (RuntimeException e) {
            failure = new IOException(e);
        }
        return -2;
    }

    /** Wird aus C gerufen. Ein Fehler zeigt sich beim naechsten Lesen. */
    @Keep
    private void seek(long position) {
        try {
            input.seek(position);
        } catch (IOException e) {
            failure = e;
        } catch (RuntimeException e) {
            failure = new IOException(e);
        }
    }

    private native long nativeOpen(long length);

    private native long[] nativeInfo(long handle);

    private native int nativeRead(long handle, ByteBuffer target, long[] time);

    private native boolean nativeSeek(long handle, long us);

    private native void nativeSkipUntil(long handle, long us);

    private native void nativeClose(long handle);
}
