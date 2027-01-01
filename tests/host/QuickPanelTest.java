// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

/** Run with the Java classes from build-panel-preview.sh, no Android runtime needed. */
public final class QuickPanelTest {
    private static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    private static void reject(byte[] bad) {
        try {
            PanelSnapshot.read(new ByteArrayInputStream(bad));
            throw new AssertionError("accepted an invalid snapshot");
        } catch (IOException expected) {}
    }

    public static void main(String[] args) throws IOException {
        String[] layouts = {"6 × 2", "2 × 6", "1 × 12", "12 × 1"};
        for (int i = 0; i < 4; i++) {
            check(QuickPanel.dimensions(i).equals(layouts[i]));
            check(QuickPanel.columns(i, 1) == 1);
            check(QuickPanel.turns(QuickPanel.PORTRAIT, i) == 0);
            check((QuickPanel.turns(QuickPanel.LANDSCAPE, i) & 1) == 1);
            check(QuickPanel.turns(QuickPanel.SENSOR, i) == i);
        }
        check(QuickPanel.PIN_HOLD_MS == 2500);
        check(QuickPanel.toggleLock(0, false) == QuickPanel.PORTRAIT);
        check(QuickPanel.toggleLock(0, true) == QuickPanel.LANDSCAPE);
        check(QuickPanel.toggleLock(2, true) == QuickPanel.SENSOR);
        check(QuickPanel.toggleLandscape(1) == 2 && QuickPanel.toggleLandscape(2) == 1);
        check(!QuickPanel.guestLock(2, true) && QuickPanel.guestLock(1, false));
        check(!QuickPanel.guestLock(3, true) && QuickPanel.guestLock(0, true));
        OrientationLockSyncState s = new OrientationLockSyncState(false, true);
        check(!s.onPanelChanged(false, true, 1).shouldPush);
        OrientationLockSyncState.Decision d = s.onHomeReady(true, 2);
        check(d.shouldPush && !d.pushLocked);
        d = s.onPanelChanged(true, true, 3);
        check(d.shouldPush && d.pushLocked);
        d = s.onPanelChanged(false, true, 4);
        check(d.shouldPush && !d.pushLocked);
        byte[] color = {7, 21, 31, (byte)255};
        ByteBuffer packet = ByteBuffer.allocate(52).order(ByteOrder.LITTLE_ENDIAN);
        packet.putInt(PanelLink.POWER).putInt(1).putLong(0);
        packet.putInt(PanelLink.SENSOR_RATE).putInt(5).putLong(0);
        packet.putInt(PanelLink.FRAME).putInt(1).putInt(1).putInt(0).put(color);
        PanelSnapshot snap = PanelSnapshot.read(new ByteArrayInputStream(packet.array()));
        check(snap.width == 1 && snap.height == 1 && Arrays.equals(snap.rgba, color));
        reject(Arrays.copyOf(packet.array(), 51));
        reject(packet.putInt(36, 8192).putInt(40, 8192).array());
        reject(packet.putInt(36, -1).putInt(40, 1).array());
        reject(packet.putInt(36, 1).putInt(4, 0).array());
        reject(packet.putInt(4, 1).putInt(0, 0).array());
        System.out.println("QuickPanelTest OK: layouts, lock, sensor, guest sync, frame and 5 invalid cases");
    }
}
