// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

/** Stable preference values. The four grid layouts are independent of the guest's rotation. */
final class QuickPanel {
    static final int COUNT = 12;
    static final int FOLLOW = 0, PORTRAIT = 1, LANDSCAPE = 2, SENSOR = 3;
    static final int PIN_HOLD_MS = 2500;

    static int columns(int layout, int count) {
        switch (layout) {
            case 0: return Math.min(2, count);
            case 1: return (count + 1) / 2;
            case 2: return count;
            default: return 1;
        }
    }

    static String dimensions(int layout) {
        int cols = columns(layout, COUNT);
        return COUNT / cols + " × " + cols;
    }

    static boolean locked(int mode) { return mode == PORTRAIT || mode == LANDSCAPE; }

    static int toggleLock(int mode, boolean wide) {
        return locked(mode) ? SENSOR : (wide ? LANDSCAPE : PORTRAIT);
    }

    static int toggleLandscape(int mode) {
        return mode == LANDSCAPE ? PORTRAIT : LANDSCAPE;
    }

    // iPhone's own lock always means portrait. Hold landscape with the panel's
    // display and motion reports while letting SpringBoard respond to the turn.
    static boolean guestLock(int mode, boolean androidLock) {
        return mode == FOLLOW ? androidLock : mode == PORTRAIT;
    }

    static int turns(int mode, int natural) {
        if (mode == PORTRAIT) return 0;
        if (mode == LANDSCAPE && (natural & 1) == 0) return 1;
        return natural;
    }

    private QuickPanel() {}
}
