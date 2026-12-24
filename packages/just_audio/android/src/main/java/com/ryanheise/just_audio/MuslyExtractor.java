package com.ryanheise.just_audio;

import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.common.DataReader;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.ParserException;
import androidx.media3.common.util.ParsableByteArray;
import androidx.media3.common.util.Util;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSourceUtil;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import androidx.media3.exoplayer.source.ProgressiveMediaExtractor;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.extractor.SeekMap;
import androidx.media3.extractor.SeekPoint;
import androidx.media3.extractor.TrackOutput;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.List;
import java.util.Map;

/**
 * Musly-Adaption 1.32.0: haengt den {@link MuslyDecoder} in ExoPlayer ein. Nach aussen sieht das
 * aus wie eine WAV-Datei: eine Spur mit fertigem PCM.
 *
 * <p>FFmpeg muss in der Datei frei springen koennen, deshalb liest diese Klasse selbst. Die
 * Datenquelle, die ExoPlayer oeffnet, ist nur ein Platzhalter ({@link #PLACEHOLDER}).
 */
final class MuslyExtractor implements ProgressiveMediaExtractor {
    static final DataSource.Factory PLACEHOLDER = new DataSource.Factory() {
        @Override
        public DataSource createDataSource() {
            return new NoData();
        }
    };

    private static final int BUFFER_BYTES = 256 * 1024;

    private final Uri uri;
    private final SourceInput input;
    private final ByteBuffer pcm = ByteBuffer.allocateDirect(BUFFER_BYTES);
    private final ParsableByteArray sample = new ParsableByteArray(BUFFER_BYTES);

    private MuslyDecoder decoder;
    private TrackOutput track;
    private int frameBytes;
    private long pendingSeekUs = C.TIME_UNSET;
    /** Hier geht es weiter. */
    private long nextTimeUs;
    /** Ausgegebene Bytes; ExoPlayer prueft daran, wann der Puffer voll genug ist. */
    private long produced;

    MuslyExtractor(Uri uri, DataSource.Factory sourceFactory) {
        this.uri = uri;
        input = new SourceInput(uri, sourceFactory.createDataSource());
    }

    @Override
    public void init(
            DataReader ignored,
            Uri ignoredUri,
            Map<String, List<String>> responseHeaders,
            long position,
            long length,
            ExtractorOutput output) throws IOException {
        if (decoder == null) openDecoder();
        if (track != null) return;
        final long durationUs = decoder.durationUs < 0 ? C.TIME_UNSET : decoder.durationUs;
        frameBytes = Util.getPcmFrameSize(decoder.encoding, decoder.channelCount);
        track = output.track(0, C.TRACK_TYPE_AUDIO);
        track.format(new Format.Builder()
            .setSampleMimeType(MimeTypes.AUDIO_RAW)
            .setChannelCount(decoder.channelCount)
            .setSampleRate(decoder.sampleRate)
            .setPcmEncoding(decoder.encoding)
            .setAverageBitrate(frameBytes * decoder.sampleRate * 8)
            .setMaxInputSize(BUFFER_BYTES)
            .build());
        output.endTracks();
        output.seekMap(new SeekMap() {
            @Override
            public boolean isSeekable() {
                return true;
            }

            @Override
            public long getDurationUs() {
                return durationUs;
            }

            @Override
            public SeekPoints getSeekPoints(long timeUs) {
                return new SeekPoints(new SeekPoint(timeUs, 0));
            }
        });
    }

    private void openDecoder() throws IOException {
        closeDecoder();
        MuslyDecoder d = new MuslyDecoder(input);
        input.seek(0);
        if (!d.open(input.length())) {
            throw ParserException.createForMalformedContainer(
                "Der Musly-Decoder kennt dieses Format nicht: " + uri, null);
        }
        decoder = d;
        nextTimeUs = 0;
    }

    private void closeDecoder() {
        if (decoder != null) decoder.close();
        decoder = null;
    }

    @Override
    public void release() {
        closeDecoder();
        input.close();
    }

    @Override
    public void disableSeekingOnMp3Streams() {}

    @Override
    public long getCurrentInputPosition() {
        return produced;
    }

    @Override
    public void seek(long position, long seekTimeUs) {
        pendingSeekUs = seekTimeUs;
        produced = 0;
    }

    @Override
    public int read(PositionHolder positionHolder) throws IOException {
        if (pendingSeekUs != C.TIME_UNSET) {
            if (pendingSeekUs != nextTimeUs) seekDecoder(pendingSeekUs);
            pendingSeekUs = C.TIME_UNSET;
        }
        int n;
        try {
            n = decoder.next(pcm);
        } catch (IOException e) {
            // Beim naechsten Versuch genau hier weitermachen.
            pendingSeekUs = nextTimeUs;
            nextTimeUs = C.TIME_UNSET;
            throw e;
        }
        if (n == 0) return Extractor.RESULT_CONTINUE;
        if (n < 0) {
            if (n == MuslyDecoder.FAILED && produced == 0) {
                throw ParserException.createForMalformedContainer("Datei beschaedigt: " + uri, null);
            }
            return Extractor.RESULT_END_OF_INPUT;
        }
        pcm.position(0);
        pcm.get(sample.getData(), 0, n);
        sample.setPosition(0);
        track.sampleData(sample, n);
        track.sampleMetadata(decoder.timeUs(), C.BUFFER_FLAG_KEY_FRAME, n, 0, null);
        nextTimeUs = decoder.timeUs() + n / frameBytes * 1000000L / decoder.sampleRate;
        produced += n;
        return Extractor.RESULT_CONTINUE;
    }

    private void seekDecoder(long us) throws IOException {
        nextTimeUs = C.TIME_UNSET;
        if (decoder == null || !decoder.seekTo(us)) {
            // Kein Index in der Datei: von vorn dekodieren und bis zum Ziel verwerfen.
            openDecoder();
            decoder.skipUntil(us);
        }
        nextTimeUs = us;
    }

    /** Liest an beliebiger Stelle; oeffnet die Quelle dafuer bei Bedarf neu. */
    private static final class SourceInput implements MuslyDecoder.Input {
        /** Kurze Spruenge nach vorn werden ueberlesen, das ist schneller als eine neue Anfrage. */
        private static final int READ_OVER = 128 * 1024;

        private final Uri uri;
        private final DataSource source;
        private final byte[] scrap = new byte[8192];
        private boolean open;
        private long position;
        private long length = C.LENGTH_UNSET;

        SourceInput(Uri uri, DataSource source) {
            this.uri = uri;
            this.source = source;
        }

        /** Laenge der Datei oder -1. */
        long length() throws IOException {
            ensureOpen();
            return length;
        }

        private void ensureOpen() throws IOException {
            if (open) return;
            // Auch nach einem Fehler beim Oeffnen muss geschlossen werden.
            open = true;
            try {
                long rest = source.open(new DataSpec(uri, position, C.LENGTH_UNSET));
                if (rest != C.LENGTH_UNSET) length = position + rest;
            } catch (IOException e) {
                close();
                throw e;
            }
        }

        @Override
        public int read(byte[] target, int size) throws IOException {
            if (length != C.LENGTH_UNSET && position >= length) return -1;
            ensureOpen();
            int n = source.read(target, 0, size);
            if (n == C.RESULT_END_OF_INPUT) return -1;
            position += n;
            return n;
        }

        @Override
        public void seek(long target) throws IOException {
            long ahead = target - position;
            if (open && ahead > 0 && ahead <= READ_OVER) {
                while (ahead > 0) {
                    int n = read(scrap, (int) Math.min(scrap.length, ahead));
                    if (n < 0) break;
                    ahead -= n;
                }
            }
            if (position != target) {
                close();
                position = target;
            }
        }

        void close() {
            if (!open) return;
            open = false;
            DataSourceUtil.closeQuietly(source);
        }
    }

    private static final class NoData implements DataSource {
        private Uri uri;

        @Override
        public void addTransferListener(TransferListener transferListener) {}

        @Override
        public long open(DataSpec dataSpec) {
            uri = dataSpec.uri;
            return 1; // bekannt, sonst haelt ExoPlayer den Titel fuer eine Live-Sendung
        }

        @Override
        public int read(byte[] buffer, int offset, int length) {
            return C.RESULT_END_OF_INPUT;
        }

        @Override
        public Uri getUri() {
            return uri;
        }

        @Override
        public void close() {
            uri = null;
        }
    }
}
