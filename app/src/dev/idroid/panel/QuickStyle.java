// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.TextView;

/** Shared appearance for the floating menu and its settings page. */
final class QuickStyle {
    private static final String LAYOUT = "quick-actions-layout";
    private static final String WIDE_LAYOUT = "quick-actions-layout-wide";
    private static final String SIZE = "quick-actions-size", COLOR = "quick-actions-color";
    private static final String OPACITY = "quick-actions-opacity";
    private static final int MIN_SIZE = 40, MAX_SIZE = 60, MIN_OPACITY = 65;
    private static final int[] INK = {0xff121419, 0xff103974, 0xff054635, 0xff42246b, 0xff711b3e};
    private static final int[] PALE = {0xfff7f8fa, 0xffcfe5ff, 0xffbaf5df, 0xffe6d6ff, 0xffffd2e3};
    private static final QuickLabel[] COLORS = {QuickLabel.GRAPHITE, QuickLabel.BLUE,
            QuickLabel.GREEN, QuickLabel.PURPLE, QuickLabel.ROSE};
    // Row count first, matching the accessibility announcement in QuickButton.
    private static final String[] LAYOUTS = {QuickPanel.dimensions(0), QuickPanel.dimensions(1),
            QuickPanel.dimensions(2), QuickPanel.dimensions(3)};

    private int layout, opacity, color;
    int size;
    private QuickButton preview;

    static String layoutKey(boolean wide) { return wide ? WIDE_LAYOUT : LAYOUT; }

    static int layout(SharedPreferences prefs, boolean wide) {
        int portrait = prefs.getInt(LAYOUT, 0) & 3;
        return wide ? prefs.getInt(WIDE_LAYOUT, portrait < 2 ? 1 : 2) & 3 : portrait;
    }

    QuickStyle(SharedPreferences prefs) {
        size = Math.min(MAX_SIZE, Math.max(MIN_SIZE, prefs.getInt(SIZE, 48)));
        opacity = Math.min(100, Math.max(MIN_OPACITY, prefs.getInt(OPACITY, 84)));
        color = Math.min(INK.length - 1, Math.max(0, prefs.getInt(COLOR, 0)));
    }

    static boolean changed(String key) {
        return key == null || SIZE.equals(key) || OPACITY.equals(key) || COLOR.equals(key)
                || LAYOUT.equals(key) || WIDE_LAYOUT.equals(key);
    }

    private void save(SharedPreferences prefs, String layoutKey) {
        SharedPreferences.Editor edits = prefs.edit();
        if (layoutKey != null) edits.putInt(layoutKey, layout);
        edits.putInt(SIZE, size).putInt(COLOR, color).putInt(OPACITY, opacity).apply();
    }

    int fill(boolean dark) {
        return ((dark ? PALE[color] : INK[color]) & 0xffffff) | (Math.round(255f * opacity / 100) << 24);
    }

    static void choose(Context c, SharedPreferences prefs) {
        QuickStyle style = new QuickStyle(prefs);
        boolean wide = c.getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
        style.layout = layout(prefs, wide);
        LinearLayout body = new LinearLayout(c);
        body.setOrientation(LinearLayout.VERTICAL);
        style.choices(body, false);
        style.label(body, QuickLabel.COLOR.in(c));
        style.choices(body, true);
        style.slider(body, QuickLabel.SIZE, MIN_SIZE, MAX_SIZE, style.size, " dp");
        style.slider(body, QuickLabel.OPACITY, MIN_OPACITY, 100, style.opacity, " %");
        Dialogs.builder(c).setTitle(R.string.nav_layout)
                .setView(body)
                .setNegativeButton(android.R.string.cancel, null)
                .setPositiveButton(android.R.string.ok, (d, which) -> style.save(prefs, layoutKey(wide))).show();
    }

    /** A small palette opposite the controls. Keep touches local and commit once on dismissal. */
    static View editor(QuickButton menu, SharedPreferences prefs, Runnable dismiss) {
        Context c = menu.getContext();
        QuickStyle style = new QuickStyle(prefs);
        style.preview = menu;
        LinearLayout body = new LinearLayout(c);
        body.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(c, 10);
        body.setPadding(pad, pad, pad, pad);
        body.setClickable(true);
        GradientDrawable plate = new GradientDrawable();
        plate.setCornerRadius(dp(c, 24));
        plate.setColor(ThemePrefs.isDark(c) ? 0xf522252d : 0xf5f8f9fc);
        plate.setStroke(Math.max(1, dp(c, 1) / 2), ThemePrefs.line(c));
        body.setBackground(plate);
        body.setElevation(dp(c, 7));
        style.choices(body, true);
        style.slider(body, QuickLabel.SIZE, MIN_SIZE, MAX_SIZE, style.size, "");
        style.slider(body, QuickLabel.OPACITY, MIN_OPACITY, 100, style.opacity, "");
        FrameLayout shield = new FrameLayout(c) {
            @Override protected void onMeasure(int w, int h) {
                setPadding(menu.getPaddingLeft(), menu.getPaddingTop(),
                        menu.getPaddingRight(), menu.getPaddingBottom());
                FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams)body.getLayoutParams();
                lp.gravity = menu.editorGravity();
                lp.width = Math.min(dp(c, 226), Math.max(1,
                        MeasureSpec.getSize(w) - getPaddingLeft() - getPaddingRight()));
                super.onMeasure(w, h);
            }

            @Override protected void onDetachedFromWindow() {
                style.save(prefs, null);
                super.onDetachedFromWindow();
            }
        };
        shield.setOnClickListener(v -> dismiss.run());
        shield.addView(body, FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT);
        return shield;
    }

    private static int dp(Context c, int dp) {
        return Math.round(c.getResources().getDisplayMetrics().density * dp);
    }

    private TextView label(LinearLayout body, String name) {
        Context c = body.getContext();
        TextView label = new TextView(c);
        label.setText(name);
        label.setTextSize(15);
        label.setTextColor(ThemePrefs.textPrimary(c));
        label.setPadding(dp(c, 4), dp(c, 14), dp(c, 4), dp(c, 6));
        body.addView(label);
        return label;
    }

    private void slider(LinearLayout body, QuickLabel title, int min, int max, int value, String unit) {
        Context c = body.getContext();
        String name = title.in(c);
        TextView label = preview == null ? label(body, name + "   " + value + unit) : null;
        SeekBar bar = new SeekBar(new android.view.ContextThemeWrapper(c, android.R.style.Theme_Material));
        android.content.res.ColorStateList tint = android.content.res.ColorStateList.valueOf(ThemePrefs.accent(c));
        bar.setProgressTintList(tint);
        bar.setThumbTintList(tint);
        bar.setProgressBackgroundTintList(android.content.res.ColorStateList.valueOf(ThemePrefs.line(c)));
        bar.setMin(min);
        bar.setMax(max);
        bar.setProgress(value);
        bar.setContentDescription(name);
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar s, int n, boolean fromUser) {
                if (title == QuickLabel.SIZE) size = n;
                else opacity = n;
                if (preview != null) preview.preview(QuickStyle.this);
                else label.setText(name + "   " + n + unit);
            }
            @Override public void onStartTrackingTouch(SeekBar s) { }
            @Override public void onStopTrackingTouch(SeekBar s) { }
        });
        if (preview == null) {
            body.addView(bar, LinearLayout.LayoutParams.MATCH_PARENT, dp(c, 42));
        } else {
            LinearLayout row = new LinearLayout(c);
            row.setGravity(Gravity.CENTER_VERTICAL);
            body.addView(row, LinearLayout.LayoutParams.MATCH_PARENT, dp(c, 42));
            ImageView icon = new ImageView(c);
            icon.setImageDrawable(new QuickIcon(title == QuickLabel.SIZE ? QuickIcon.Kind.SIZE : QuickIcon.Kind.OPACITY));
            icon.setColorFilter(ThemePrefs.textPrimary(c));
            icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
            int pad = dp(c, 8);
            icon.setPadding(pad, pad, pad, pad);
            row.addView(icon, dp(c, 38), dp(c, 38));
            row.addView(bar, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1));
        }
    }

    private void choices(LinearLayout body, boolean colors) {
        Context c = body.getContext();
        LinearLayout row = new LinearLayout(c);
        body.addView(row);
        for (int i = 0; i < (colors ? COLORS.length : LAYOUTS.length); i++) {
            final int index = i;
            Button b = new Button(c, null, 0);
            b.setTextSize(colors ? 20 : 13);
            b.setGravity(Gravity.CENTER);
            b.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            b.setMinWidth(0);
            b.setPadding(0, 0, 0, 0);
            b.setContentDescription(colors ? COLORS[i].in(c) : LAYOUTS[i]);
            b.setOnClickListener(v -> {
                if (colors) color = index;
                else layout = index;
                highlight(row, colors);
                if (preview != null) preview.preview(QuickStyle.this);
            });
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, dp(c, preview == null ? 48 : 36), 1);
            p.leftMargin = p.rightMargin = dp(c, 2);
            row.addView(b, p);
        }
        highlight(row, colors);
    }

    private void highlight(LinearLayout row, boolean colors) {
        Context c = row.getContext();
        boolean dark = ThemePrefs.isDark(c);
        for (int i = 0; i < row.getChildCount(); i++) {
            Button b = (Button)row.getChildAt(i);
            boolean selected = i == (colors ? color : layout);
            b.setSelected(selected);
            b.setText(colors ? (selected && preview == null ? "✓" : "") : LAYOUTS[i]);
            GradientDrawable shape = new GradientDrawable();
            shape.setCornerRadius(dp(c, colors ? 18 : 12));
            shape.setColor(colors ? (dark ? PALE[i] : INK[i])
                    : selected ? ThemePrefs.accent(c) : ThemePrefs.inputFill(c));
            b.setTextColor(colors ? (dark ? Color.BLACK : Color.WHITE)
                    : selected ? ThemePrefs.onAccent(c) : ThemePrefs.textPrimary(c));
            if (preview != null && selected)
                shape.setStroke(dp(c, 3), dark ? Color.WHITE : ThemePrefs.accent(c));
            b.setBackground(shape);
        }
    }
}
