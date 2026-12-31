// SPDX-License-Identifier: GPL-3.0-or-later

package dev.idroid.panel;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.SystemClock;
import android.util.TypedValue;
import android.view.Display;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowInsets;
import android.widget.FrameLayout;
import android.widget.TextView;

import java.io.File;
import java.io.IOException;
import java.util.List;
import java.util.Locale;

/**
 * Optional on-screen overlay showing guest-delivered frame rate, active display mode
 * refresh rate, guest-requested refresh rate, and link/panel state.
 *
 * Counts frames delivered to this app via DisplayLink (hardware rendering) and PanelLink
 * (software rendering) separately: in steady state only one path delivers frames, while
 * connect or foreground transitions can move both counters within one sampling window and
 * are displayed as a mixed window instead of being summed. Delivered FPS is distinct from
 * SurfaceFlinger's presented frame rate.
 */
final class PerformanceOverlay extends TextView {
    private static final long SAMPLE_MS = 250;
    private static final String FILE = "perf-overlay";
    private final DeliveryRate rate = new DeliveryRate();

    static final class Sample {
        final boolean valid;
        final boolean mixed;
        final float primaryFps;
        final float secondaryFps;
        final String path;

        private Sample(boolean valid, boolean mixed, float primaryFps, float secondaryFps, String path) {
            this.valid = valid;
            this.mixed = mixed;
            this.primaryFps = primaryFps;
            this.secondaryFps = secondaryFps;
            this.path = path;
        }

        static Sample compute(long prevDisplay, long nowDisplay, long prevLink, long nowLink,
                long elapsedNanos, boolean connected, String prevPath, String driver) {
            if (elapsedNanos <= 0 || nowDisplay < prevDisplay || nowLink < prevLink) {
                return new Sample(false, false, 0, 0, connected ? null : "offline");
            }
            long displayDelta = nowDisplay - prevDisplay;
            long linkDelta = nowLink - prevLink;
            float seconds = elapsedNanos / 1_000_000_000f;
            if (displayDelta > 0 && linkDelta > 0) {
                return new Sample(true, true, displayDelta / seconds, linkDelta / seconds, "mixed");
            }
            if (displayDelta > 0) {
                String p = driver != null && !driver.isEmpty() ? "GPU/" + driver : "GPU";
                return new Sample(true, false, displayDelta / seconds, 0, p);
            }
            if (linkDelta > 0) {
                return new Sample(true, false, linkDelta / seconds, 0, "CPU/link");
            }
            if (!connected) {
                return new Sample(true, false, 0, 0, "offline");
            }
            String kept = prevPath != null && !prevPath.equals("offline") && !prevPath.equals("mixed")
                    ? prevPath : null;
            return new Sample(true, false, 0, 0, kept);
        }
    }

    private final PanelView panel;
    private boolean running;
    private boolean wasConnected, wasOn;
    private long nextSample;
    private long sampledAt, displayFrames, linkFrames;
    private String lastPath;
    private int lastPrimary = -1, lastSecondary, lastMode, lastRequest;
    private boolean lastConnected, lastOn, lastAppsGpu;
    private String path, driver;

    private final Runnable sample = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            update();
            // Keep the four readings on a stable cadence. Skip missed ticks after a stall.
            long now = SystemClock.uptimeMillis();
            nextSample += SAMPLE_MS;
            if (nextSample <= now) nextSample = now + SAMPLE_MS;
            postDelayed(this, nextSample - now);
        }
    };

    PerformanceOverlay(Context context, PanelView panel) {
        super(context);
        this.panel = panel;
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        setTypeface(Typeface.MONOSPACE);
        setGravity(Gravity.CENTER);
        setClickable(false);
        setLongClickable(false);
        setFocusable(false);
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        int horizontal = dp(10), vertical = dp(6);
        setPadding(horizontal, vertical, horizontal, vertical);
        applyTheme();
        setVisibility(View.GONE);
    }

    private boolean isNight() {
        return (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
    }

    private void applyTheme() {
        boolean night = isNight();
        setTextColor(night ? 0xFFFFFFFF : 0xFF000000);
        GradientDrawable background = new GradientDrawable();
        background.setColor(night ? 0xCC000000 : 0xEBFFFFFF);
        background.setStroke(Math.max(1, dp(0.75f)), night ? 0x88FFFFFF : 0x88000000);
        background.setCornerRadius(dp(8));
        setBackground(background);
    }

    @Override
    protected void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applyTheme();
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        return false;  // touches pass straight through to the panel underneath
    }

    static boolean enabled(Context context) {
        return new File(context.getFilesDir(), FILE).exists();
    }

    static void setEnabled(Context context, boolean enabled) {
        File file = new File(context.getFilesDir(), FILE);
        try {
            if (enabled) file.createNewFile(); else file.delete();
        } catch (IOException e) {
            android.util.Log.w("iDroid", "cannot keep the performance overlay setting", e);
        }
    }

    void sync(boolean hidden) {
        if (hidden || !enabled(getContext())) {
            stop();
            setVisibility(View.GONE);
            return;
        }
        setVisibility(View.VISIBLE);
        applyTheme();
        requestApplyInsets();
        if (running) return;
        removeCallbacks(sample);
        running = true;
        driver = readDriver();
        PanelView.PerformanceSnapshot state = panel.performanceSnapshot();
        resetWindow(DisplayLink.frames(), state);
        path = state.connected ? null : "offline";
        renderWaiting(state);
        nextSample = SystemClock.uptimeMillis() + SAMPLE_MS;
        postDelayed(sample, SAMPLE_MS);
    }

    void stop() {
        running = false;
        removeCallbacks(sample);
    }

    private String readDriver() {
        List<String> record = Kernel.lines(new File(Kernel.home(getContext()), Gpu.DRIVER));
        return !record.isEmpty() ? record.get(0).trim() : null;
    }

    private void resetWindow(long displays, PanelView.PerformanceSnapshot state) {
        sampledAt = SystemClock.elapsedRealtimeNanos();
        displayFrames = displays;
        linkFrames = state.linkFrames;
        wasConnected = state.connected;
        wasOn = state.panelOn;
        rate.reset();
    }

    private void update() {
        long now = SystemClock.elapsedRealtimeNanos();
        long displays = DisplayLink.frames();
        PanelView.PerformanceSnapshot state = panel.performanceSnapshot();
        boolean reconnected = !wasConnected && state.connected;
        if (reconnected || (state.panelOn && !wasOn)) {
            if (reconnected) driver = readDriver();
            resetWindow(displays, state);
            path = null;
            renderWaiting(state);
            return;
        }
        if (driver == null && displays > displayFrames && !"GPU".equals(path)) driver = readDriver();
        long elapsed = now - sampledAt;
        long count = displays > displayFrames ? displays - displayFrames : state.linkFrames - linkFrames;
        Sample s = Sample.compute(displayFrames, displays, linkFrames, state.linkFrames,
                elapsed, state.connected, path, driver);
        sampledAt = now;
        displayFrames = displays;
        linkFrames = state.linkFrames;
        wasConnected = state.connected;
        wasOn = state.panelOn;
        path = s.path;
        if (!s.valid) {
            rate.reset();
            renderWaiting(state);
            return;
        }
        if (!state.connected || !state.panelOn) {
            rate.reset();
            path = state.connected ? null : "offline";
            s = new Sample(true, false, 0, 0, path);
        } else if (s.mixed) {
            rate.reset();
        } else if (s.path != null) {
            s = new Sample(true, false, rate.add(s.path, count, elapsed), 0, s.path);
        }
        renderSample(s, state);
    }

    private int modeHz() {
        Display display = getDisplay();
        if (display == null) return 0;
        Display.Mode mode = display.getMode();
        float hz = mode != null ? mode.getRefreshRate() : display.getRefreshRate();
        return hz > 0 ? Math.round(hz) : 0;
    }

    static String formatMode(int hz) {
        return hz > 0 ? "Mode " + hz + " Hz" : "Mode --";
    }

    static String formatFirstLine(Sample s, int modeHz) {
        String mode = formatMode(modeHz);
        if (s.mixed) {
            return String.format(Locale.US, "Mixed G:%.0f L:%.0f | %s",
                    s.primaryFps, s.secondaryFps, mode);
        }
        if ("offline".equals(s.path)) {
            return String.format(Locale.US, "Deliv -- | %s | offline", mode);
        }
        return String.format(Locale.US, "Deliv %.0f fps | %s | %s",
                s.primaryFps, mode, s.path != null ? s.path : "--");
    }

    private void renderWaiting(PanelView.PerformanceSnapshot state) {
        lastPrimary = -1;
        String first = String.format(Locale.US, "Deliv -- | %s | %s",
                formatMode(modeHz()), state.connected ? "sampling" : "offline");
        setText(first + "\n" + secondLine(state));
    }

    private void renderSample(Sample s, PanelView.PerformanceSnapshot state) {
        boolean appsGpu = false;
        BootStats boot = Kernel.stats;
        if ("CPU/link".equals(s.path) && driver != null && !driver.isEmpty() && boot != null
                && state.panelOn && state.connected && Device.current(getContext()) == Device.PHONE) {
            synchronized (boot) {
                appsGpu = boot.gpu && !boot.serviceGpu && boot.child != null && boot.child.isAlive();
            }
        }
        // Avoid formatting two lines and invalidating the TextView for identical readings.
        int primary = Math.round(s.primaryFps), secondary = Math.round(s.secondaryFps), mode = modeHz();
        if (primary == lastPrimary && secondary == lastSecondary && mode == lastMode
                && state.requestedHz == lastRequest && state.connected == lastConnected
                && state.panelOn == lastOn && appsGpu == lastAppsGpu && java.util.Objects.equals(s.path, lastPath))
            return;
        lastPrimary = primary;
        lastSecondary = secondary;
        lastMode = mode;
        lastRequest = state.requestedHz;
        lastConnected = state.connected;
        lastOn = state.panelOn;
        lastAppsGpu = appsGpu;
        lastPath = s.path;
        String detail = appsGpu ? "Apps GPU/" + driver + " | Req " + requestedRate(state) : secondLine(state);
        setText(formatFirstLine(s, mode) + "\n" + detail);
    }

    private static String requestedRate(PanelView.PerformanceSnapshot state) {
        return state.requestedHz > 0 ? state.requestedHz + " Hz" : "--";
    }

    private static String secondLine(PanelView.PerformanceSnapshot state) {
        return String.format(Locale.US, "Req %s | Link %s | Panel %s",
                requestedRate(state),
                state.connected ? "up" : "down",
                state.panelOn ? "on" : "off");
    }

    @Override
    public WindowInsets onApplyWindowInsets(WindowInsets insets) {
        int top;
        if (Build.VERSION.SDK_INT >= 30) top = safeTopApi30(insets);
        else {
            top = insets.getSystemWindowInsetTop();
            if (Build.VERSION.SDK_INT >= 28 && insets.getDisplayCutout() != null)
                top = Math.max(top, insets.getDisplayCutout().getSafeInsetTop());
        }
        if (getLayoutParams() instanceof FrameLayout.LayoutParams) {
            FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) getLayoutParams();
            top += dp(4);
            int side = dp(8);
            if (params.topMargin != top || params.leftMargin != side || params.rightMargin != side) {
                params.topMargin = top;
                params.leftMargin = side;
                params.rightMargin = side;
                setLayoutParams(params);
            }
        }
        return super.onApplyWindowInsets(insets);
    }

    @android.annotation.TargetApi(30)
    private static int safeTopApi30(WindowInsets insets) {
        return insets.getInsetsIgnoringVisibility(WindowInsets.Type.statusBars()
                | WindowInsets.Type.displayCutout()).top;
    }

    @Override
    protected void onDetachedFromWindow() {
        stop();
        super.onDetachedFromWindow();
    }

    private int dp(float value) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value,
                getResources().getDisplayMetrics()));
    }
}
