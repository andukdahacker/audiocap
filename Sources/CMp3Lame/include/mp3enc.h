#ifndef MP3ENC_H
#define MP3ENC_H

// A tiny C wrapper around libmp3lame so the Swift side never touches lame.h.
// Feeds interleaved 32-bit float PCM in, writes an MP3 file out.

typedef struct mp3enc mp3enc;

// Open an MP3 file for writing. Returns NULL on failure.
//   sample_rate: e.g. 48000
//   channels:    1 or 2
//   bitrate_kbps: CBR bitrate, e.g. 192
mp3enc *mp3enc_open(const char *path, int sample_rate, int channels, int bitrate_kbps);

// Encode `nframes` frames (samples per channel) of interleaved float PCM.
// Returns 0 on success, non-zero on error.
int mp3enc_encode(mp3enc *e, const float *interleaved, int nframes);

// Flush the encoder, write the Xing/LAME info tag, close the file, free `e`.
// Returns 0 on success.
int mp3enc_close(mp3enc *e);

#endif
