// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

public final class DeliveryRateTest {
    private static void check(float measured, int expected) {
        if (Math.abs(measured - expected) > .001f) throw new AssertionError(measured + " vs " + expected);
    }

    public static void main(String[] args) {
        DeliveryRate rate = new DeliveryRate();
        for (int fps = 1; fps <= 144; fps++) {
            rate.reset();
            for (int n = 1; n <= 12; n++) {
                int delta = fps * n / 4 - fps * (n - 1) / 4;
                float measured = rate.add("CPU/link", delta, 250000000);
                if (n >= 4) check(measured, fps);
            }
        }
        check(rate.add("GPU", 12, 200000000), 60);
        check(rate.add("GPU", 18, 300000000), 60);
        for (int n = 0; n < 4; n++) rate.add("GPU", 0, 250000000);
        check(rate.add("GPU", 0, 250000000), 0);
        check(rate.add("CPU/link", 45, 250000000), 144);
        check(rate.add("CPU/link", -1, 250000000), 0);
        check(rate.add("CPU/link", 15, 250000000), 60);
        check(rate.add("CPU/link", 1, 0), 0);
        check(rate.add("CPU/link", 1, 1000000000), 1);
    }
}
