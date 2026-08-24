#include "mp3enc.h"
#include <lame/lame.h>
#include <stdio.h>
#include <stdlib.h>

struct mp3enc {
    lame_t gfp;
    FILE *fp;
    int channels;
    unsigned char *mp3buf;
    int mp3buf_size;
};

mp3enc *mp3enc_open(const char *path, int sample_rate, int channels, int bitrate_kbps) {
    if (channels < 1 || channels > 2) return NULL;

    mp3enc *e = (mp3enc *)calloc(1, sizeof(mp3enc));
    if (!e) return NULL;

    e->channels = channels;
    e->gfp = lame_init();
    if (!e->gfp) { free(e); return NULL; }

    lame_set_in_samplerate(e->gfp, sample_rate);
    lame_set_out_samplerate(e->gfp, sample_rate);
    lame_set_num_channels(e->gfp, channels);
    lame_set_mode(e->gfp, channels == 1 ? MONO : STEREO);
    lame_set_brate(e->gfp, bitrate_kbps);
    lame_set_quality(e->gfp, 2); // 2 = high quality, reasonable speed

    if (lame_init_params(e->gfp) < 0) {
        lame_close(e->gfp);
        free(e);
        return NULL;
    }

    e->fp = fopen(path, "wb");
    if (!e->fp) {
        lame_close(e->gfp);
        free(e);
        return NULL;
    }

    // Worst-case output size for a chunk is 1.25 * samples + 7200 bytes; size
    // the reusable scratch buffer for a generously large chunk.
    e->mp3buf_size = (int)(1.25 * 65536) + 7200;
    e->mp3buf = (unsigned char *)malloc(e->mp3buf_size);
    if (!e->mp3buf) {
        fclose(e->fp);
        lame_close(e->gfp);
        free(e);
        return NULL;
    }

    return e;
}

int mp3enc_encode(mp3enc *e, const float *interleaved, int nframes) {
    if (!e || nframes <= 0) return 0;

    // LAME's IEEE-float API wants samples already scaled to +/-1.0 full scale,
    // which is exactly what Core Audio hands us — so pass through, no scaling.
    int needed = (int)(1.25 * nframes) + 7200;
    if (needed > e->mp3buf_size) {
        unsigned char *bigger = (unsigned char *)realloc(e->mp3buf, needed);
        if (!bigger) return 1;
        e->mp3buf = bigger;
        e->mp3buf_size = needed;
    }

    int bytes;
    if (e->channels == 1) {
        // Mono: LAME reads the left channel; pass the same buffer for both.
        bytes = lame_encode_buffer_ieee_float(e->gfp, interleaved, interleaved,
                                              nframes, e->mp3buf, e->mp3buf_size);
    } else {
        bytes = lame_encode_buffer_interleaved_ieee_float(e->gfp, interleaved,
                                                          nframes, e->mp3buf, e->mp3buf_size);
    }
    if (bytes < 0) return 1;
    if (bytes > 0) {
        if (fwrite(e->mp3buf, 1, (size_t)bytes, e->fp) != (size_t)bytes) return 1;
    }
    return 0;
}

int mp3enc_close(mp3enc *e) {
    if (!e) return 0;
    int rc = 0;

    int bytes = lame_encode_flush(e->gfp, e->mp3buf, e->mp3buf_size);
    if (bytes > 0) {
        if (fwrite(e->mp3buf, 1, (size_t)bytes, e->fp) != (size_t)bytes) rc = 1;
    }

    // Rewrite the Xing/LAME header now that the stream is complete so players
    // can seek and report an accurate duration.
    fflush(e->fp);
    lame_mp3_tags_fid(e->gfp, e->fp);

    if (fclose(e->fp) != 0) rc = 1;
    lame_close(e->gfp);
    free(e->mp3buf);
    free(e);
    return rc;
}
