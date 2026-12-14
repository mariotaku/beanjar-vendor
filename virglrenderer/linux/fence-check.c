// SPDX-FileCopyrightText: Mariotaku <git@mariotaku.me> and the Beanjar contributors
// SPDX-License-Identifier: GPL-2.0-or-later
// Start virglrenderer as QEMU's vhost-user-gpu does, with its own EGL and a fence sync thread
// (VIRGL_RENDERER_USE_EGL | VIRGL_RENDERER_THREAD_SYNC), on Mesa's surfaceless platform, so that
// it runs without a GPU or a display. Print the virgl capability sets, then, ROUNDS times: create
// a rendering context, create a fence on context 0 (as vhost-user-gpu creates all of its),
// destroy the context, and wait on the poll fd until the fence is written back, within
// TIMEOUT_MS. That is the path of the patch, a context destroyed while a context 0 fence is
// pending, but the window in which unpatched virglrenderer drops the fence (the sync thread
// waiting on it) is short without GPU work, and this rarely hits it: it checks that the path
// works, not that the bug is gone. Exit status 0 when every fence came back, 1 otherwise.
//
//   fence-check [ROUNDS]     default 500
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <virglrenderer.h>

#define TIMEOUT_MS 2000

static uint32_t written;

static void write_fence(void *cookie, uint32_t fence)
{
	(void)cookie;
	// fences are retired in order; a later one stands for those before it
	if (fence > written)
		written = fence;
}

static double now_ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

int main(int argc, char *argv[])
{
	int rounds = argc > 1 ? atoi(argv[1]) : 500;
	static struct virgl_renderer_callbacks cb = {
		.version = 1,
		.write_fence = write_fence,
	};
	static int cookie;
	int r = virgl_renderer_init(&cookie, VIRGL_RENDERER_USE_EGL | VIRGL_RENDERER_THREAD_SYNC |
					     VIRGL_RENDERER_USE_SURFACELESS, &cb);
	if (r) {
		fprintf(stderr, "FAIL: virgl_renderer_init: %d\n", r);
		return 1;
	}
	int fd = virgl_renderer_get_poll_fd();
	if (fd < 0) {
		fprintf(stderr, "FAIL: no poll fd: the sync thread did not start\n");
		return 1;
	}
	// virtio-gpu capability sets 1 (virgl) and 2 (virgl2)
	for (uint32_t set = 1; set <= 2; set++) {
		uint32_t max_ver = 0, max_size = 0;
		virgl_renderer_get_cap_set(set, &max_ver, &max_size);
		printf("capset %u: version %u, %u bytes\n", set, max_ver, max_size);
		if (!max_size) {
			fprintf(stderr, "FAIL: capset %u is empty\n", set);
			return 1;
		}
	}

	double worst = 0;
	for (int i = 1; i <= rounds; i++) {
		const char name[] = "fence-check";
		uint32_t ctx = 1 + (uint32_t)i % 8;
		if (virgl_renderer_context_create(ctx, sizeof(name) - 1, name)) {
			fprintf(stderr, "FAIL: context %u not created\n", ctx);
			return 1;
		}
		double start = now_ms();
		if (virgl_renderer_create_fence(i, 0)) {
			fprintf(stderr, "FAIL: fence %d not created\n", i);
			return 1;
		}
		virgl_renderer_context_destroy(ctx);
		while (written < (uint32_t)i) {
			double left = TIMEOUT_MS - (now_ms() - start);
			if (left <= 0) {
				fprintf(stderr, "FAIL: fence %d not written back in %d ms (last %u): "
						"dropped with context %u\n", i, TIMEOUT_MS, written, ctx);
				return 1;
			}
			struct pollfd p = { .fd = fd, .events = POLLIN };
			poll(&p, 1, (int)left + 1);
			virgl_renderer_poll();
		}
		if (now_ms() - start > worst)
			worst = now_ms() - start;
	}
	virgl_renderer_cleanup(&cookie);
	printf("%d fences on context 0 written back, each with a context destroyed, slowest %.1f ms\n",
	       rounds, worst);
	return 0;
}
