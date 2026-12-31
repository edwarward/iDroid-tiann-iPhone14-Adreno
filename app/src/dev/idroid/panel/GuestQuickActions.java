// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.app.Dialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageButton;
import android.widget.ImageView;

/** The handle and menu share the panel's window, including its bar policy and input focus. */
final class GuestQuickActions {
    static final String ACTION = "dev.idroid.panel.GUEST_QUICK_ACTIONS";
    private final MainActivity activity;
    private final PanelView panel;
    private final PerformanceOverlay overlay;
    private final SharedPreferences prefs;
    private final SharedPreferences.OnSharedPreferenceChangeListener changed = (p, key) -> {
        if (QuickButton.ENABLED.equals(key) || MainActivity.GUEST_FULLSCREEN.equals(key)) updateButton();
    };
    private QuickButton floating, menu;
    private View editor;
    private Dialog options;
    private boolean active, restarting;

    GuestQuickActions(MainActivity activity, PanelView panel, PerformanceOverlay overlay) {
        this.panel = panel;
        this.overlay = overlay;
        this.activity = activity;
        prefs = activity.getSharedPreferences("panel", Context.MODE_PRIVATE);
    }

    void setActive(boolean active) {
        this.active = active;
        if (active) prefs.registerOnSharedPreferenceChangeListener(changed);
        else {
            prefs.unregisterOnSharedPreferenceChangeListener(changed);
            closeEditor();
            close();
            if (options != null) options.dismiss();
        }
        updateButton();
    }

    private void updateButton() {
        boolean show = active && !restarting && menu == null
                && (prefs.getBoolean(QuickButton.ENABLED, false) || activity.isGuestFullscreen());
        if (show && floating == null) {
            floating = new QuickButton(activity, prefs, panel, overlay, this::show, panel::home);
            floating.attach(activity.findViewById(android.R.id.content));
        }
        if (floating != null) floating.setVisibility(show ? View.VISIBLE : View.GONE);
    }

    boolean isOpen() { return menu != null; }

    private boolean closeEditor() {
        if (editor == null) return false;
        ((ViewGroup)editor.getParent()).removeView(editor);
        editor = null;
        return true;
    }

    boolean close() {
        if (closeEditor()) return true;
        if (menu == null) return false;
        ((ViewGroup)menu.getParent()).removeView(menu);
        menu = null;
        updateButton();
        if (floating != null && floating.isShown() && !floating.isInTouchMode()) floating.getChildAt(0).requestFocus();
        return true;
    }

    private ImageButton add(int icon, String label) {
        ImageButton b = new ImageButton(activity, null, 0);
        b.setContentDescription(label);
        if (icon != 0) b.setImageResource(icon);
        b.setScaleType(ImageView.ScaleType.FIT_CENTER);
        menu.addView(b);
        return b;
    }

    private ImageButton button(int icon, String label, Runnable action) {
        ImageButton b = add(icon, label);
        b.setOnClickListener(v -> {
            // Check at tap time. The guest can finish booting while this grid is open.
            if (panel.canStartShortcut() && close()) action.run();
        });
        return b;
    }

    private ImageButton glyph(QuickIcon.Kind icon, String label, Runnable action) {
        ImageButton b = button(0, label, action);
        b.setImageDrawable(new QuickIcon(icon));
        return b;
    }

    static void chooseLayout(Context context, SharedPreferences prefs) {
        QuickStyle.choose(context, prefs);
    }

    void show() {
        if (restarting || menu != null || activity.isFinishing()) return;
        menu = new QuickButton(activity, prefs, panel, overlay);
        menu.setOnClickListener(v -> close());
        button(R.drawable.nav_home, activity.getString(R.string.nav_home), panel::home);
        button(R.drawable.ic_tray_back, activity.getString(R.string.nav_back), panel::quickBack);
        button(R.drawable.ic_tray_switcher, activity.getString(R.string.nav_switcher), panel::appSwitcher);
        glyph(QuickIcon.Kind.CONTROL, activity.getString(R.string.nav_control), panel::controlCenter);
        ImageButton lock = add(0, QuickLabel.ROTATION.in(activity));
        lock.setImageDrawable(new QuickIcon(QuickIcon.Kind.ROTATION));
        if (android.os.Build.VERSION.SDK_INT >= 30) lock.setStateDescription(QuickLabel.ROTATION_HINT.in(activity));
        lock.setOnClickListener(v -> {
            int current = panel.getWidth() > panel.getHeight() ? 2 : 1;
            activity.setPanelRotation(activity.panelRotation() == 0 ? current : 0);
            updateRotation(lock);
        });
        lock.setOnLongClickListener(v -> {
            activity.setPanelRotation(panel.getWidth() > panel.getHeight() ? 1 : 2);
            updateRotation(lock);
            return true;
        });
        updateRotation(lock);

        ImageButton grid = add(R.drawable.nav_layout, QuickLabel.STYLE_HINT.in(activity));
        grid.setOnClickListener(v -> menu.nextLayout());
        grid.setOnLongClickListener(v -> {
            if (menu != null && editor == null) {
                editor = QuickStyle.editor(menu, prefs, this::closeEditor);
                ((ViewGroup)menu.getParent()).addView(editor, ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT);
            }
            return true;
        });
        ImageButton forward = button(R.drawable.ic_tray_back, QuickLabel.FORWARD.in(activity), panel::forward);
        forward.setScaleX(-1);
        ImageButton vip = add(R.drawable.nav_pin, QuickLabel.VIP.in(activity));
        vip.setOnClickListener(v -> {
            activity.toggleGuestFullscreen();
            updateVip(vip);
            menu.requestApplyInsets();
        });
        updateVip(vip);
        glyph(QuickIcon.Kind.CAPTURE, QuickLabel.CAPTURE.in(activity), panel::screenshot);
        ImageButton power = add(R.drawable.nav_restart, QuickLabel.POWER.in(activity));
        power.setOnClickListener(v -> {
            if (close()) panel.toggleScreen();
        });
        power.setOnLongClickListener(v -> {
            close();
            more();
            return true;
        });
        menu.attach(activity.findViewById(android.R.id.content));
        updateButton();
        if (!menu.isInTouchMode()) menu.requestFocus();
    }

    private void updateRotation(ImageButton button) {
        boolean locked = activity.panelRotation() != 0;
        menu.select(button, locked);
        button.setContentDescription((locked ? QuickLabel.UNLOCK : QuickLabel.ROTATION).in(activity));
    }

    private void updateVip(ImageButton button) {
        boolean vip = activity.isGuestFullscreen();
        menu.select(button, vip);
        String label = (vip ? QuickLabel.VIP_EXIT : QuickLabel.VIP).in(activity);
        button.setContentDescription(label);
    }

    /** Keep administrative and optional Watch actions out of the ten daily controls. */
    private void more() {
        String[] items = {activity.getString(R.string.settings_title), activity.getString(R.string.boot_restart),
                activity.getString(R.string.companion_open), activity.getString(R.string.companion_remote)};
        if (!WatchActivity.available(activity)) items = java.util.Arrays.copyOf(items, 2);
        options = Dialogs.builder(activity).setTitle(QuickLabel.MORE.in(activity))
                .setItems(items, (dialog, which) -> {
                    switch (which) {
                        case 0:
                            activity.unpinIfPinned();
                            activity.startActivity(new Intent(activity, SettingsActivity.class)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                            break;
                        case 1:
                            options = Dialogs.danger(Dialogs.builder(activity)
                                    .setMessage(Kernel.companionRunning(activity)
                                            ? R.string.companion_restart : R.string.nav_confirm_restart)
                                    .setNegativeButton(android.R.string.cancel, null)
                                    .setPositiveButton(android.R.string.ok, (d, w) -> restart()).show());
                            break;
                        case 2:
                            activity.unpinIfPinned();
                            activity.startActivity(new Intent(activity, WatchActivity.class));
                            break;
                        case 3: CompanionRemote.show(activity, Device.WATCH); break;
                    }
                }).setNegativeButton(android.R.string.cancel, null).show();
    }

    private void restart() {
        if (restarting) return;
        restarting = true;
        updateButton();
        Context app = activity.getApplicationContext();
        new Thread(() -> {
            Kernel.restartPhone(app);
            activity.runOnUiThread(() -> {
                if (!activity.isFinishing() && !activity.isDestroyed()) activity.recreate();
            });
        }, "restart guest").start();
    }
}
