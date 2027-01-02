#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Invoke only the exact quick actions exposed by the foreground phone panel."""
import os
import re
import select as io_select
import struct
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

PKG = "dev.idroid.panel"
MAIN = PKG + "/.MainActivity"
QUICK = PKG + ".GUEST_QUICK_ACTIONS"


def adb(*args, timeout=15):
    return subprocess.check_output(["adb", *args], timeout=timeout)


def shell(*args):
    return adb("shell", *args).decode().strip()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def foreground():
    focus = shell("dumpsys", "window", "windows")
    if "mCurrentFocus=Window" not in focus:
        focus = shell("dumpsys", "window")
    windows = [s for s in focus.splitlines() if "mCurrentFocus=Window" in s]
    require(len(windows) == 1 and (PKG + "/" + PKG + ".MainActivity}") in windows[0],
            "iDroid no tiene el foco exclusivo. Operación cancelada.")


def controls():
    time.sleep(.45)
    raw = adb("shell", "-tt", "uiautomator", "dump", "/dev/tty")
    xml = raw[raw.index(b"<hierarchy"):raw.index(b"</hierarchy>") + 12]
    nodes = list(ET.fromstring(xml).iter("node"))
    require(nodes and all(n.get("package") == PKG for n in nodes), "Panel no reconocido.")
    return nodes


def select(nodes, kind, labels, key="text"):
    matches = [n for n in nodes if n.get("class") == "android.widget." + kind
               and n.get(key) in labels and n.get("enabled") == "true"]
    require(len(matches) == 1, "No se pudo validar el control de iDroid.")
    return matches[0]


def press(node, hold=False, *, pin=False):
    match = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
    require(match and (not hold or node.get("long-clickable") == "true"), "Botón no disponible.")
    l, t, r, b = map(int, match.groups())
    require(l < r and t < b, "Botón sin área visible.")
    x, y = str((l + r) // 2), str((t + b) // 2)
    foreground()
    if hold or pin:
        shell("input", "swipe", x, y, x, y, "2800" if pin else "850")
    else:
        shell("input", "tap", x, y)


def panel():
    shell("am", "start", "-W", "--activity-single-top", "-n", MAIN, "-a", QUICK)


def generation():
    return shell("run-as", PKG, "stat", "-c", "%i:%Z", "files/panel.sock")


def restart():
    old = generation()
    require(re.fullmatch(r"\d+:\d+", old), "Invitado sin iniciar.")
    print("Reinicio del invitado iOS. Deja libre la pantalla un momento.", flush=True)
    panel()
    grid = controls()
    select(grid, "ImageButton", ("Inicio", "Home screen", "主屏幕"), "content-desc")
    press(select(grid, "ImageButton", ("Dormir o despertar iOS", "Sleep or wake iOS",
                                      "睡眠或唤醒 iOS"), "content-desc"), True)
    menu = controls()
    select(menu, "TextView", ("Más", "More", "更多"))
    press(select(menu, "TextView", ("Reiniciar iOS", "Restart iOS", "重启 iOS")))
    dialog = controls()
    question = select(dialog, "TextView", ("¿Reiniciar el sistema invitado iOS actual?",
                      "Restart the current iOS guest?", "重新启动当前 iOS 客体？"))
    require(question.get("resource-id") == "android:id/message" and old == generation(),
            "Se canceló el reinicio por un cambio de estado.")
    select(dialog, "Button", ("Cancelar", "Cancel", "取消"))
    accept = select(dialog, "Button", ("Aceptar", "OK", "确定"))
    # Recheck after navigating the menu, before changing priority or
    # accepting the restart. Also covers a direct invocation of this tool.
    guard = Path(__file__).resolve().parents[1] / "work" / "iauth-guard"
    if os.path.lexists(guard):
        subprocess.run(["bash", Path(__file__).with_name("iauth-guard.sh")],
                       check=True, timeout=12)
    if os.environ.get("IDROID_RELEASE_PANEL") == "1":
        # Drop the inherited protection only after validating the restart
        # dialog. A launchd fork must not pass -1000 to the whole guest.
        subprocess.run([sys.executable, "-B", Path(__file__).with_name("x6878-memory.py"),
                        "--prepare-restart", "--wait", "4"], check=True)
        require(old == generation(), "La sesión de iOS ya cambió.")
    press(accept)
    for _ in range(60):
        time.sleep(1)
        try:
            new = generation()
        except subprocess.CalledProcessError:
            continue
        if re.fullmatch(r"\d+:\d+", new) and new != old:
            print("Nueva sesión de iOS detectada.", old, "→", new, flush=True)
            return
    raise ValueError("No se confirmó una sesión nueva. No se repetirá el reinicio.")


def panel_frame(read):
    """Read a single uncompressed frame from an input-free panel client."""
    for _ in range(64):
        tag, w, h, _generation = struct.unpack("<4sIII", read(16))
        if tag == b"IDSR":
            continue
        if tag == b"IDPW":
            require(w, "La pantalla de iOS está apagada.")
            continue
        require(tag == b"IDFB" and 0 < w <= 8192 and 0 < h <= 8192 and w*h <= 4096*2160,
                "Trama de iOS inválida.")
        return w, h, read(w*h*4)
    raise ValueError("El panel no envió imagen.")


def guest_png():
    # Do not subscribe to cursor, input, or the direct GPU display. The server
    # sends its current guest image on connection even if no one is touching it.
    session = generation()
    with subprocess.Popen(["adb", "exec-out", "run-as", PKG, "toybox", "nc", "-U",
                           "-W", "2", "-q", "1", "files/panel.sock"],
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as peer:
        deadline = time.monotonic() + 6
        def read(size):
            out = bytearray()
            while len(out) < size:
                remaining = deadline - time.monotonic()
                require(remaining > 0 and io_select.select([peer.stdout], [], [], remaining)[0],
                        "El panel no respondió a tiempo.")
                data = os.read(peer.stdout.fileno(), min(size - len(out), 262144))
                require(data, "Trama de iOS incompleta.")
                out.extend(data)
            return out

        try:
            w, h, frame = panel_frame(read)
        finally:
            peer.stdout.close()
            if peer.poll() is None:
                peer.terminate()  # Only the short-lived local adb client we started.
    require(generation() == session, "La sesión de iOS cambió.")

    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(data, zlib.crc32(kind))))

    # The panel's fourth byte is unused on some scanouts. Publish opaque pixels.
    frame[3::4] = b"\xff" * (w*h)
    compressed = zlib.compressobj(2)
    rows = [compressed.compress(b"\0" + frame[i:i+w*4]) for i in range(0, len(frame), w*4)]
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", b"".join(rows) + compressed.flush()) + chunk(b"IEND", b""))


def capture(guest=False):
    foreground()
    data = guest_png() if guest else adb("exec-out", "screencap", "-p")
    foreground()
    require(data.startswith(b"\x89PNG\r\n\x1a\n") and data.endswith(b"IEND\xaeB`\x82"), "Captura incompleta.")
    dest = Path(__file__).resolve().parents[1] / "build/infinix-16/capturas"
    dest.mkdir(parents=True, exist_ok=True, mode=0o700)
    name = dest / (("ios-" if guest else "idroid-") + str(time.time_ns()) + ".png")
    with name.open("xb") as out:
        out.write(data)
    print(name)


def shortcut(action):
    foreground()
    panel()
    grid = controls()
    select(grid, "ImageButton", ("Inicio", "Home screen", "主屏幕"), "content-desc")
    commands = {
        "i": ("Inicio", "Home screen", "主屏幕"),
        "s": ("Selector de apps", "App Switcher", "多任务"),
        "p": ("Salir del modo VIP iOS", "Modo VIP iOS", "iOS VIP mode",
              "Leave iOS VIP mode", "iOS 专注模式", "退出 iOS 专注模式"),
        "b": ("Centro de control", "Control Center", "控制中心"),
    }
    landscape = ("Poner en horizontal", "Switch to landscape", "切换至横屏")
    portrait = ("Poner en vertical", "Switch to portrait", "切换至竖屏")
    separate = any(n.get("content-desc") in landscape + portrait for n in grid)
    if action in commands:
        press(select(grid, "ImageButton", commands[action], "content-desc"), pin=action == "p" and separate)
        return
    locked = ("Desbloquear rotación", "Unlock rotation", "解除旋转锁定")
    lock = select(grid, "ImageButton", locked + ("Bloquear rotación", "Lock rotation", "锁定旋转"),
                  "content-desc")
    bounds = re.fullmatch(r"\[0,0\]\[(\d+),(\d+)\]", grid[0].get("bounds", ""))
    require(bounds, "Orientación de la ventana desconocida.")
    width, height = map(int, bounds.groups())
    if separate and action in ("h", "v"):
        axis = select(grid, "ImageButton", landscape + portrait, "content-desc")
        wide = axis.get("content-desc") in portrait
        if (action == "h") != wide:
            press(axis)
        elif action == "v" and lock.get("content-desc") not in locked:
            if width > height:
                press(axis)
                # Do not assume the grid stayed in place across the turn.
                axis = select(controls(), "ImageButton", portrait, "content-desc")
                press(axis)
            else:
                press(lock)
        return
    change_axis = action != "a" and (width > height) != (action == "h")
    if change_axis or (lock.get("content-desc") in locked) == (action == "a"):
        press(lock, change_axis)


def main(action):
    require(os.getenv("ANDROID_SERIAL") and "X6878" in shell("getprop", "ro.product.model"),
            "Selecciona el X6878 con ANDROID_SERIAL.")
    if action == "reiniciar":
        restart()
    elif action in ("captura", "captura-ios"):
        capture(action == "captura-ios")
    elif action == "panel":
        panel()
    elif action in ("h", "v", "a", "i", "s", "p", "b"):
        shortcut(action)
    else:
        raise ValueError("Acción desconocida.")


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main(sys.argv[1] if len(sys.argv) == 2 else "")
    except (ValueError, OSError, subprocess.SubprocessError, ET.ParseError) as error:
        sys.exit("iDroid · " + str(error))
