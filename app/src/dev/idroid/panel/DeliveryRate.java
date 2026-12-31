// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

/** Delivered frames over a second of monotonic time, including periods with no frames. */
final class DeliveryRate {
    private static final long SECOND = 1_000_000_000L;
    // Normally four samples, with room for a partial interval and early callbacks.
    private final long[] frames = new long[8], nanos = new long[8];
    private int next, used;
    private String path;

    void reset() {
        next = used = 0;
        path = null;
    }

    float add(String source, long count, long elapsed) {
        if (elapsed <= 0 || count < 0 || source == null) {
            reset();
            return 0;
        }
        if (!source.equals(path)) {
            reset();
            path = source;
        }
        frames[next] = count;
        nanos[next] = elapsed;
        next = (next + 1) % frames.length;
        used = Math.min(frames.length, used + 1);
        long span = 0;
        double received = 0;
        for (int i = 1; i <= used && span < SECOND; i++) {
            int at = (next + frames.length - i) % frames.length;
            // A delayed UI callback need not make a stale burst last four more ticks.
            long take = Math.min(SECOND - span, nanos[at]);
            received += frames[at] * (double)take / nanos[at];
            span += take;
        }
        return (float)Math.min(144, received * SECOND / span);
    }
}
