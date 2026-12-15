// SPDX-License-Identifier: GPL-2.0
/*
 * DoP and DXD for usb-dac-bridge: see convert.h.
 *
 * DSD to PCM: one linear-phase FIR over the one-bit stream, decimating
 * straight to the output rate. A one-bit sample is +1 or -1, so the
 * filter's sum over each byte of the stream is one of 256 values: the
 * taps are folded into a table per byte position, and an output sample
 * is one lookup per byte of the filter. The filter is symmetric, so the
 * table for byte k from the end is the one for byte k with the byte's bits
 * reversed: only the first half is stored, and a second copy of the
 * stream, bit-reversed, feeds it. The table is 16 KB at DSD64 and 32 KB
 * at DSD128; integer sums, four at a time. On the player's Cortex-A7 at
 * 1.3 GHz: DSD64 about 9 % of a core, DSD128 about 20 %, DXD 8 %. (Built
 * without auto-vectorisation: NEON has no gather, and GCC's lane-by-lane
 * version of these lookups is slower than plain loads.)
 *
 * The filter (256 taps at DSD64, 512 at DSD128) is a Kaiser-windowed
 * sinc (beta 10) cut off at 0.34 of the output rate (60 kHz at 176.4 kHz
 * out): flat to 30 kHz (-0.01 dB), and down at least 106 dB in every band
 * that would fold back below 20 kHz. The top of DSD's shaped noise passes,
 * attenuated, as ultrasonics (-52 dB at 88.2 kHz). It matches a direct
 * double-precision convolution to -158 dB. A full
 * scale DSD stream (all ones) is PCM full scale, so the SACD reference
 * (50 % modulation) lands at -6 dBFS, with the headroom DSD peaks need.
 *
 * DXD to 176.4 / 192 kHz: a 63-tap Kaiser-windowed half-band low-pass
 * (cut off at the output's Nyquist; every other tap is zero), every other
 * output kept: flat to about 74 kHz at 352.8 kHz in, down 80 dB from
 * about 102 kHz, so only ultrasonics fold, and only into the top octave.
 */
#include "convert.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CH 2
#define DSD_BETA 10.0 /* 106 dB where it would fold below 20 kHz */
#define DXD_BETA 8.0
#define DSD_TAPS_PER_X 256 /* taps per DSD64's worth of rate */
#define DXD_TAPS 63
#define DSD_SILENCE 0x69

enum mode { M_PCM, M_DOP };

struct conv {
	int in_rate, out_rate, ratio; /* ratio: in frames per out frame */
	enum mode mode;
	int changed;
	char name[24];

	/* DoP detection */
	int lock;	  /* valid frames in a row, in PCM mode */
	int bad;	  /* invalid frames in a row, in DoP mode */
	unsigned expect; /* the next marker, 0 for either */

	/* DSD: per channel, the last nbytes of the stream, stored twice so
	 * the window is always contiguous */
	int nbytes, pos, phase, step; /* step: bytes per output sample */
	uint8_t *ring[CH], *rring[CH]; /* rring: the same, bits reversed */
	int32_t *table;		       /* [nbytes / 2][256], 2^29 = 1.0 */

	/* DXD halving: the centre tap, and the odd taps out from it */
	float dxd_c, dxd_g[DXD_TAPS / 4 + 1];
	float dxd_hist[CH][2 * (DXD_TAPS + 1)];
	int dxd_pos, dxd_phase;
};

static double bessel_i0(double x)
{
	double sum = 1, term = 1;

	for (int k = 1; k < 50; k++) {
		term *= (x / (2 * k)) * (x / (2 * k));
		sum += term;
		if (term < sum * 1e-12)
			break;
	}
	return sum;
}

/* Kaiser-windowed sinc low-pass, cutoff fc as a fraction of the sample
 * rate, normalised to a DC gain of 1 */
static void lowpass(double *h, int n, double fc, double beta)
{
	double sum = 0, m = (n - 1) / 2.0;

	for (int i = 0; i < n; i++) {
		double x = i - m;
		double s = x == 0 ? 2 * fc : sin(2 * M_PI * fc * x) / (M_PI * x);
		double r = 2.0 * i / (n - 1) - 1;
		double w = bessel_i0(beta * sqrt(1 - r * r)) / bessel_i0(beta);

		h[i] = s * w;
		sum += h[i];
	}
	for (int i = 0; i < n; i++)
		h[i] /= sum;
}

static void name_mode(struct conv *c)
{
	const char *old = c->name[0] ? c->name : NULL;
	char buf[24];

	if (c->mode == M_DOP)
		snprintf(buf, sizeof(buf), "DoP DSD%d", c->in_rate * 16 /
			 (c->in_rate % 44100 ? 48000 : 44100));
	else
		snprintf(buf, sizeof(buf), "%s", c->ratio > 1 ? "DXD" : "PCM");
	if (!old || strcmp(old, buf))
		c->changed = 1;
	strcpy(c->name, buf);
}

struct conv *conv_new(int in_rate, int out_rate)
{
	struct conv *c = calloc(1, sizeof(*c));
	double *h;
	int taps;

	if (!c)
		return NULL;
	c->in_rate = in_rate;
	c->out_rate = out_rate;
	c->ratio = in_rate / out_rate;

	/* DSD: 16 bits per DoP frame, ratio frames per output sample */
	c->step = 2 * c->ratio;
	taps = DSD_TAPS_PER_X * c->ratio;
	c->nbytes = taps / 8;
	h = malloc(sizeof(double) * (taps > DXD_TAPS ? taps : DXD_TAPS));
	c->table = malloc(sizeof(int32_t) * 256 * (c->nbytes / 2));
	for (int ch = 0; ch < CH; ch++) {
		c->ring[ch] = malloc(2 * c->nbytes);
		c->rring[ch] = malloc(2 * c->nbytes);
	}
	if (!h || !c->table || !c->ring[0] || !c->ring[1] || !c->rring[0] || !c->rring[1]) {
		free(h);
		conv_free(c);
		return NULL;
	}
	/* the DSD rate is 16 times the DoP frame rate */
	lowpass(h, taps, (out_rate * 0.34) / (in_rate * 16.0), DSD_BETA);
	for (int k = 0; k < c->nbytes / 2; k++)
		for (int b = 0; b < 256; b++) {
			double s = 0;

			for (int j = 0; j < 8; j++) /* MSB first: earliest */
				s += h[8 * k + j] * ((b >> (7 - j)) & 1 ? 1 : -1);
			c->table[k * 256 + b] = (int32_t)lrint(s * (1 << 29));
		}

	lowpass(h, DXD_TAPS, 0.25, DXD_BETA);
	c->dxd_c = h[DXD_TAPS / 2];
	for (int j = 0; j <= DXD_TAPS / 4; j++)
		c->dxd_g[j] = h[DXD_TAPS / 2 + 2 * j + 1];
	free(h);

	c->mode = M_PCM;
	name_mode(c);
	return c;
}

void conv_free(struct conv *c)
{
	if (!c)
		return;
	for (int ch = 0; ch < CH; ch++) {
		free(c->ring[ch]);
		free(c->rring[ch]);
	}
	free(c->table);
	free(c);
}

const char *conv_mode(const struct conv *c)
{
	return c->name;
}

int conv_mode_changed(struct conv *c)
{
	int r = c->changed;

	c->changed = 0;
	return r;
}

static int32_t to_s32(float v)
{
	double x = (double)v * 2147483648.0;

	if (x >= 2147483647.0)
		return INT32_MAX;
	if (x <= -2147483648.0)
		return INT32_MIN;
	return (int32_t)lrint(x);
}

static void dsd_reset(struct conv *c)
{
	for (int ch = 0; ch < CH; ch++) {
		memset(c->ring[ch], DSD_SILENCE, 2 * c->nbytes);
		memset(c->rring[ch], 0x96, 2 * c->nbytes); /* 0x69 reversed */
	}
	c->pos = c->phase = 0;
}

static void dxd_reset(struct conv *c)
{
	memset(c->dxd_hist, 0, sizeof(c->dxd_hist));
	c->dxd_pos = c->dxd_phase = 0;
}

static uint8_t bitrev(uint8_t b)
{
	b = (b & 0xF0) >> 4 | (b & 0x0F) << 4;
	b = (b & 0xCC) >> 2 | (b & 0x33) << 2;
	return (b & 0xAA) >> 1 | (b & 0x55) << 1;
}

/* One frame's two DSD bytes per channel in; an output frame when due */
static int dsd_frame(struct conv *c, const int32_t *f, int32_t *out)
{
	const int n = c->nbytes;

	for (int i = 0; i < 2; i++) {
		for (int ch = 0; ch < CH; ch++) {
			/* bits 23..16: the earlier byte, 15..8: the later */
			uint8_t b = (uint32_t)f[ch] >> (i ? 8 : 16);
			uint8_t r = bitrev(b);

			c->ring[ch][c->pos] = c->ring[ch][c->pos + n] = b;
			c->rring[ch][c->pos] = c->rring[ch][c->pos + n] = r;
		}
		if (++c->pos == n)
			c->pos = 0;
	}
	c->phase += 2;
	if (c->phase < c->step)
		return 0;
	c->phase = 0;
	for (int ch = 0; ch < CH; ch++) {
		/* oldest first; byte n-1-k of the window, bits reversed, goes
		 * through table k */
		const uint8_t *w = c->ring[ch] + c->pos;
		const uint8_t *r = c->rring[ch] + c->pos + n - 1;
		const int32_t *t = c->table;
		int32_t a0 = 0, a1 = 0, a2 = 0, a3 = 0;

		for (int k = 0; k < n / 2; k += 2, t += 512) {
			a0 += t[w[k]];
			a1 += t[r[-k]];
			a2 += t[256 + w[k + 1]];
			a3 += t[256 + r[-k - 1]];
		}
		int64_t s = ((int64_t)a0 + a1 + a2 + a3) * 4; /* 2^29 -> 2^31 */

		out[ch] = s > INT32_MAX ? INT32_MAX : s < INT32_MIN ? INT32_MIN : (int32_t)s;
	}
	return 1;
}

/* One PCM frame in; an output frame when due */
static int pcm_frame(struct conv *c, const int32_t *f, int32_t *out)
{
	if (c->ratio == 1) {
		out[0] = f[0];
		out[1] = f[1];
		return 1;
	}
	const int n = DXD_TAPS + 1; /* ring length; the window is the last 63 */

	for (int ch = 0; ch < CH; ch++) {
		float v = f[ch] / 2147483648.0f;

		c->dxd_hist[ch][c->dxd_pos] = c->dxd_hist[ch][c->dxd_pos + n] = v;
	}
	if (++c->dxd_pos == n)
		c->dxd_pos = 0;
	if (++c->dxd_phase < 2)
		return 0;
	c->dxd_phase = 0;
	for (int ch = 0; ch < CH; ch++) {
		/* the window, oldest first, without the oldest slot of the ring */
		const float *w = c->dxd_hist[ch] + c->dxd_pos + 1;
		const float *m = w + DXD_TAPS / 2;
		float s0 = c->dxd_c * m[0], s1 = 0;

		for (int j = 0; j <= DXD_TAPS / 4; j += 2) {
			s0 += c->dxd_g[j] * (m[-2 * j - 1] + m[2 * j + 1]);
			if (j + 1 <= DXD_TAPS / 4)
				s1 += c->dxd_g[j + 1] * (m[-2 * j - 3] + m[2 * j + 3]);
		}
		out[ch] = to_s32(s0 + s1);
	}
	return 1;
}

static int is_marker(unsigned m)
{
	return m == 0x05 || m == 0xFA;
}

int conv_run(struct conv *c, const int32_t *in, int n, int32_t *out)
{
	static const int32_t zero[CH];
	int o = 0;

	for (int i = 0; i < n; i++, in += CH) {
		unsigned ml = (uint32_t)in[0] >> 24, mr = (uint32_t)in[1] >> 24;
		int valid = ml == mr && is_marker(ml) && (!c->expect || ml == c->expect);

		c->expect = valid ? ml ^ 0xFF : 0;
		if (c->mode == M_PCM) {
			if (valid && ++c->lock >= DOP_LOCK) {
				c->mode = M_DOP;
				c->bad = 0;
				dsd_reset(c);
				name_mode(c);
			}
			if (!valid)
				c->lock = 0;
			/* markers in the making play as silence */
			o += pcm_frame(c, c->lock ? zero : in, out + o * CH);
			continue;
		}
		if (valid) {
			c->bad = 0;
			o += dsd_frame(c, in, out + o * CH);
			continue;
		}
		if (++c->bad < 2) {
			/* one bad frame: DSD silence in its place */
			const int32_t mute[CH] = { 0x696900, 0x696900 };

			o += dsd_frame(c, mute, out + o * CH);
			continue;
		}
		c->mode = M_PCM;
		c->lock = 0;
		dxd_reset(c);
		name_mode(c);
		o += pcm_frame(c, in, out + o * CH);
	}
	return o;
}
