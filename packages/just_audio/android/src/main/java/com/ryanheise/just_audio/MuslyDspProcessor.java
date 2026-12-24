package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;

/**
 * Musly-Adaption 1.26.0: letzter Schritt vor dem DAC. Bringt den Ton in das Format des DACs und
 * rechnet Equalizer, Balance und App-Lautstaerke ein. Ist nichts davon aktiv, werden die Samples nur
 * umgepackt und bleiben Bit fuer Bit gleich.
 */
public final class MuslyDspProcessor extends BaseAudioProcessor {
    private static final double FULL = 2147483648.0; // 2^31

    private final Eq eq = new Eq();
    private int outputEncoding = C.ENCODING_PCM_16BIT;
    private volatile float playerVolume = 1;

    // Aktuelle Verstaerkung je Seite, gleitet zum Zielwert (kein Knacken beim Verstellen).
    private double gainL = Double.NaN, gainR = Double.NaN;
    private double limiterEnvelope;

    public void setOutputEncoding(int encoding) {
        outputEncoding = encoding;
    }

    public void setPlayerVolume(float volume) {
        playerVolume = volume;
    }

    @Override
    protected AudioFormat onConfigure(AudioFormat in) throws UnhandledAudioFormatException {
        boolean known = in.encoding == C.ENCODING_PCM_16BIT || in.encoding == C.ENCODING_PCM_24BIT
            || in.encoding == C.ENCODING_PCM_32BIT || in.encoding == C.ENCODING_PCM_FLOAT;
        if (!known || in.channelCount < 1 || in.channelCount > 2) {
            throw new UnhandledAudioFormatException(in);
        }
        return new AudioFormat(in.sampleRate, 2, outputEncoding);
    }

    @Override
    public void queueInput(ByteBuffer in) {
        int frames = in.remaining() / inputAudioFormat.bytesPerFrame;
        if (frames == 0) return;
        ByteBuffer out = replaceOutputBuffer(frames * outputAudioFormat.bytesPerFrame);

        MuslyOutput.Dsp dsp = MuslyOutput.dsp();
        double volume = MuslyOutput.appVolume(playerVolume);
        double targetL = volume * dsp.left;
        double targetR = volume * dsp.right;
        if (Double.isNaN(gainL)) {
            gainL = targetL;
            gainR = targetR;
        }
        boolean eqOn = eq.prepare(dsp, inputAudioFormat.sampleRate);
        boolean untouched = !eqOn && gainL == 1 && gainR == 1 && targetL == 1 && targetR == 1;

        int inEnc = inputAudioFormat.encoding;
        int outEnc = outputAudioFormat.encoding;
        boolean mono = inputAudioFormat.channelCount == 1;
        if (untouched) {
            for (int i = 0; i < frames; i++) {
                int l = readInt(in, inEnc);
                int r = mono ? l : readInt(in, inEnc);
                write(out, l, outEnc);
                write(out, r, outEnc);
            }
        } else {
            double step = 1 - Math.exp(-1 / (0.005 * inputAudioFormat.sampleRate));
            double release = Math.exp(-1 / (0.06 * inputAudioFormat.sampleRate));
            // Der Begrenzer greift vor der Lautstaerke, sonst haenge er von ihr ab.
            boolean limiter = dsp.limiter && volume > 0;
            double ceiling = 0.98 * volume;
            for (int i = 0; i < frames; i++) {
                gainL = glide(gainL, targetL, step);
                gainR = glide(gainR, targetR, step);
                double l = readInt(in, inEnc) / FULL;
                double r = mono ? l : readInt(in, inEnc) / FULL;
                l *= gainL;
                r *= gainR;
                if (eqOn) {
                    l = eq.process(l, 0);
                    r = eq.process(r, 1);
                }
                if (limiter) {
                    limiterEnvelope =
                        Math.max(Math.max(Math.abs(l), Math.abs(r)), limiterEnvelope * release);
                    if (limiterEnvelope > ceiling) {
                        double g = ceiling / limiterEnvelope;
                        l *= g;
                        r *= g;
                    }
                }
                write(out, toInt(l), outEnc);
                write(out, toInt(r), outEnc);
            }
        }
        out.flip();
    }

    private static double glide(double value, double target, double step) {
        double next = value + (target - value) * step;
        return Math.abs(target - next) < 1e-7 ? target : next;
    }

    /** Liest ein Sample linksbuendig als 32-Bit-Zahl. */
    private static int readInt(ByteBuffer in, int encoding) {
        switch (encoding) {
            case C.ENCODING_PCM_16BIT:
                return in.getShort() << 16;
            case C.ENCODING_PCM_24BIT:
                int low = in.get() & 0xFF;
                int mid = in.get() & 0xFF;
                return (in.get() << 24) | (mid << 16) | (low << 8);
            case C.ENCODING_PCM_32BIT:
                return in.getInt();
            default:
                return toInt(in.getFloat());
        }
    }

    private static int toInt(double v) {
        double x = Math.rint(v * FULL);
        return x >= Integer.MAX_VALUE ? Integer.MAX_VALUE : x <= -FULL ? Integer.MIN_VALUE : (int) x;
    }

    /** Schreibt mit Rundung; passt der Wert schon in die Zieltiefe, bleibt er exakt gleich. */
    private static void write(ByteBuffer out, int v, int encoding) {
        switch (encoding) {
            case C.ENCODING_PCM_32BIT:
                out.putInt(v);
                break;
            case C.ENCODING_PCM_24BIT:
                int r = (int) Math.min(((long) v + 0x80) >> 8, 0x7FFFFF);
                out.put((byte) r).put((byte) (r >> 8)).put((byte) (r >> 16));
                break;
            default:
                out.putShort((short) Math.min(((long) v + 0x8000) >> 16, 0x7FFF));
        }
    }

    @Override
    protected void onReset() {
        gainL = gainR = Double.NaN;
        limiterEnvelope = 0;
        eq.clear();
    }

    /**
     * Grafischer Equalizer im Terzabstand: Glockenfilter, am unteren und oberen Ende je ein
     * Kuhschwanzfilter. Benachbarte Filter ueberlappen sich; ihre Verstaerkungen werden deshalb so
     * geloest, dass die Summe die Kurve trifft.
     */
    static final class Eq {
        private static final int N = 31;
        private static final double Q = 1.9;

        private MuslyOutput.Dsp current;
        private int sampleRate;
        private int bands;
        private boolean active;
        private final double[] freq = new double[N];
        private final double[] b0 = new double[N], b1 = new double[N], b2 = new double[N];
        private final double[] a1 = new double[N], a2 = new double[N];
        private final double[][] z1 = new double[2][N], z2 = new double[2][N];

        boolean prepare(MuslyOutput.Dsp dsp, int rate) {
            if (dsp == current && rate == sampleRate) return active;
            if (rate != sampleRate) clear();
            current = dsp;
            sampleRate = rate;
            bands = 0;
            for (int i = 0; i < N; i++) {
                double f = 1000 * Math.pow(2, (i - 17) / 3.0); // 20 Hz .. 20 kHz
                if (f < rate * 0.4) freq[bands++] = f;
            }
            double[] target = new double[bands];
            double max = 0;
            for (int i = 0; i < bands; i++) {
                target[i] = dsp.active ? dsp.gainDbAt(freq[i]) : 0;
                max = Math.max(max, Math.abs(target[i]));
            }
            active = max > 0.01;
            if (active) design(target);
            return active;
        }

        private void design(double[] target) {
            // Wirkung eines 1-dB-Filters auf alle Mitten, dann Gleichungssystem loesen und zweimal
            // nachbessern, weil die Filter nicht ganz linear mit dem Pegel gehen.
            double[][] effect = new double[bands][bands];
            for (int j = 0; j < bands; j++) {
                setBand(j, 1);
                for (int i = 0; i < bands; i++) effect[i][j] = responseDb(j, freq[i]);
            }
            double[] gain = new double[bands];
            double[] missing = target.clone();
            for (int round = 0; round < 4; round++) {
                double[] delta = solve(effect, missing);
                for (int j = 0; j < bands; j++) {
                    gain[j] = Math.max(-30, Math.min(30, gain[j] + delta[j]));
                    setBand(j, gain[j]);
                }
                for (int i = 0; i < bands; i++) missing[i] = target[i] - totalDb(freq[i]);
            }
        }

        private void setBand(int i, double db) {
            if (i == 0 || i == bands - 1) {
                setShelf(i, db, i > 0);
                return;
            }
            double a = Math.pow(10, db / 40);
            double w = 2 * Math.PI * freq[i] / sampleRate;
            double alpha = Math.sin(w) / (2 * Q);
            double norm = 1 / (1 + alpha / a);
            b0[i] = (1 + alpha * a) * norm;
            b1[i] = a1[i] = -2 * Math.cos(w) * norm;
            b2[i] = (1 - alpha * a) * norm;
            a2[i] = (1 - alpha / a) * norm;
        }

        /** Kuhschwanzfilter zwischen dem aeussersten und dem naechsten Band. */
        private void setShelf(int i, double db, boolean high) {
            double f = Math.sqrt(freq[i] * freq[high ? i - 1 : i + 1]);
            double a = Math.pow(10, db / 40);
            double w = 2 * Math.PI * f / sampleRate;
            // Das Vorzeichen spiegelt den Tiefen- zum Hoehenfilter.
            double c = high ? -Math.cos(w) : Math.cos(w);
            double k = Math.sqrt(a) * Math.sin(w);
            double norm = 1 / ((a + 1) + (a - 1) * c + k);
            double sign = high ? -1 : 1;
            b0[i] = a * ((a + 1) - (a - 1) * c + k) * norm;
            b1[i] = sign * 2 * a * ((a - 1) - (a + 1) * c) * norm;
            b2[i] = a * ((a + 1) - (a - 1) * c - k) * norm;
            a1[i] = sign * -2 * ((a - 1) + (a + 1) * c) * norm;
            a2[i] = ((a + 1) + (a - 1) * c - k) * norm;
        }

        private double responseDb(int i, double f) {
            double w = 2 * Math.PI * f / sampleRate;
            double c1 = Math.cos(w), s1 = Math.sin(w), c2 = Math.cos(2 * w), s2 = Math.sin(2 * w);
            double nr = b0[i] + b1[i] * c1 + b2[i] * c2, ni = b1[i] * s1 + b2[i] * s2;
            double dr = 1 + a1[i] * c1 + a2[i] * c2, di = a1[i] * s1 + a2[i] * s2;
            return 10 * Math.log10((nr * nr + ni * ni) / (dr * dr + di * di));
        }

        double totalDb(double f) {
            double sum = 0;
            for (int i = 0; i < bands; i++) sum += responseDb(i, f);
            return sum;
        }

        private static double[] solve(double[][] matrix, double[] rhs) {
            int n = rhs.length;
            double[][] m = new double[n][];
            for (int i = 0; i < n; i++) m[i] = matrix[i].clone();
            double[] x = rhs.clone();
            for (int c = 0; c < n; c++) {
                int p = c;
                for (int r = c + 1; r < n; r++) if (Math.abs(m[r][c]) > Math.abs(m[p][c])) p = r;
                double[] row = m[c];
                m[c] = m[p];
                m[p] = row;
                double v = x[c];
                x[c] = x[p];
                x[p] = v;
                for (int r = c + 1; r < n; r++) {
                    double k = m[r][c] / m[c][c];
                    if (k == 0) continue;
                    for (int j = c; j < n; j++) m[r][j] -= k * m[c][j];
                    x[r] -= k * x[c];
                }
            }
            for (int r = n - 1; r >= 0; r--) {
                for (int j = r + 1; j < n; j++) x[r] -= m[r][j] * x[j];
                x[r] /= m[r][r];
            }
            return x;
        }

        double process(double x, int channel) {
            double[] s1 = z1[channel], s2 = z2[channel];
            for (int i = 0; i < bands; i++) {
                double y = b0[i] * x + s1[i];
                s1[i] = b1[i] * x - a1[i] * y + s2[i];
                s2[i] = b2[i] * x - a2[i] * y;
                x = y;
            }
            return x;
        }

        void clear() {
            for (int c = 0; c < 2; c++) {
                java.util.Arrays.fill(z1[c], 0);
                java.util.Arrays.fill(z2[c], 0);
            }
        }
    }
}
