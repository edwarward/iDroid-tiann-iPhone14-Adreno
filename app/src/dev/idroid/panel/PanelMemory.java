// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

/** Physical headroom reported by Android. Compressed swap is not extra graphics memory. */
final class PanelMemory {
    private boolean constrained;
    private int recovered;

    /** Enter at 85% in use or Android's own warning. Require two readings at 80% to resume. */
    boolean update(long total, long available, long threshold, boolean low) {
        if (low || (total > 0 && available <= Math.max(threshold, total * 15 / 100))) {
            constrained = true;
            recovered = 0;
        } else if (constrained && total > 0 && available >= total / 5) {
            if (++recovered >= 2) constrained = false;
        } else {
            recovered = 0;
        }
        return constrained;
    }

    // Limit only the optional Shared allocation headroom at boot. The IOSurface map
    // and active allocations must not be resized underneath the running compositor.
    static int sharedLimitMiB(long total, long available, long threshold) {
        long reserve = Math.max(1024L << 20, Math.max(total * 15 / 100, threshold));
        long spare = Math.max(0, available - reserve);
        long extra = Math.min(128, Math.min(total / 48, spare / 4) >> 20);
        return 256 + (int)(extra / 16) * 16;
    }
}
