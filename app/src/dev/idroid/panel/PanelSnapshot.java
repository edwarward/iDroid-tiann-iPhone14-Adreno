// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;

/** One frame from a new, read-only panel client. No cursor, colour or input opt-ins. */
final class PanelSnapshot {
    final int width, height;
    final byte[] rgba;

    private PanelSnapshot(int w, int h, DataInputStream in) throws IOException {
        // Covers 4K. Bound the one-shot staging allocation before multiplying as ints.
        if (w < 1 || h < 1 || w > 8192 || h > 8192 || (long)w * h > 4096L * 2160)
            throw new IOException("invalid panel dimensions");
        width = w;
        height = h;
        rgba = new byte[w * h * 4];
        in.readFully(rgba);
    }

    static PanelSnapshot read(InputStream stream) throws IOException {
        DataInputStream in = new DataInputStream(stream);
        for (int i = 0; i < 64; i++) {
            int kind = Integer.reverseBytes(in.readInt());
            int a = Integer.reverseBytes(in.readInt());
            int b = Integer.reverseBytes(in.readInt());
            in.readInt();  // brightness, padding or generation
            if (kind == PanelLink.FRAME) return new PanelSnapshot(a, b, in);
            if (kind == PanelLink.POWER && a == 0) throw new IOException("panel asleep");
            if (kind != PanelLink.POWER && kind != PanelLink.SENSOR_RATE)
                throw new IOException("unexpected panel message");
        }
        throw new IOException("no panel frame");
    }
}
