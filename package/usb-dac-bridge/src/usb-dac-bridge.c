// SPDX-License-Identifier: GPL-2.0
/*
 * usb-dac-bridge: the audio path of usbmode's USB DAC.
 *
 * The UAC2 gadget (f_uac2) shows what the host plays as an ALSA capture
 * device; this copies it to the codec with a small buffer, and keeps that
 * buffer at its target by steering the host's clock through the gadget's
 * feedback endpoint (c_sync=async):
 *
 *   host --USB--> UAC2Gadget capture --> here --> hw:0,0 (CXD3778GF)
 *
 * The codec runs on its own crystal, so the host and the codec never agree
 * exactly on the rate. The fill of the codec's buffer says by how much:
 * it grows when the host sends faster than the codec plays. A PI loop on
 * that fill sets "Capture Pitch 1000000", the rate the feedback endpoint
 * reports to the host, in parts per million. Without feedback (adaptive
 * gadget, or a host that ignores it) the buffer still runs over or under
 * now and then; the bridge then drops or pads to get back to its target.
 *
 * The host picks the rate; the gadget's "Capture Rate" control holds it
 * (0 while the host is not streaming) and announces every change, so the
 * bridge sleeps on control events between streams and keeps the codec free
 * for the player meanwhile.
 *
 * Status: /run/usb-dac.status, rewritten once a second while streaming.
 */

#include <alsa/asoundlib.h>
#include <errno.h>
#include <getopt.h>
#include <math.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "convert.h"

#define CHANNELS 2
#define CHUNK 4096 /* frames per read, more than any period here */

static const char *gadget_card = "UAC2Gadget";
static const char *out_dev = "hw:0,0";
static const char *status_path = "/run/usb-dac.status";
static double target_ms = 10.0; /* the codec buffer's fill: the latency */
static bool use_pitch = true;
static bool verbose;
static bool to_kmsg = true;
static int rt_prio = 60;

static volatile sig_atomic_t quit;

static void on_signal(int sig)
{
	(void)sig;
	quit = 1;
}

static void logmsg(const char *fmt, ...)
{
	char buf[256];
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	fprintf(stderr, "usb-dac: %s\n", buf);
	if (to_kmsg) {
		FILE *k = fopen("/dev/kmsg", "w");

		if (k) {
			fprintf(k, "usb-dac: %s\n", buf);
			fclose(k);
		}
	}
}

static double now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

/* --- the gadget's controls -------------------------------------------- */

static snd_ctl_t *ctl;
static snd_ctl_elem_value_t *rate_val, *pitch_val;
static bool have_pitch;

static int ctl_open(void)
{
	char name[64];
	snd_ctl_elem_id_t *id;
	snd_ctl_elem_info_t *info;
	int err;

	snprintf(name, sizeof(name), "hw:%s", gadget_card);
	err = snd_ctl_open(&ctl, name, SND_CTL_NONBLOCK);
	if (err < 0)
		return err;
	err = snd_ctl_subscribe_events(ctl, 1);
	if (err < 0)
		return err;

	snd_ctl_elem_id_alloca(&id);
	snd_ctl_elem_info_alloca(&info);

	snd_ctl_elem_value_malloc(&rate_val);
	snd_ctl_elem_id_set_interface(id, SND_CTL_ELEM_IFACE_PCM);
	snd_ctl_elem_id_set_name(id, "Capture Rate");
	snd_ctl_elem_value_set_id(rate_val, id);

	snd_ctl_elem_value_malloc(&pitch_val);
	snd_ctl_elem_id_set_name(id, "Capture Pitch 1000000");
	snd_ctl_elem_info_set_id(info, id);
	have_pitch = snd_ctl_elem_info(ctl, info) == 0;
	snd_ctl_elem_value_set_id(pitch_val, id);
	if (!have_pitch)
		logmsg("no Capture Pitch control (adaptive gadget): no clock steering");
	return 0;
}

static int host_rate(void)
{
	if (snd_ctl_elem_read(ctl, rate_val) < 0)
		return 0;
	return snd_ctl_elem_value_get_integer(rate_val, 0);
}

static void set_pitch(long ppm)
{
	if (!have_pitch || !use_pitch)
		return;
	snd_ctl_elem_value_set_integer(pitch_val, 0, 1000000 + ppm);
	snd_ctl_elem_write(ctl, pitch_val);
}

/* Drain pending control events; true if there were any */
static bool ctl_events(void)
{
	snd_ctl_event_t *ev;
	bool any = false;

	snd_ctl_event_alloca(&ev);
	while (snd_ctl_read(ctl, ev) > 0)
		any = true;
	return any;
}

/* --- PCM setup ---------------------------------------------------------- */

static int set_params(snd_pcm_t *pcm, snd_pcm_format_t fmt, unsigned int rate,
		      unsigned int period_us, unsigned int buffer_us,
		      snd_pcm_uframes_t *period, snd_pcm_uframes_t *buffer)
{
	snd_pcm_hw_params_t *hw;
	snd_pcm_sw_params_t *sw;
	unsigned int r = rate;
	int err, dir = 0;

	snd_pcm_hw_params_alloca(&hw);
	snd_pcm_hw_params_any(pcm, hw);
	if ((err = snd_pcm_hw_params_set_access(pcm, hw, SND_PCM_ACCESS_RW_INTERLEAVED)) < 0 ||
	    (err = snd_pcm_hw_params_set_format(pcm, hw, fmt)) < 0 ||
	    (err = snd_pcm_hw_params_set_channels(pcm, hw, CHANNELS)) < 0 ||
	    (err = snd_pcm_hw_params_set_rate_near(pcm, hw, &r, &dir)) < 0)
		return err;
	if (r != rate)
		return -EINVAL;
	snd_pcm_hw_params_set_period_time_near(pcm, hw, &period_us, &dir);
	snd_pcm_hw_params_set_buffer_time_near(pcm, hw, &buffer_us, &dir);
	if ((err = snd_pcm_hw_params(pcm, hw)) < 0)
		return err;
	snd_pcm_hw_params_get_period_size(hw, period, &dir);
	snd_pcm_hw_params_get_buffer_size(hw, buffer);

	snd_pcm_sw_params_alloca(&sw);
	snd_pcm_sw_params_current(pcm, sw);
	snd_pcm_sw_params_set_avail_min(pcm, sw, *period);
	/* both are started here, by hand */
	snd_pcm_sw_params_set_start_threshold(pcm, sw, *buffer * 2);
	return snd_pcm_sw_params(pcm, sw);
}

/* --- one stream, from the host starting to the host stopping ------------ */

struct stats {
	double fill_ms; /* filtered */
	long ppm;
	unsigned long under, over, cap_xruns;
	unsigned long long frames;
	double in_hz; /* what the host delivered over the last second */
	const char *mode; /* PCM, DXD, DoP DSD64... */
};

static void write_status(const char *state, int rate, const char *fmt,
			 const struct stats *st, double secs)
{
	FILE *f = fopen(status_path, "w");

	if (!f)
		return;
	fprintf(f, "state=%s\nrate=%d\nformat=%s\nmode=%s\ntarget_ms=%.1f\nfill_ms=%.2f\n"
		   "pitch_ppm=%ld\nunderruns=%lu\noverruns=%lu\ncapture_xruns=%lu\n"
		   "input_hz=%.0f\nseconds=%.0f\n",
		state, rate, fmt ? fmt : "-", st && st->mode ? st->mode : "-", target_ms, st ? st->fill_ms : 0,
		st ? st->ppm : 0, st ? st->under : 0, st ? st->over : 0,
		st ? st->cap_xruns : 0, st ? st->in_hz : 0, secs);
	fclose(f);
}

/* Widen the gadget's samples to the codec's S32_LE in place (buf is sized
 * for S32) */
static void widen(void *buf, snd_pcm_format_t fmt, snd_pcm_uframes_t frames)
{
	size_t n = frames * CHANNELS;
	int32_t *d = buf;

	if (fmt == SND_PCM_FORMAT_S16_LE) {
		const int16_t *s = buf;

		while (n--)
			d[n] = (int32_t)((uint32_t)(uint16_t)s[n] << 16);
	} else if (fmt == SND_PCM_FORMAT_S24_3LE) {
		const uint8_t *s = buf;

		while (n--)
			d[n] = (int32_t)((uint32_t)s[3 * n] << 8 |
					 (uint32_t)s[3 * n + 1] << 16 |
					 (uint32_t)s[3 * n + 2] << 24);
	}
}

static int stream(int rate)
{
	static const snd_pcm_format_t fmts[] = {
		SND_PCM_FORMAT_S32_LE, SND_PCM_FORMAT_S24_3LE, SND_PCM_FORMAT_S16_LE
	};
	snd_pcm_t *cap = NULL, *out = NULL;
	snd_pcm_format_t cfmt = SND_PCM_FORMAT_UNKNOWN;
	snd_pcm_uframes_t cper, cbuf, oper, obuf;
	snd_pcm_hw_params_t *hw;
	char name[64];
	int32_t *buf = NULL, *pcm = NULL;
	struct conv *conv = NULL;
	/* the codec stops at 192 kHz: DXD and DoP DSD128 come out at half */
	int orate = rate > 192000 ? rate / 2 : rate;
	struct stats st = { 0 };
	struct pollfd pfd[8];
	int ncap, err, i;
	double target, t0, t_ctl, t_stat, integ = 0;
	long fill_sum = 0, fill_n = 0, in_frames = 0;
	bool started = false;

	snprintf(name, sizeof(name), "hw:%s", gadget_card);
	err = snd_pcm_open(&cap, name, SND_PCM_STREAM_CAPTURE, SND_PCM_NONBLOCK);
	if (err < 0) {
		logmsg("open %s: %s", name, snd_strerror(err));
		return err;
	}
	snd_pcm_hw_params_alloca(&hw);
	snd_pcm_hw_params_any(cap, hw);
	for (i = 0; i < 3; i++)
		if (snd_pcm_hw_params_test_format(cap, hw, fmts[i]) == 0) {
			cfmt = fmts[i];
			break;
		}
	err = set_params(cap, cfmt, rate, 1000, 40000, &cper, &cbuf);
	if (err < 0) {
		logmsg("capture %d Hz: %s", rate, snd_strerror(err));
		goto out;
	}

	err = snd_pcm_open(&out, out_dev, SND_PCM_STREAM_PLAYBACK, SND_PCM_NONBLOCK);
	if (err < 0) {
		/* the player has it: try again on the next event or timeout */
		logmsg("open %s: %s", out_dev, snd_strerror(err));
		goto out;
	}
	err = set_params(out, SND_PCM_FORMAT_S32_LE, orate, 2000,
			 (unsigned int)(target_ms * 4000), &oper, &obuf);
	if (err < 0) {
		logmsg("codec %d Hz: %s", orate, snd_strerror(err));
		goto out;
	}
	target = target_ms * orate / 1000.0;
	if (target > obuf - 2 * oper)
		target = obuf - 2 * oper;

	logmsg("host streams %d Hz %s; codec %d Hz, period %lu, buffer %lu, target %.0f frames (%.1f ms)",
	       rate, snd_pcm_format_name(cfmt), orate, oper, obuf, target, target * 1000.0 / orate);

	buf = malloc(CHUNK * CHANNELS * sizeof(int32_t));
	pcm = malloc(CHUNK * CHANNELS * sizeof(int32_t));
	conv = conv_new(rate, orate);
	if (!buf || !pcm || !conv) {
		err = -ENOMEM;
		goto out;
	}

	set_pitch(0);
	snd_pcm_start(cap);
	ncap = snd_pcm_poll_descriptors(cap, pfd, 7);
	snd_ctl_poll_descriptors(ctl, &pfd[ncap], 1);
	t0 = t_ctl = t_stat = now();

	while (!quit) {
		snd_pcm_sframes_t n, w, delay;

		if (poll(pfd, ncap + 1, 200) < 0 && errno != EINTR)
			break;
		if (pfd[ncap].revents && ctl_events() && host_rate() != rate)
			break; /* stopped, or a new rate */

		n = snd_pcm_readi(cap, buf, CHUNK);
		if (n == -EAGAIN)
			continue;
		if (n < 0) {
			st.cap_xruns++;
			if (verbose)
				logmsg("capture: %s", snd_strerror(n));
			if (snd_pcm_recover(cap, n, 1) < 0)
				break;
			snd_pcm_start(cap);
			continue;
		}
		widen(buf, cfmt, n);
		in_frames += n;
		st.frames += n;
		n = conv_run(conv, buf, n, pcm);
		st.mode = conv_mode(conv);
		if (conv_mode_changed(conv))
			logmsg("%d Hz from the host is %s", rate, st.mode);
		if (!n)
			continue; /* half a frame of DXD or DSD128 */

		if (!started) {
			/* the first packet: start the codec with the target in it */
			err = snd_pcm_prepare(out);
			if (err < 0) {
				/* reopened from scratch, after a pause */
				logmsg("codec prepare: %s", snd_strerror(err));
				break;
			}
			snd_pcm_uframes_t pad = (snd_pcm_uframes_t)target;
			int32_t *z = calloc(pad * CHANNELS, sizeof(int32_t));

			if (z) {
				snd_pcm_writei(out, z, pad);
				free(z);
			}
			snd_pcm_start(out);
			started = true;
		}

		w = snd_pcm_writei(out, pcm, n);
		if (w == -EPIPE) {
			/* underrun: start over with the target filled */
			st.under++;
			if (verbose && st.under <= 5)
				logmsg("codec underrun %lu at %.3f s, %ld frames in",
				       st.under, now() - t0, (long)n);
			started = false;
			integ = 0;
		} else if (w >= 0 && w < n) {
			st.over++; /* no room: the rest is dropped */
		}

		if (started && snd_pcm_delay(out, &delay) == 0) {
			fill_sum += delay;
			fill_n++;
			/* far over: drop back to the target (no feedback, or a
			 * host that ignores it) */
			if (delay > target + (obuf - target) * 3 / 4) {
				snd_pcm_rewind(out, delay - (snd_pcm_sframes_t)target);
				st.over++;
			}
		}

		double t = now();

		if (t - t_ctl >= 0.1 && fill_n) {
			/* PI on the fill: too full means the host sends faster
			 * than the codec plays, so ask it for less */
			double fill = (double)fill_sum / fill_n, dt = t - t_ctl;
			double err_s = (fill - target) / orate; /* seconds of error */
			double p = -err_s / 2.0 * 1e6; /* gone in about 2 s */

			integ += p * dt / 20.0;
			if (integ > 1000)
				integ = 1000;
			if (integ < -1000)
				integ = -1000;
			long ppm = lround(p + integ);

			if (ppm > 2000)
				ppm = 2000;
			if (ppm < -2000)
				ppm = -2000;
			if (ppm != st.ppm)
				set_pitch(ppm);
			st.ppm = ppm;
			st.fill_ms = st.fill_ms ? st.fill_ms * 0.8 + fill * 200.0 / orate
						: fill * 1000.0 / orate;
			fill_sum = fill_n = 0;
			t_ctl = t;
		}
		if (t - t_stat >= 1.0) {
			st.in_hz = in_frames / (t - t_stat);
			in_frames = 0;
			write_status("streaming", rate, snd_pcm_format_name(cfmt), &st, t - t0);
			if (verbose)
				logmsg("in %.0f Hz, fill %.2f ms, pitch %+ld ppm, under %lu over %lu",
				       st.in_hz, st.fill_ms, st.ppm, st.under, st.over);
			t_stat = t;
		}
	}
	logmsg("stream ended after %.0f s: pitch %+ld ppm, %lu underruns, %lu overruns, %lu capture xruns",
	       now() - t0, st.ppm, st.under, st.over, st.cap_xruns);
	if (err > 0 || quit)
		err = 0;
out:
	set_pitch(0);
	conv_free(conv);
	free(pcm);
	free(buf);
	if (out)
		snd_pcm_close(out);
	if (cap)
		snd_pcm_close(cap);
	write_status("idle", 0, NULL, NULL, 0);
	return err;
}

static void usage(void)
{
	fprintf(stderr,
		"usage: usb-dac-bridge [-c CARD] [-D PCM] [-t MS] [-p PRIO] [-n] [-v] [-q]\n"
		"  -c CARD  the gadget's card (UAC2Gadget)\n"
		"  -D PCM   the codec (hw:0,0)\n"
		"  -t MS    codec buffer fill to hold: the latency (10)\n"
		"  -p PRIO  SCHED_FIFO priority, 0 for none (60)\n"
		"  -n       no clock steering (leave the pitch at 1000000)\n"
		"  -v       log the fill and pitch once a second\n"
		"  -q       log to stderr only, not /dev/kmsg\n");
}

int main(int argc, char **argv)
{
	int opt;

	while ((opt = getopt(argc, argv, "c:D:t:p:nvqh")) != -1) {
		switch (opt) {
		case 'c': gadget_card = optarg; break;
		case 'D': out_dev = optarg; break;
		case 't': target_ms = atof(optarg); break;
		case 'p': rt_prio = atoi(optarg); break;
		case 'n': use_pitch = false; break;
		case 'v': verbose = true; break;
		case 'q': to_kmsg = false; break;
		default: usage(); return opt == 'h' ? 0 : 1;
		}
	}
	if (target_ms < 2 || target_ms > 200) {
		usage();
		return 1;
	}

	/* ahead of the player's UI and anything else busy: a late write is
	 * an underrun, a click */
	struct sched_param sp = { .sched_priority = rt_prio };

	if (rt_prio > 0 && sched_setscheduler(0, SCHED_FIFO, &sp) < 0)
		logmsg("SCHED_FIFO %d: %s", rt_prio, strerror(errno));

	signal(SIGTERM, on_signal);
	signal(SIGINT, on_signal);

	/* the gadget's card appears when usbmode binds it */
	for (int i = 0; ctl_open() < 0; i++) {
		if (quit || i == 50) {
			logmsg("no card %s", gadget_card);
			return 1;
		}
		usleep(100000);
	}
	write_status("idle", 0, NULL, NULL, 0);

	while (!quit) {
		int rate = host_rate();

		if (rate > 0) {
			if (stream(rate) < 0 && !quit)
				sleep(1); /* codec busy or refused: no busy loop */
			continue;
		}
		struct pollfd p;

		snd_ctl_poll_descriptors(ctl, &p, 1);
		if (poll(&p, 1, 1000) > 0)
			ctl_events();
	}
	unlink(status_path);
	snd_ctl_close(ctl);
	return 0;
}
