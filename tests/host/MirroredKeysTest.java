// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.view.KeyEvent;

public final class MirroredKeysTest {
    static final StringBuilder events = new StringBuilder();
    static final MirroredKeys keys = new MirroredKeys((key, down) ->
            events.append(down ? "+" : "-").append(Integer.toHexString(key)));

    static void expect(String wanted) {
        if (!wanted.contentEquals(events)) throw new AssertionError(events + " != " + wanted);
        events.setLength(0);
    }

    static void tap(int code, int meta) {
        if (!keys.down(code, meta) || !keys.up(code)) throw new AssertionError("key " + code);
    }

    public static void main(String[] args) {
        tap(KeyEvent.KEYCODE_C, KeyEvent.META_CTRL_ON);
        tap(KeyEvent.KEYCODE_TAB, 0);
        tap(KeyEvent.KEYCODE_ESCAPE, 0);
        tap(KeyEvent.KEYCODE_DPAD_UP, 0);
        tap(KeyEvent.KEYCODE_ENTER, 0);
        expect("+e0+6-6-e0+2b-2b+29-29+52-52+28-28");
        keys.down(KeyEvent.KEYCODE_SHIFT_RIGHT, 0);
        keys.down(KeyEvent.KEYCODE_A, KeyEvent.META_SHIFT_ON);
        keys.down(KeyEvent.KEYCODE_A, KeyEvent.META_SHIFT_ON);
        keys.up(KeyEvent.KEYCODE_SHIFT_RIGHT);
        keys.up(KeyEvent.KEYCODE_A);
        expect("+e5+4-4-e5");
        tap(KeyEvent.KEYCODE_AT, 0);
        tap(KeyEvent.KEYCODE_PLUS, 0);
        expect("+e1+1f-1f-e1+e1+2e-2e-e1");
        if (keys.down(KeyEvent.KEYCODE_VOLUME_UP, 0) || keys.down(KeyEvent.KEYCODE_BACK, 0)
                || keys.down(KeyEvent.KEYCODE_HOME, 0) || keys.down(-1, 0)) throw new AssertionError();
        keys.down(KeyEvent.KEYCODE_X, KeyEvent.META_CTRL_ON | KeyEvent.META_ALT_RIGHT_ON);
        keys.clear(true);
        expect("+e0+e6+1b-1b-e0-e6");
        if (keys.up(KeyEvent.KEYCODE_X) || keys.text("ab\u0000cd")) throw new AssertionError();
        expect("");
        if (!keys.text("aA\r\n")) throw new AssertionError();
        expect("+4-4+e1+4-4-e1+28-28");
        for (char c = 32; c < 127; ++c)
            if (!keys.text(String.valueOf(c))) throw new AssertionError("ASCII " + (int)c);
        System.out.println("MirroredKeys OK");
    }
}
