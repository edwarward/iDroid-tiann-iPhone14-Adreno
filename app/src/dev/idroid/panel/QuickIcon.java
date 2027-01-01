// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;

/** Stroked glyphs in the same 24-unit square as the panel's navigation vectors. */
final class QuickIcon extends Drawable {
    enum Kind { HANDLE, CONTROL, CAPTURE, ROTATION, LANDSCAPE, NOTIFICATIONS, SIZE, OPACITY }
    private final Kind kind;
    private final Paint pen = new Paint(Paint.ANTI_ALIAS_FLAG);

    QuickIcon(Kind kind) {
        this.kind = kind;
        pen.setStrokeCap(Paint.Cap.ROUND);
        pen.setStrokeJoin(Paint.Join.ROUND);
        pen.setStyle(Paint.Style.STROKE);
        pen.setStrokeWidth(1.9f);
    }

    @Override public void draw(Canvas c) {
        Rect r = getBounds();
        int save = c.save();
        c.translate(r.left, r.top);
        c.scale(r.width() / 24f, r.height() / 24f);
        switch (kind) {
            case HANDLE:
                c.drawCircle(12, 12, 8.5f, pen);
                pen.setStyle(Paint.Style.FILL);
                c.drawCircle(12, 12, 4.75f, pen);
                pen.setStyle(Paint.Style.STROKE);
                break;
            case SIZE:
                c.drawCircle(5, 15, 3, pen);
                c.drawCircle(16, 12, 6, pen);
                break;
            case OPACITY:
                c.drawCircle(12, 12, 9, pen);
                pen.setStyle(Paint.Style.FILL);
                c.drawArc(3, 3, 21, 21, 90, 180, true, pen);
                pen.setStyle(Paint.Style.STROKE);
                break;
            case CONTROL:
                c.drawRoundRect(3, 3, 21, 10, 3.5f, 3.5f, pen);
                c.drawCircle(6.5f, 6.5f, .9f, pen);
                c.drawCircle(6.5f, 17.5f, 3.5f, pen);
                c.drawRoundRect(14, 14, 21, 21, 2, 2, pen);
                break;
            case ROTATION:
                c.drawArc(2.5f, 2.5f, 21.5f, 21.5f, -120, 310, false, pen);
                c.drawLine(7.25f, 3.75f, 11, 1.5f, pen);
                c.drawLine(7.25f, 3.75f, 10, 6.75f, pen);
                c.drawRoundRect(8.5f, 11.5f, 15.5f, 17, 1, 1, pen);
                c.drawArc(10, 7.75f, 14, 13, 180, 180, false, pen);
                break;
            case LANDSCAPE:
                c.drawRoundRect(2, 5.5f, 22, 18.5f, 3, 3, pen);
                c.drawLine(5, 10, 5, 14, pen);
                break;
            case NOTIFICATIONS:
                c.drawRoundRect(3, 3, 21, 9, 2.5f, 2.5f, pen);
                c.drawLine(7, 14, 12, 19, pen);
                c.drawLine(12, 19, 17, 14, pen);
                break;
            case CAPTURE:
                for (int i = 0; i < 4; i++) {
                    c.drawLine(3, 3, 3, 8, pen);
                    c.drawLine(3, 3, 8, 3, pen);
                    c.rotate(90, 12, 12);
                }
                c.drawCircle(12, 12, 4.5f, pen);
                break;
        }
        c.restoreToCount(save);
    }

    @Override public int getIntrinsicWidth() { return 24; }
    @Override public int getIntrinsicHeight() { return 24; }
    @Override public void setAlpha(int alpha) { pen.setAlpha(alpha); invalidateSelf(); }
    @Override public void setColorFilter(ColorFilter filter) { pen.setColorFilter(filter); invalidateSelf(); }
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
