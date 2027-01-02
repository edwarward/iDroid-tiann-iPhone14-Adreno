#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Scope the X6878 LMKD trial to a single connected Run."""
from datetime import datetime
import hashlib
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import threading

ROOT = Path(__file__).resolve().parents[1]
STOP = threading.Event()
FOREGROUND = threading.Event()
# Keep the watchdog in Android's shell. An EOF, missing heartbeat, different
# panel or external override ends this lease even if the host disappears.
PROBE = r"""
a=persist.device_config.lmkd_native.swap_util_max
b=persist.device_config.lmkd_native.swap_free_low_percentage
# These are two different pressure signals. Leave the 5% low-swap
# threshold and PSI, thermal and critical watermarks in effect. Never
# allocate dummy pages to raise the displayed utilisation.
util=100
low=5
matches() {
    [ "$(pidof -s dev.idroid.panel)" = "$pid" ] &&
    [ "$(stat -c '%i:%Z' /data/user/0/dev.idroid.panel/files/panel.sock)" = "$session" ] &&
    [ "$(getprop init.svc.lmkd)" = running ]
}
[ "$(id -u)" = 0 ] && [ "$(getprop ro.product.model)" = "Infinix X6878" ] &&
    [ "$(getprop ro.lmk.swap_util_max)" = 77 ] && matches || exit 3
baseline() { [ -z "$(getprop "$a")$(getprop "$b")$(getprop lmkd.reinit)" ]; }
baseline || exit 3
"""
WATCH = r"""
applied_a=0 applied_b=0
restore() {
    trap - EXIT INT HUP TERM
    if [ "$applied_b" = 1 ] && [ "$(getprop "$b")" = "$low" ]; then setprop "$b" ""; fi
    if [ "$applied_a" = 1 ] && [ "$(getprop "$a")" = "$util" ]; then setprop "$a" ""; fi
    sleep 1
    baseline && echo RESTORED || { echo REVIEW; exit 2; }
}
trap restore EXIT
trap 'exit 2' HUP INT TERM
applied_a=1
setprop "$a" "$util" || exit 2
[ -z "$(getprop "$b")" ] || exit 2
applied_b=1
setprop "$b" "$low" || exit 2
sleep 1
active() { [ "$(getprop "$a")" = "$util" ] && [ "$(getprop "$b")" = "$low" ]; }
matches && active || exit 2
echo ACTIVE
misses=0
while read -r -t 12 pulse; do
    matches && active || break
    case "$pulse" in
        live) ;;
        foreground)
            # After a successful Ctrl+C the display can close independently.
            # Release on guest change, EOF or sustained loss of foreground.
            if dumpsys activity activities 2>/dev/null | grep -E '(topResumedActivity|mResumedActivity).*dev[.]idroid[.]panel/' >/dev/null; then
                misses=0
            else
                misses=$((misses + 1))
                [ "$misses" -lt 3 ] || break
            fi ;;
        *) break ;;
    esac
done
"""


def main(session, pid):
    if not (ROOT / "work/x6878-perfil-local").is_file():
        return 0
    if not re.fullmatch(r"[0-9]+:[0-9]+", session) or not re.fullmatch(r"[1-9][0-9]*", pid):
        return 2
    parent = os.getppid()
    if os.getpgrp() != os.getpid():
        os.setsid()
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    signal.signal(signal.SIGUSR1, lambda *_: FOREGROUND.set())
    signal.signal(signal.SIGTERM, lambda *_: STOP.set())
    adb = ["adb", "shell", "-T"]
    pre = f"pid={pid}\nsession={session}\n" + PROBE
    # A previous foreground lease may still be releasing its two values
    # on a socket change. Never overwrite an external policy.
    for _ in range(3):
        check = subprocess.run(adb + [pre], stdin=subprocess.DEVNULL, timeout=8)
        if check.returncode != 3 or STOP.wait(1.6):
            break
    if check.returncode == 3:
        print("Se conserva la política actual de lmkd.")
        return 0
    check.check_returncode()
    folder = ROOT / "work/backups" / datetime.now().strftime("%Y%m%d_%H%M%S") / "lmkd"
    folder.mkdir(mode=0o700, parents=True, exist_ok=False)
    original = b"swap_util_max=\nswap_free_low_percentage=\nlmkd.reinit=\nro.lmk.swap_util_max=77\n"
    with (folder / "before.txt").open("xb") as f:
        f.write(original)
    with (folder / "before.sha256").open("x") as f:
        f.write(hashlib.sha256(original).hexdigest() + "  before.txt\n")
    print("LMKD temporal 100/5, respaldo", folder.relative_to(ROOT), flush=True)
    if STOP.is_set() or os.getppid() != parent:
        return 0
    child = subprocess.Popen(adb + [pre + WATCH], stdin=subprocess.PIPE,
                             start_new_session=True)
    try:
        beat = 0
        while not STOP.is_set() and child.poll() is None:
            if not FOREGROUND.is_set() and os.getppid() != parent:
                break
            # Check visibility every nine seconds, keeping the ADB timeout short.
            pulse = FOREGROUND.is_set() and beat % 3 == 0
            child.stdin.write(b"foreground\n" if pulse else b"live\n")
            beat += 1
            child.stdin.flush()
            STOP.wait(3)
    except BrokenPipeError:
        pass
    finally:
        try:
            child.stdin.close()
        except BrokenPipeError:
            pass
        child.wait(timeout=16)
    return child.returncode


if __name__ == "__main__":
    os.umask(0o077)
    try:
        sys.exit(main(*sys.argv[1:]))
    except (OSError, subprocess.SubprocessError) as error:
        sys.exit("Revisar lmkd: " + str(error))
