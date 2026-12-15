/* SPDX-License-Identifier: GPL-2.0 */
/*
 * What the host sends, made into what the codec takes: stereo S32_LE at
 * up to 192 kHz.
 *
 *   PCM up to 192 kHz         passed through
 *   PCM at 352.8 / 384 kHz    (DXD) halved, through a low-pass filter
 *   DoP                       DSD unpacked and filtered to PCM: DSD64 at
 *                             176.4 kHz, DSD128 at 352.8 kHz, both out at
 *                             176.4 kHz (and the 48 kHz family likewise)
 *
 * DoP is found by its markers (0x05/0xFA alternating, in the top byte of
 * every sample) after DOP_LOCK frames in a row; until then those frames
 * play as silence, so the markers are never heard as PCM.
 */
#ifndef CONVERT_H
#define CONVERT_H

#include <stdint.h>

#define DOP_LOCK 32

struct conv;

/* in_rate is the host's rate; out_rate is in_rate, or half of it */
struct conv *conv_new(int in_rate, int out_rate);
void conv_free(struct conv *c);

/* n interleaved stereo frames in, the PCM frames written to out returned
 * (at most n) */
int conv_run(struct conv *c, const int32_t *in, int n, int32_t *out);

/* "PCM", "DXD", "DoP DSD64"...: what the stream is now */
const char *conv_mode(const struct conv *c);
/* true once after each change of conv_mode() */
int conv_mode_changed(struct conv *c);

#endif
