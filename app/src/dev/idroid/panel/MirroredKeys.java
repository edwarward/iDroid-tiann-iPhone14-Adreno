// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.view.KeyEvent;
import java.util.Arrays;

/** Android Studio can send an entire shortcut as one virtual key with meta flags.
 * Keep it separate from physical USB devices, which have their own HID services. */
final class MirroredKeys {
    interface Sink { void send(int usage, boolean down); }
    private final Sink sink;
    private static final int[] MASKS = {KeyEvent.META_CTRL_ON, KeyEvent.META_SHIFT_ON,
            KeyEvent.META_ALT_ON, KeyEvent.META_META_ON};
    private static final int[] RIGHT = {KeyEvent.META_CTRL_RIGHT_ON, KeyEvent.META_SHIFT_RIGHT_ON,
            KeyEvent.META_ALT_RIGHT_ON, KeyEvent.META_META_RIGHT_ON};
    private static final int[] LEFT = {KeyEvent.META_CTRL_LEFT_ON, KeyEvent.META_SHIFT_LEFT_ON,
            KeyEvent.META_ALT_LEFT_ON, KeyEvent.META_META_LEFT_ON};
    private final int[] held = new int[KeyEvent.KEYCODE_F24 + 1];
    private final int[] refs = new int[256];
    MirroredKeys(Sink sink) { this.sink = sink; }

    private void press(int usage) {
        if (refs[usage]++ == 0) sink.send(usage, true);
    }

    private void release(int usage) {
        if (--refs[usage] == 0) sink.send(usage, false);
    }

    boolean down(int code, int meta) {
        if (code <= 0 || code >= held.length) return false;
        if (held[code] != 0) return true; // iOS handles repeat
        int key = Keyboard.usage(code, 0);
        if (code == KeyEvent.KEYCODE_AT || code == KeyEvent.KEYCODE_STAR ||
                code == KeyEvent.KEYCODE_POUND || code == KeyEvent.KEYCODE_PLUS) {
            int c = code == KeyEvent.KEYCODE_AT ? '@' : code == KeyEvent.KEYCODE_STAR ? '*' :
                    code == KeyEvent.KEYCODE_POUND ? '#' : '+';
            key = 0x70000 | MacKeyMap.charUsage(MacKeyMap.charKey((char)c));
            meta |= KeyEvent.META_SHIFT_ON;
        }
        if ((key >>> 16) != 7 || (key & 0xffff) > 255) return false;
        int usage = key & 255;
        int chord = usage;
        if (usage < 0xe0 || usage > 0xe7) {
            for (int i = 0; i < 4; ++i) {
                if ((meta & (MASKS[i] | LEFT[i] | RIGHT[i])) == 0) continue;
                int side = i;
                if ((meta & RIGHT[i]) != 0 || ((meta & LEFT[i]) == 0 && refs[0xe4+i] != 0))
                    side += 4;
                press(0xe0 + side);
                chord |= 1 << (8 + side);
            }
        }
        held[code] = chord;
        press(usage);
        return true;
    }

    boolean up(int code) {
        if (code <= 0 || code >= held.length || held[code] == 0) return false;
        int chord = held[code];
        held[code] = 0;
        release(chord & 255);
        for (int i = 7; i >= 0; --i)
            if ((chord & (1 << (8 + i))) != 0) release(0xe0 + i);
        return true;
    }

    // Reject an unsupported commit in full. Dropping a character can turn a
    // terminal command into a different command.
    boolean text(String chars) {
        if (chars == null || chars.isEmpty() || chars.length() > 256) return false;
        for (int key : held) if (key != 0) return false;
        chars = chars.replace("\r\n", "\n");
        for (int i = 0; i < chars.length(); ++i)
            if (MacKeyMap.charKey(chars.charAt(i)) == 0) return false;
        for (int i = 0; i < chars.length(); ++i) {
            int key = MacKeyMap.charKey(chars.charAt(i));
            if (MacKeyMap.charShifted(key)) press(0xe1);
            press(MacKeyMap.charUsage(key));
            release(MacKeyMap.charUsage(key));
            if (MacKeyMap.charShifted(key)) release(0xe1);
        }
        return true;
    }

    void clear(boolean connected) {
        if (connected) {
            for (int i = 0; i < refs.length; ++i)
                if (refs[i] != 0 && (i < 0xe0 || i > 0xe7)) sink.send(i, false);
            for (int i = 0xe0; i <= 0xe7; ++i) if (refs[i] != 0) sink.send(i, false);
        }
        Arrays.fill(held, 0);
        Arrays.fill(refs, 0);
    }
}
