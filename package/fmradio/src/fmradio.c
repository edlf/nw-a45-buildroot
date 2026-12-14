/*
 * fmradio: tune the V4L2 radio and keep it on while running.
 *   fmradio 98.5        tune to 98.5 MHz
 *   fmradio seek [down] seek to the next station
 *   fmradio scan        list the stations found by seeking up the band
 * Prints the frequency and signal level; stays open (the radio turns off
 * when the device is closed) until killed, except for scan.
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/videodev2.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int fd;
static double unit = 62.5;	/* Hz per frequency unit (TUNER_CAP_LOW) */

static double get_mhz(void)
{
	struct v4l2_frequency f = { .tuner = 0 };

	if (ioctl(fd, VIDIOC_G_FREQUENCY, &f) < 0)
		return -1;
	return f.frequency * unit / 1e6;
}

static void report(void)
{
	struct v4l2_tuner t = { .index = 0 };

	ioctl(fd, VIDIOC_G_TUNER, &t);
	printf("%.2f MHz signal %d/65535 %s\n", get_mhz(), t.signal,
	       t.rxsubchans & V4L2_TUNER_SUB_STEREO ? "stereo" : "mono");
	fflush(stdout);
}

static int seek(int up)
{
	struct v4l2_hw_freq_seek s = {
		.tuner = 0, .type = V4L2_TUNER_RADIO,
		.seek_upward = up, .wrap_around = 0,
	};

	return ioctl(fd, VIDIOC_S_HW_FREQ_SEEK, &s);
}

int main(int argc, char **argv)
{
	struct v4l2_tuner t = { .index = 0 };

	if (argc < 2) {
		fprintf(stderr, "usage: fmradio MHz | seek [down] | scan\n");
		return 2;
	}
	fd = open("/dev/radio0", O_RDONLY);
	if (fd < 0) {
		perror("/dev/radio0");
		return 1;
	}
	if (ioctl(fd, VIDIOC_G_TUNER, &t) == 0) {
		if (!(t.capability & V4L2_TUNER_CAP_LOW))
			unit = 62500;
		printf("band %.2f-%.2f MHz\n", t.rangelow * unit / 1e6,
		       t.rangehigh * unit / 1e6);
	}

	if (!strcmp(argv[1], "scan")) {
		struct v4l2_frequency f = { .tuner = 0, .type = V4L2_TUNER_RADIO,
			.frequency = t.rangelow };
		double last = 0;

		ioctl(fd, VIDIOC_S_FREQUENCY, &f);
		while (seek(1) == 0) {
			double m = get_mhz();

			if (m <= last)
				break;
			last = m;
			report();
		}
		return 0;
	}
	if (!strcmp(argv[1], "seek")) {
		if (seek(!(argc > 2 && !strcmp(argv[2], "down"))) < 0)
			perror("seek");
	} else {
		struct v4l2_frequency f = { .tuner = 0, .type = V4L2_TUNER_RADIO };

		f.frequency = atof(argv[1]) * 1e6 / unit + 0.5;
		if (ioctl(fd, VIDIOC_S_FREQUENCY, &f) < 0) {
			perror("tune");
			return 1;
		}
	}
	report();
	for (;;) {
		sleep(5);
		report();
	}
}
