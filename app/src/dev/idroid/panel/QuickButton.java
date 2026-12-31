// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.InsetDrawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.view.DisplayCutout;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;

import java.util.concurrent.atomic.AtomicBoolean;

/** The collapsed handle and the open actions share a dock. Only the open menu catches outside taps. */
final class QuickButton extends FrameLayout {
    static final String ENABLED = "quick-actions-button";
    private static final String RIGHT = "quick-actions-right", HEIGHT = "quick-actions-height";
    private static final String CORNER = "quick-actions-corner";
    private final PanelView panel;
    private final SharedPreferences prefs;
    private final PerformanceOverlay overlay;
    private final int slop;
    private QuickStyle style;
    private final SharedPreferences.OnSharedPreferenceChangeListener changes = (p, key) -> {
        if (QuickStyle.changed(key)) {
            readDock();
            applyTheme();
            requestLayout();
        }
    };
    private int corner, layout, columns, rows, size, left, top, startX, startY;
    private float downX, downY;
    private boolean dragging, tracking, announceLayout;
    private final AtomicBoolean pending = new AtomicBoolean();
    private final int[] origin = new int[2], panelOrigin = new int[2];
    private int lightDiscs;
    private boolean watching;
    private final Runnable sample = () -> {
        pending.set(false);
        if (watching && !dragging) updateContrast();
    };

    QuickButton(Context context, SharedPreferences prefs, PanelView panel, PerformanceOverlay overlay) {
        super(context);
        this.prefs = prefs;
        this.overlay = overlay;
        this.panel = panel;
        slop = ViewConfiguration.get(context).getScaledTouchSlop();
        setMotionEventSplittingEnabled(false);
        readDock();
    }

    QuickButton(Context context, SharedPreferences prefs, PanelView panel, PerformanceOverlay overlay, Runnable show, Runnable home) {
        this(context, prefs, panel, overlay);
        ImageButton button = new ImageButton(context, null, 0);
        button.setImageDrawable(new QuickIcon(QuickIcon.Kind.HANDLE));
        button.setScaleType(ImageView.ScaleType.FIT_CENTER);
        button.setContentDescription(context.getString(R.string.nav_title));
        button.setOnClickListener(v -> show.run());
        button.setOnLongClickListener(v -> { home.run(); return true; });
        addView(button);
    }

    private void readDock() {
        // Migrate the old free height to its nearest corner. The bits name physical edges.
        int previous = (prefs.getBoolean(RIGHT, true) ? 1 : 0)
                | (prefs.getFloat(HEIGHT, 1f) >= .5f ? 2 : 0);
        corner = prefs.getInt(CORNER, previous) & 3;
        style = new QuickStyle(prefs);
    }

    void nextLayout() {
        layout = (layout + 1) % 4;
        prefs.edit().putInt(QuickStyle.layoutKey(getWidth() > getHeight()), layout).apply();
        announceLayout = true;
        requestLayout();
    }

    void attach(ViewGroup parent) {
        // Keep a second finger from starting a separate guest gesture.
        parent.setMotionEventSplittingEnabled(false);
        parent.addView(this, LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT);
    }

    private int dp(int n) { return Math.round(n * getResources().getDisplayMetrics().density); }

    void select(ImageButton button, boolean selected) {
        button.setSelected(selected);
        tint(indexOfChild(button));
    }

    void preview(QuickStyle next) {
        boolean resize = next.size != style.size || size != dp(next.size);
        style = next;
        applyTheme();
        if (resize) requestLayout();
    }

    private void applyTheme() {
        for (int i = 0; i < getChildCount(); i++) tint(i);
    }

    // Retain the shape and ripple across changes, including while sliding opacity.
    private void tint(int index) {
        ImageButton v = (ImageButton)getChildAt(index);
        boolean light = (lightDiscs & (1 << index)) != 0;
        if (!(v.getBackground() instanceof RippleDrawable)) {
            GradientDrawable disc = new GradientDrawable();
            disc.setShape(GradientDrawable.OVAL);
            disc.setColor(style.fill(light));
            v.setBackgroundTintList(null);
            v.setStateListAnimator(null);
            v.setBackground(new RippleDrawable(ColorStateList.valueOf(0x558893a5),
                    new InsetDrawable(disc, .09f), null));
        }
        // ImageButton can mutate its background when applying the platform tint.
        RippleDrawable ripple = (RippleDrawable)v.getBackground();
        GradientDrawable disc = (GradientDrawable)((InsetDrawable)ripple.getDrawable(0)).getDrawable();
        disc.setColor(style.fill(light));
        if (v.isSelected()) disc.setStroke(dp(2), 0xff408dff);
        else disc.setStroke(Math.max(1, dp(1) / 2), light ? 0x66000000 : 0x66ffffff);
        v.setColorFilter(light ? Color.BLACK : Color.WHITE);
    }

    int editorGravity() {
        if (getWidth() > getHeight())
            return ((corner & 1) == 0 ? android.view.Gravity.RIGHT : android.view.Gravity.LEFT)
                    | android.view.Gravity.CENTER_VERTICAL;
        return ((corner & 2) == 0 ? android.view.Gravity.BOTTOM : android.view.Gravity.TOP)
                | android.view.Gravity.CENTER_HORIZONTAL;
    }

    // Only the visible dock subscribes. Coalesce frames and never poll a stationary page.
    void frameChanged() {
        if (pending.compareAndSet(false, true)) postDelayed(sample, 300);
    }

    private void updateContrast() {
        if (size == 0) return;
        getLocationInWindow(origin);
        panel.getLocationInWindow(panelOrigin);
        int mask = lightDiscs;
        for (int i = 0; i < getChildCount(); i++) {
            View v = getChildAt(i);
            int x = origin[0] - panelOrigin[0] + v.getLeft() + size / 2;
            int y = origin[1] - panelOrigin[1] + v.getTop() + size / 2;
            int luma = panel.backdropLuma(x, y, size / 4);
            // Hysteresis keeps a grey or slowly changing background from flickering.
            if (luma < 0) continue;
            if (luma < 108) mask |= 1 << i;
            if (luma > 148) mask &= ~(1 << i);
        }
        if (mask != lightDiscs) {
            int changed = mask ^ lightDiscs;
            lightDiscs = mask;
            for (int i = 0; i < getChildCount(); i++) if ((changed & (1 << i)) != 0) tint(i);
        }
    }

    @Override protected void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        lightDiscs = ThemePrefs.isDark(getContext()) ? -1 : 0;
        applyTheme();
        requestApplyInsets();
        requestLayout();
    }

    @Override public void onVisibilityAggregated(boolean visible) {
        super.onVisibilityAggregated(visible);
        watching = visible;
        panel.watchBackdrop(this, visible);
        if (visible) {
            readDock();
            prefs.registerOnSharedPreferenceChangeListener(changes);
            lightDiscs = ThemePrefs.isDark(getContext()) ? -1 : 0;
            applyTheme();
            requestApplyInsets();
            requestLayout();
        } else {
            prefs.unregisterOnSharedPreferenceChangeListener(changes);
            removeCallbacks(sample);
            pending.set(false);
            tracking = dragging = false;
        }
    }

    @SuppressWarnings("deprecation")
    @Override public WindowInsets onApplyWindowInsets(WindowInsets insets) {
        int l = insets.getStableInsetLeft(), t = insets.getStableInsetTop();
        int r = insets.getStableInsetRight(), b = insets.getStableInsetBottom();
        DisplayCutout cut = Build.VERSION.SDK_INT >= 28 ? insets.getDisplayCutout() : null;
        if (cut != null) {
            l = Math.max(l, cut.getSafeInsetLeft());
            t = Math.max(t, cut.getSafeInsetTop());
            r = Math.max(r, cut.getSafeInsetRight());
            b = Math.max(b, cut.getSafeInsetBottom());
        }
        if (Build.VERSION.SDK_INT >= 29) {
            l = Math.max(l, insets.getSystemGestureInsets().left);
            r = Math.max(r, insets.getSystemGestureInsets().right);
        }
        int margin = dp(12);
        if (overlay != null && overlay.isShown()) t = Math.max(t, overlay.getBottom());
        setPadding(l + margin, t + margin, r + margin, b + margin);
        return insets;
    }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        int width = MeasureSpec.getSize(widthSpec), height = MeasureSpec.getSize(heightSpec);
        int count = Math.max(1, getChildCount());
        // Keep the two preferences independent. Default to rows on a wide screen.
        layout = QuickStyle.layout(prefs, width > height);
        // Two columns, two rows, one row, one column. Fit after cutout and gesture insets.
        columns = layout == 0 ? Math.min(2, count) : layout == 1 ? (count + 1) / 2 : layout == 2 ? count : 1;
        rows = (count + columns - 1) / columns;
        size = Math.max(1, Math.min(dp(style.size), Math.min(
                (width - getPaddingLeft() - getPaddingRight()) / columns,
                (height - getPaddingTop() - getPaddingBottom()) / rows)));
        int spec = MeasureSpec.makeMeasureSpec(size, MeasureSpec.EXACTLY);
        for (int i = 0; i < getChildCount(); i++) {
            View v = getChildAt(i);
            int inset = Math.round(size * .26f);
            v.setPadding(inset, inset, inset, inset);
            v.measure(spec, spec);
        }
        setMeasuredDimension(width, height);
    }

    private int maxX() { return Math.max(getPaddingLeft(), getWidth() - getPaddingRight() - columns * size); }
    private int maxY() { return Math.max(getPaddingTop(), getHeight() - getPaddingBottom() - rows * size); }

    @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
        if (!dragging) {
            left = (corner & 1) != 0 ? maxX() : getPaddingLeft();
            top = (corner & 2) != 0 ? maxY() : getPaddingTop();
        }
        for (int i = 0; i < getChildCount(); i++) {
            int x = left + size * (layout == 0 ? i / rows : i % columns);
            int y = top + size * (layout == 0 ? i % rows : i / columns);
            getChildAt(i).layout(x, y, x + size, y + size);
        }
        if (!dragging) updateContrast();
        if (announceLayout) {
            announceLayout = false;
            announceForAccessibility(getResources().getString(R.string.nav_layout_size, rows, columns));
        }
    }

    @Override public boolean onInterceptTouchEvent(MotionEvent e) {
        int action = e.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) {
            downX = e.getX();
            downY = e.getY();
            startX = left;
            startY = top;
            tracking = downX >= left && downX < left + columns * size
                    && downY >= top && downY < top + rows * size;
            dragging = false;
        } else if (tracking && action == MotionEvent.ACTION_POINTER_DOWN) {
            tracking = false;
            return true;
        } else if (tracking && action == MotionEvent.ACTION_MOVE) {
            float dx = e.getX() - downX, dy = e.getY() - downY;
            if (dx * dx + dy * dy > slop * slop) {
                // Android cancels the child's click or long press.
                dragging = true;
                move(dx, dy);
                return true;
            }
        }
        return false;
    }

    private void move(float dx, float dy) {
        left = Math.max(getPaddingLeft(), Math.min(maxX(), startX + Math.round(dx)));
        top = Math.max(getPaddingTop(), Math.min(maxY(), startY + Math.round(dy)));
        requestLayout();
    }

    @Override public boolean onTouchEvent(MotionEvent e) {
        if (!dragging) return super.onTouchEvent(e);
        int action = e.getActionMasked();
        if (action == MotionEvent.ACTION_MOVE || action == MotionEvent.ACTION_UP)
            move(e.getX() - downX, e.getY() - downY);
        if (action != MotionEvent.ACTION_MOVE) {
            if (action == MotionEvent.ACTION_UP) {
                if (maxX() > getPaddingLeft())
                    corner = (corner & 2) | (2 * left >= maxX() + getPaddingLeft() ? 1 : 0);
                if (maxY() > getPaddingTop())
                    corner = (corner & 1) | (2 * top >= maxY() + getPaddingTop() ? 2 : 0);
                prefs.edit().putInt(CORNER, corner).apply();
            }
            tracking = dragging = false;
            requestLayout();
        }
        return true;
    }
}
