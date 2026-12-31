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
    GUIDE("Tap the pin for full screen. Tap the rotation lock to hold the current orientation. Tap again to undo. Hold the lock to switch portrait and landscape. Forward needs app support. Tap power for sleep or wake, hold for more options.",
            "Toca la chincheta para ver solo iOS o el candado para fijar el giro. Otro toque los desactiva. Mantén el candado para cambiar entre vertical y horizontal. Adelante depende de la app. El botón de encendido duerme o despierta iOS. Mantenlo pulsado para ver más opciones.",
            "轻点图钉全屏显示，轻点锁固定方向。再次轻点即可取消。长按锁切换横竖屏。前进功能需要应用支持。轻点电源键睡眠或唤醒，长按查看更多选项。"),
    CAPTURE("Take screenshot", "Capturar pantalla", "截屏"),
    ROTATION("Lock rotation", "Bloquear rotación", "锁定旋转"),
    VIP("iOS VIP mode", "Modo VIP iOS", "iOS 专注模式"),
    VIP_EXIT("Leave iOS VIP mode", "Salir del modo VIP iOS", "退出 iOS 专注模式"),
    UNLOCK("Unlock rotation", "Desbloquear rotación", "解除旋转锁定"),
    ROTATION_HINT("Tap to lock or unlock. Hold to switch portrait and landscape.",
            "Toca para bloquear o desbloquear. Mantén pulsado para cambiar entre vertical y horizontal.",
            "轻点锁定或解锁，长按切换横竖屏。"),
    VIP_DETAIL("Hide Android bars and FPS. Tap the pin again to restore your view. An edge swipe can temporarily reveal the bars.",
            "Oculta las barras de Android y los FPS. Vuelve a tocar la chincheta para restaurar la vista. Un gesto desde el borde puede mostrar las barras temporalmente.",
            "隐藏 Android 系统栏和帧率。再次轻点即可恢复。从边缘滑动仍可暂时显示系统栏。"),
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
