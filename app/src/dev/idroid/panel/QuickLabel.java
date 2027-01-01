// SPDX-License-Identifier: GPL-3.0-or-later
package dev.idroid.panel;

import android.content.Context;

/** New panel-only labels, using the activity's app language. The installed resource table is unchanged. */
enum QuickLabel {
    FORWARD("Forward", "Adelante", "前进"),
    POWER("Sleep or wake iOS", "Dormir o despertar iOS", "睡眠或唤醒 iOS"),
    ACTIONS("Home, app switcher, Control Center, screenshot and navigation",
            "Inicio, selector de apps, Centro de control, captura y navegación",
            "主屏幕、应用切换器、控制中心、截屏和导航"),
    CAPTURE("Take screenshot", "Capturar pantalla", "截屏"),
    ROTATION("Lock rotation", "Bloquear rotación", "锁定旋转"),
    VIP("iOS VIP mode", "Modo VIP iOS", "iOS 专注模式"),
    VIP_EXIT("Leave iOS VIP mode", "Salir del modo VIP iOS", "退出 iOS 专注模式"),
    UNLOCK("Unlock rotation", "Desbloquear rotación", "解除旋转锁定"),
    STYLE_HINT("Tap the grid to switch layouts. Hold it to change color, size and opacity.",
            "Toca la cuadrícula para cambiar el formato. Mantenla pulsada para ajustar color, tamaño y opacidad.",
            "轻点网格切换布局，长按可调整颜色、大小和不透明度。"),
    SIZE("Button size", "Tamaño de botón", "按钮大小"),
    OPACITY("Opacity", "Opacidad", "不透明度"),
    COLOR("Color", "Color", "颜色"),
    GRAPHITE("Graphite", "Grafito", "石墨色"),
    BLUE("Blue", "Azul", "蓝色"),
    GREEN("Green", "Verde", "绿色"),
    PURPLE("Purple", "Violeta", "紫色"),
    ROSE("Rose", "Rosa", "粉色"),
    MORE("More", "Más", "更多");

    private final String en, es, zh;

    QuickLabel(String en, String es, String zh) {
        this.en = en;
        this.es = es;
        this.zh = zh;
    }

    String in(Context c) {
        switch (c.getResources().getConfiguration().getLocales().get(0).getLanguage()) {
            case "es": return es;
            case "zh": return zh;
            default: return en;
        }
    }
}
