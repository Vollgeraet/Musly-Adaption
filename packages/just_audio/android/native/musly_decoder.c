/*
 * Musly-Adaption 1.32.0: Bruecke zwischen dem Player und FFmpeg.
 *
 * Gelesen wird ueber Java (MuslyDecoder.read/seek), heraus kommen fertige
 * PCM-Daten in einem festen Format je Titel. Alle Aufrufe zu einem Handle
 * kommen nacheinander vom selben Lade-Thread.
 */
#include <jni.h>
#include <string.h>

#include "libavcodec/avcodec.h"
#include "libavformat/avformat.h"
#include "libavutil/channel_layout.h"
#include "libavutil/opt.h"
#include "libswresample/swresample.h"

#define FN(name) Java_com_ryanheise_just_1audio_MuslyDecoder_##name

#define IO_BUFFER (64 * 1024)
#define MAX_RATE 192000
/* Vorlauf nach einem Sprung, damit MP3 und Opus eingeschwungen sind. */
#define PREROLL_US 200000
/* So viele kaputte Pakete am Stueck, dann gilt die Datei als unlesbar. */
#define MAX_BAD_PACKETS 200

/* Rueckgabewerte von nativeRead, siehe MuslyDecoder.java */
enum { READ_EOF = -1, READ_IO = -2, READ_ERROR = -3 };

/* Werte aus androidx.media3.common.C */
enum { ENC_16 = 2, ENC_FLOAT = 4, ENC_24 = 21, ENC_32 = 22 };

typedef struct {
    JNIEnv *env; /* nur waehrend eines Aufrufs gueltig */
    jobject self;
    jmethodID read, seek;
    jbyteArray array;
    int64_t pos, length; /* length < 0: unbekannt */
    int io_failed;

    AVIOContext *io;
    AVFormatContext *fmt;
    AVCodecContext *dec;
    SwrContext *swr;
    AVPacket *pkt;
    AVFrame *frame;
    int stream;

    /* Eingang, auf den swr gerade eingestellt ist */
    int in_rate, in_fmt;
    AVChannelLayout in_layout;

    int rate, channels, encoding, out_bytes; /* out_bytes: je Frame */
    enum AVSampleFormat out_fmt;
    AVChannelLayout out_layout;

    int64_t next_us;      /* Zeit des naechsten Frames */
    int64_t frames;       /* seit base_us ausgegebene Frames */
    int64_t base_us;
    int64_t skip_until;   /* bis hier verwerfen, sonst -1 */
    int need_time;        /* nach einem Sprung Zeit aus dem Frame nehmen */
    int draining, bad;
    int pending; /* swr haelt noch Daten, die nicht in den Puffer passten */
} Ctx;

static int io_read(void *opaque, uint8_t *buf, int size) {
    Ctx *c = opaque;
    if (size > IO_BUFFER) size = IO_BUFFER;
    jint n = (*c->env)->CallIntMethod(c->env, c->self, c->read, c->array, size);
    if ((*c->env)->ExceptionCheck(c->env)) {
        (*c->env)->ExceptionClear(c->env);
        n = -2;
    }
    if (n == -1) return AVERROR_EOF;
    if (n < 0) {
        c->io_failed = 1;
        return AVERROR_EXIT;
    }
    (*c->env)->GetByteArrayRegion(c->env, c->array, 0, n, (jbyte *)buf);
    c->pos += n;
    return n;
}

static int64_t io_seek(void *opaque, int64_t offset, int whence) {
    Ctx *c = opaque;
    if (whence & AVSEEK_SIZE) return c->length >= 0 ? c->length : AVERROR(ENOSYS);
    switch (whence & ~AVSEEK_FORCE) {
        case SEEK_SET: break;
        case SEEK_CUR: offset += c->pos; break;
        case SEEK_END:
            if (c->length < 0) return AVERROR(ENOSYS);
            offset += c->length;
            break;
        default: return AVERROR(EINVAL);
    }
    if (offset < 0) return AVERROR(EINVAL);
    if (offset != c->pos) {
        (*c->env)->CallVoidMethod(c->env, c->self, c->seek, (jlong)offset);
        if ((*c->env)->ExceptionCheck(c->env)) {
            (*c->env)->ExceptionClear(c->env);
            return AVERROR(EIO);
        }
        c->pos = offset;
    }
    return offset;
}

static void ctx_free(Ctx *c) {
    if (!c) return;
    swr_free(&c->swr);
    avcodec_free_context(&c->dec);
    avformat_close_input(&c->fmt);
    if (c->io) {
        av_freep(&c->io->buffer);
        avio_context_free(&c->io);
    }
    av_packet_free(&c->pkt);
    av_frame_free(&c->frame);
    av_channel_layout_uninit(&c->in_layout);
    av_channel_layout_uninit(&c->out_layout);
    if (c->array) (*c->env)->DeleteGlobalRef(c->env, c->array);
    if (c->self) (*c->env)->DeleteGlobalRef(c->env, c->self);
    av_free(c);
}

static int open_decoder(Ctx *c) {
    AVStream *st = c->fmt->streams[c->stream];
    const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
    if (!codec) return AVERROR_DECODER_NOT_FOUND;
    c->dec = avcodec_alloc_context3(codec);
    if (!c->dec) return AVERROR(ENOMEM);
    int r = avcodec_parameters_to_context(c->dec, st->codecpar);
    if (r < 0) return r;
    c->dec->pkt_timebase = st->time_base;
    c->dec->thread_count = 1;
    return avcodec_open2(c->dec, codec, NULL);
}

/* Legt das Ausgabeformat anhand des ersten dekodierten Frames fest. */
static int choose_output(Ctx *c) {
    const AVFrame *f = c->frame;
    enum AVSampleFormat packed = av_get_packed_sample_fmt(f->format);
    int bits = c->dec->bits_per_raw_sample;
    if (bits <= 0) bits = c->fmt->streams[c->stream]->codecpar->bits_per_raw_sample;

    switch (packed) {
        case AV_SAMPLE_FMT_U8:
        case AV_SAMPLE_FMT_S16:
            c->out_fmt = AV_SAMPLE_FMT_S16;
            c->encoding = ENC_16;
            c->out_bytes = 2;
            break;
        case AV_SAMPLE_FMT_S32:
        case AV_SAMPLE_FMT_S64:
            c->out_fmt = AV_SAMPLE_FMT_S32;
            if (bits > 0 && bits <= 24) {
                c->encoding = ENC_24;
                c->out_bytes = 3;
            } else {
                c->encoding = ENC_32;
                c->out_bytes = 4;
            }
            break;
        default:
            c->out_fmt = AV_SAMPLE_FMT_FLT;
            c->encoding = ENC_FLOAT;
            c->out_bytes = 4;
    }

    c->rate = f->sample_rate;
    /* DSD kommt als 352,8 kHz und mehr heraus, das nimmt kein AudioTrack. */
    int dsd = c->dec->codec_id == AV_CODEC_ID_DSD_LSBF || c->dec->codec_id == AV_CODEC_ID_DSD_MSBF
        || c->dec->codec_id == AV_CODEC_ID_DSD_LSBF_PLANAR
        || c->dec->codec_id == AV_CODEC_ID_DSD_MSBF_PLANAR || c->dec->codec_id == AV_CODEC_ID_DST;
    while (c->rate > (dsd ? 96000 : MAX_RATE)) c->rate /= 2;
    if (c->rate <= 0) return AVERROR_INVALIDDATA;

    int n = f->ch_layout.nb_channels;
    if (n >= 1 && n <= 8 && f->ch_layout.order == AV_CHANNEL_ORDER_NATIVE) {
        av_channel_layout_copy(&c->out_layout, &f->ch_layout);
    } else {
        av_channel_layout_default(&c->out_layout, n >= 1 && n <= 8 ? n : 2);
    }
    c->channels = c->out_layout.nb_channels;
    c->out_bytes *= c->channels;
    return 0;
}

static int setup_swr(Ctx *c) {
    const AVFrame *f = c->frame;
    if (c->swr && c->in_rate == f->sample_rate && c->in_fmt == f->format
            && !av_channel_layout_compare(&c->in_layout, &f->ch_layout)) {
        return 0;
    }
    swr_free(&c->swr);
    AVChannelLayout in = {0};
    if (f->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC) {
        av_channel_layout_default(&in, f->ch_layout.nb_channels);
    } else {
        av_channel_layout_copy(&in, &f->ch_layout);
    }
    int r = swr_alloc_set_opts2(&c->swr, &c->out_layout, c->out_fmt, c->rate, &in, f->format,
        f->sample_rate, 0, NULL);
    av_channel_layout_uninit(&in);
    if (r < 0) return r;
    if ((r = swr_init(c->swr)) < 0) return r;
    c->in_rate = f->sample_rate;
    c->in_fmt = f->format;
    return av_channel_layout_copy(&c->in_layout, &f->ch_layout);
}

/* Holt den naechsten Frame. 0 = da, AVERROR_EOF = Ende, sonst Fehler. */
static int next_frame(Ctx *c) {
    for (;;) {
        int r = avcodec_receive_frame(c->dec, c->frame);
        if (r == 0) {
            if (c->frame->nb_samples <= 0 || c->frame->sample_rate <= 0) continue;
            c->bad = 0;
            return 0;
        }
        if (r == AVERROR_EOF) return r;
        if (r != AVERROR(EAGAIN)) {
            if (++c->bad > MAX_BAD_PACKETS) return r;
            if (c->draining) return AVERROR_EOF;
        }
        for (;;) {
            r = av_read_frame(c->fmt, c->pkt);
            if (c->io_failed) return AVERROR_EXIT;
            if (r == AVERROR(EAGAIN)) continue;
            if (r < 0) {
                if (c->draining) return AVERROR_EOF;
                c->draining = 1;
                avcodec_send_packet(c->dec, NULL);
                break;
            }
            if (c->pkt->stream_index != c->stream) {
                av_packet_unref(c->pkt);
                continue;
            }
            r = avcodec_send_packet(c->dec, c->pkt);
            av_packet_unref(c->pkt);
            if (r < 0 && r != AVERROR(EAGAIN) && ++c->bad > MAX_BAD_PACKETS) return r;
            break;
        }
    }
}

static int64_t frame_time(Ctx *c) {
    AVStream *st = c->fmt->streams[c->stream];
    int64_t pts = c->frame->best_effort_timestamp;
    if (pts == AV_NOPTS_VALUE) return -1;
    if (st->start_time != AV_NOPTS_VALUE) pts -= st->start_time;
    int64_t us = av_rescale_q(pts, st->time_base, AV_TIME_BASE_Q);
    return us < 0 ? 0 : us;
}

static void set_base(Ctx *c, int64_t us) {
    c->base_us = c->next_us = us;
    c->frames = 0;
}

JNIEXPORT jlong JNICALL FN(nativeOpen)(JNIEnv *env, jobject self, jlong length) {
    av_log_set_level(AV_LOG_QUIET);
    Ctx *c = av_mallocz(sizeof(*c));
    if (!c) return 0;
    c->env = env;
    c->length = length;
    c->skip_until = -1;
    jclass cls = (*env)->GetObjectClass(env, self);
    c->read = (*env)->GetMethodID(env, cls, "read", "([BI)I");
    c->seek = (*env)->GetMethodID(env, cls, "seek", "(J)V");
    (*env)->DeleteLocalRef(env, cls);
    jbyteArray local = c->read && c->seek ? (*env)->NewByteArray(env, IO_BUFFER) : NULL;
    if (!local) goto fail;
    c->array = (*env)->NewGlobalRef(env, local);
    (*env)->DeleteLocalRef(env, local);
    c->self = (*env)->NewGlobalRef(env, self);
    c->pkt = av_packet_alloc();
    c->frame = av_frame_alloc();
    c->fmt = avformat_alloc_context();
    uint8_t *buffer = av_malloc(IO_BUFFER);
    if (!c->array || !c->self || !c->pkt || !c->frame || !c->fmt || !buffer) {
        av_free(buffer);
        goto fail;
    }
    c->io = avio_alloc_context(buffer, IO_BUFFER, 0, c, io_read, NULL, io_seek);
    if (!c->io) {
        av_free(buffer);
        goto fail;
    }
    c->fmt->pb = c->io;
    c->fmt->flags |= AVFMT_FLAG_CUSTOM_IO;
    if (avformat_open_input(&c->fmt, NULL, NULL, NULL) < 0) goto fail;
    if (avformat_find_stream_info(c->fmt, NULL) < 0) goto fail;
    c->stream = av_find_best_stream(c->fmt, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (c->stream < 0) goto fail;
    for (unsigned i = 0; i < c->fmt->nb_streams; i++) {
        if ((int)i != c->stream) c->fmt->streams[i]->discard = AVDISCARD_ALL;
    }
    if (open_decoder(c) < 0) goto fail;
    /* Einen Frame vorab, erst danach steht das Format sicher fest. */
    if (next_frame(c) < 0 || choose_output(c) < 0) goto fail;
    set_base(c, 0);
    return (jlong)(intptr_t)c;
fail:
    ctx_free(c);
    return 0;
}

/* {Abtastrate, Kanaele, Encoding, Dauer in us oder -1} */
JNIEXPORT jlongArray JNICALL FN(nativeInfo)(JNIEnv *env, jobject self, jlong handle) {
    Ctx *c = (Ctx *)(intptr_t)handle;
    AVStream *st = c->fmt->streams[c->stream];
    int64_t us = -1;
    if (st->duration != AV_NOPTS_VALUE) {
        us = av_rescale_q(st->duration, st->time_base, AV_TIME_BASE_Q);
    } else if (c->fmt->duration != AV_NOPTS_VALUE) {
        us = c->fmt->duration;
    }
    jlong v[4] = {c->rate, c->channels, c->encoding, us > 0 ? us : -1};
    jlongArray out = (*env)->NewLongArray(env, 4);
    if (out) (*env)->SetLongArrayRegion(env, out, 0, 4, v);
    return out;
}

/*
 * Schreibt PCM in den direkten Puffer. Rueckgabe: Bytes, 0 = noch nichts
 * (nochmal rufen) oder READ_*. time[0] = Zeit des ersten Frames in us.
 */
JNIEXPORT jint JNICALL FN(nativeRead)(
        JNIEnv *env, jobject self, jlong handle, jobject buffer, jlongArray time) {
    Ctx *c = (Ctx *)(intptr_t)handle;
    c->env = env;
    uint8_t *out = (*env)->GetDirectBufferAddress(env, buffer);
    jlong capacity = (*env)->GetDirectBufferCapacity(env, buffer);
    if (!out || capacity <= 0) return READ_ERROR;
    /* swr liefert bei 24 Bit erst 32 Bit, danach wird an Ort und Stelle gepackt */
    int sample = av_get_bytes_per_sample(c->out_fmt) * c->channels;
    int room = (int)(capacity / sample);
    int n = 0;

    /* Was vom letzten Frame nicht mehr in den Puffer gepasst hat, zuerst.
     * Kein NULL als Eingang: Das hiesse fuer swr "Titel zu Ende". */
    if (c->pending) {
        const uint8_t *none[AV_NUM_DATA_POINTERS] = {out};
        n = swr_convert(c->swr, &out, room, none, 0);
        if (n < 0) return READ_ERROR;
        c->pending = n == room;
    }
    if (n == 0) {
        if (!c->frame->buf[0]) {
            int r = next_frame(c);
            if (r < 0) {
                av_frame_unref(c->frame);
                if (c->io_failed) return READ_IO;
                if (r != AVERROR_EOF) return READ_ERROR;
                /* Rest aus dem Resampler */
                n = c->swr ? swr_convert(c->swr, &out, room, NULL, 0) : 0;
                if (n <= 0) return READ_EOF;
                goto have;
            }
        }
        if (c->need_time) {
            int64_t us = frame_time(c);
            if (us >= 0) set_base(c, us);
            c->need_time = 0;
        }
        if (setup_swr(c) < 0) return READ_ERROR;
        n = swr_convert(c->swr, &out, room, (const uint8_t **)c->frame->extended_data,
            c->frame->nb_samples);
        av_frame_unref(c->frame);
        if (n < 0) return READ_ERROR;
        c->pending = n == room;
        if (n == 0) return 0;
    }
have:;

    int64_t start = c->next_us;
    int first = 0;
    c->frames += n;
    c->next_us = c->base_us + av_rescale(c->frames, 1000000, c->rate);
    if (c->skip_until >= 0) {
        if (c->next_us <= c->skip_until) return 0;
        if (start < c->skip_until) {
            first = (int)av_rescale(c->skip_until - start, c->rate, 1000000);
            if (first >= n) return 0;
            start = c->skip_until;
        }
        c->skip_until = -1;
    }

    n -= first;
    if (c->encoding == ENC_24) {
        const uint8_t *s = out + (size_t)first * sample;
        uint8_t *d = out;
        for (int i = n * c->channels; i > 0; i--, s += 4, d += 3) {
            uint8_t a = s[1], b = s[2], e = s[3];
            d[0] = a;
            d[1] = b;
            d[2] = e;
        }
    } else if (first) {
        memmove(out, out + (size_t)first * sample, (size_t)n * sample);
    }
    jlong t = start;
    (*env)->SetLongArrayRegion(env, time, 0, 1, &t);
    return n * c->out_bytes;
}

/* false: geht hier nicht, der Aufrufer oeffnet neu und verwirft bis zum Ziel. */
JNIEXPORT jboolean JNICALL FN(nativeSeek)(JNIEnv *env, jobject self, jlong handle, jlong us) {
    Ctx *c = (Ctx *)(intptr_t)handle;
    c->env = env;
    c->io_failed = 0;
    c->io->error = 0;
    c->io->eof_reached = 0;
    AVStream *st = c->fmt->streams[c->stream];
    int64_t from = us > PREROLL_US ? us - PREROLL_US : 0;
    int64_t ts = av_rescale_q(from, AV_TIME_BASE_Q, st->time_base);
    if (st->start_time != AV_NOPTS_VALUE) ts += st->start_time;
    int r = avformat_seek_file(c->fmt, c->stream, INT64_MIN, ts, ts, 0);
    if (r < 0 || c->io_failed) return JNI_FALSE;
    avcodec_flush_buffers(c->dec);
    swr_free(&c->swr);
    c->pending = 0;
    av_frame_unref(c->frame);
    c->draining = c->bad = 0;
    /* Gleich pruefen, ob die Zeit dort bekannt ist. */
    r = next_frame(c);
    if (r == AVERROR_EOF) {
        set_base(c, us);
        c->need_time = 0;
        c->skip_until = -1;
        return JNI_TRUE;
    }
    if (r < 0) return JNI_FALSE;
    int64_t at = frame_time(c);
    if (at < 0 || at > us + PREROLL_US) return JNI_FALSE;
    set_base(c, at);
    c->need_time = 0;
    c->skip_until = us;
    return JNI_TRUE;
}

/* Alles vor dieser Zeit verwerfen (nach dem Neuoeffnen). */
JNIEXPORT void JNICALL FN(nativeSkipUntil)(JNIEnv *env, jobject self, jlong handle, jlong us) {
    ((Ctx *)(intptr_t)handle)->skip_until = us;
}

JNIEXPORT void JNICALL FN(nativeClose)(JNIEnv *env, jobject self, jlong handle) {
    Ctx *c = (Ctx *)(intptr_t)handle;
    c->env = env;
    ctx_free(c);
}
