// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Matrix;
import android.net.Uri;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Log;
import android.view.HapticFeedbackConstants;

import java.io.IOException;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.util.concurrent.atomic.AtomicBoolean;

/** The GPU can be on a separate SurfaceControl above the view. The panel socket
 * supplies the guest scanout on both paths and excludes the Android UI. */
@android.annotation.TargetApi(29)
final class PanelCapture {
    private static final AtomicBoolean busy = new AtomicBoolean();

    static void save(PanelView panel, PanelLink link, int turns) {
        if (!busy.compareAndSet(false, true)) return;
        Context app = panel.getContext().getApplicationContext();
        new Thread(() -> {
            Bitmap image = null;
            try {
                PanelSnapshot frame = link.snapshot();
                image = Bitmap.createBitmap(frame.width, frame.height, Bitmap.Config.ARGB_8888);
                image.copyPixelsFromBuffer(ByteBuffer.wrap(frame.rgba));
                image.setHasAlpha(false);
                if (turns != 0) {
                    Matrix m = new Matrix();
                    m.setRotate(-90f * turns);
                    Bitmap upright = Bitmap.createBitmap(image, 0, 0, frame.width, frame.height, m, false);
                    if (upright != image) image.recycle();
                    image = upright;
                }
                publish(app.getContentResolver(), image);
                panel.post(() -> {
                    if (panel.isShown()) panel.performHapticFeedback(HapticFeedbackConstants.CONFIRM);
                });
            } catch (IOException | RuntimeException | OutOfMemoryError e) {
                Log.w("iDroid", "Cannot capture the guest panel", e);
            } finally {
                if (image != null) image.recycle();
                busy.set(false);
            }
        }, "panel-screenshot").start();
    }

    private static void publish(ContentResolver resolver, Bitmap image) throws IOException {
        ContentValues values = new ContentValues();
        values.put(MediaStore.Images.Media.DISPLAY_NAME, "iDroid-" + System.currentTimeMillis() + ".png");
        values.put(MediaStore.Images.Media.MIME_TYPE, "image/png");
        values.put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/iDroid");
        values.put(MediaStore.Images.Media.IS_PENDING, 1);
        Uri uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
        if (uri == null) throw new IOException("no new MediaStore entry");
        boolean complete = false;
        try {
            try (OutputStream out = resolver.openOutputStream(uri)) {
                if (out == null || !image.compress(Bitmap.CompressFormat.PNG, 100, out))
                    throw new IOException("PNG write failed");
            }
            values.clear();
            values.put(MediaStore.Images.Media.IS_PENDING, 0);
            complete = resolver.update(uri, values, null, null) == 1;
            if (!complete) throw new IOException("PNG not published");
        } finally {
            // Only our own unfinished insert, never an existing image.
            if (!complete) resolver.delete(uri, null, null);
        }
    }
}
