// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.content.Context;
import android.os.PerformanceHintManager;
import android.os.Process;

/** Scheduling hints for the phone's bitmap reader. The native GPU presenter has its own session. */
@android.annotation.TargetApi(31)
final class PanelFrameHints {
    private PerformanceHintManager.Session session;
    private long target;
    private boolean unavailable;

    // All operations, including close, run on panel-link-in, never on the activity thread.
    void report(Context context, int hz, long elapsed) {
        if (unavailable || elapsed <= 0 || hz <= 0) return;
        long period = 1_000_000_000L / hz;
        try {
            if (session == null) {
                PerformanceHintManager manager = context.getSystemService(PerformanceHintManager.class);
                if (manager != null && manager.getPreferredUpdateRateNanos() > 0)
                    session = manager.createHintSession(new int[]{Process.myTid()}, period);
                if (session == null) {
                    unavailable = true;
                    return;
                }
                target = period;
            } else if (target != period) {
                session.updateTargetWorkDuration(period);
                target = period;
            }
            session.reportActualWorkDuration(elapsed);
        } catch (RuntimeException unsupported) {
            unavailable = true;
            close();
        }
    }

    void close() {
        if (session == null) return;
        try { session.close(); } catch (RuntimeException ignored) { }
        session = null;
    }
}
