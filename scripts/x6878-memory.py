#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Transactional, per-boot X6878 memory profile. Only use an already-root ADB shell."""
import argparse
import datetime
import hashlib
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
VM = {"swappiness": "100", "page-cluster": "0", "vfs_cache_pressure": "100",
      "watermark_scale_factor": "20", "min_ttl_ms": "1000", "swap": "max"}
ADJ = {"launchd": "-350", "SpringBoard": "-350", "backboardd": "-350",
       "gpu": "-1000", "panel": "-1000"}
# Protect panel and gpu first once SpringBoard/backboardd are already up, so
# lmkd cannot kill the panel mid-transaction while VM knobs are being written.
TARGET = {"panel": ADJ["panel"], "gpu": ADJ["gpu"], **VM,
          "launchd": ADJ["launchd"], "SpringBoard": ADJ["SpringBoard"],
          "backboardd": ADJ["backboardd"]}

# Use comm for the guest role. All libikernel children inherit the launchd argv.
# Refuse a second phone, a Mac guest or a stale PID rather than guessing by name.
COMMON = r"""
set -f
skip() { echo "SKIP $1"; exit 0; }
[ "$(getprop ro.product.model)" = 'Infinix X6878' ] || skip modelo
echo "LMKD $(getprop persist.device_config.lmkd_native.swap_util_max) $(getprop persist.device_config.lmkd_native.swap_free_low_percentage)"
[ "$(id -u)" = 0 ] || skip sin-root
pkg=dev.idroid.panel
uid=$(stat -c %u /data/user/0/$pkg) || skip paquete
[ "$uid" -ge 10000 ] || skip uid
panel=$(pidof -s "$pkg") || skip esperando
apk=$(pm path "$pkg" | sed -n 's|^package:\(.*\)/base.apk$|\1|p')
[ -n "$apk" ] || skip paquete
group=/apps/uid_${uid}/pid_$panel
cg=/sys/fs/cgroup$group
[ -r "$cg/cgroup.procs" ] || skip cgroup
read -r boot </proc/sys/kernel/random/boot_id || skip boot

# Pin /proc/PID via cwd during the final comparison and write. If that process
# exits, relative lookups fail instead of opening a reused PID's score file.
identify() {
    [ "$(stat -c %u .)" = "$uid" ] && grep -qx "0::$group" cgroup || return 1
    read -r line <stat || return 1
    read -r comm <comm || return 1
    set -- ${line##*) }
    [ "$#" -ge 20 ] || return 1
    start=${20}
    case "$role" in
        panel) [ "$pid" = "$panel" ] && [ "$(tr '\000' '\n' <cmdline | head -1)" = "$pkg" ] ;;
        gpu) [ "$2" = "$panel" ] && [ "$(readlink exe)" = "$apk/lib/arm64/libgpuhost.so" ] ;;
        launchd|SpringBoard|backboardd)
            [ "$comm" = "$role" ] && [ "$(readlink exe)" = "$apk/lib/arm64/libikernel.so" ] || return 1
            if [ "$role" = launchd ]; then
                [ "$2" = "$panel" ] && tr '\000' '\n' <cmdline | grep -qx /sbin/launchd
            else
                [ "$2" = "$launch" ]
            fi ;;
        *) return 1 ;;
    esac
}
location() {
    role=$1 pid=$2 expected=$3
    case "$role" in
        swappiness|page-cluster|vfs_cache_pressure|watermark_scale_factor) file=/proc/sys/vm/$role ;;
        min_ttl_ms) file=/sys/kernel/mm/lru_gen/min_ttl_ms ;;
        swap) file=$cg/memory.swap.max ;;
        *) cd "/proc/$pid" && identify || return 1
           [ "$start" = "$expected" ] || [ "$expected" = probe ] || return 1
           file=oom_score_adj ;;
    esac
}
"""

PROBE = r"""
launch= gpu= board= back=
for x in $(cat "$cg/cgroup.procs"); do
    read -r name 2>/dev/null <"/proc/$x/comm" || continue
    case "$name" in
        launchd) [ -z "$launch" ] || skip ambiguo; launch=$x ;;
        libgpuhost.so) [ -z "$gpu" ] || skip ambiguo; gpu=$x ;;
        SpringBoard) [ -z "$board" ] || skip ambiguo; board=$x ;;
        backboardd) [ -z "$back" ] || skip ambiguo; back=$x ;;
    esac
done
[ -n "$launch" ] && [ -n "$gpu" ] && [ -n "$board" ] && [ -n "$back" ] || skip esperando
echo "BOOT $boot $uid"
sample() (
    start=0
    location "$1" "$2" probe || exit 1
    value=$(cat "$file") || exit 1
    echo "$role $pid $start $value"
)
sample panel "$panel" && sample gpu "$gpu" && sample launchd "$launch" &&
    sample SpringBoard "$board" && sample backboardd "$back" || skip identidad
for name in swappiness page-cluster vfs_cache_pressure watermark_scale_factor min_ttl_ms swap; do
    sample "$name" 0 || skip interfaces
done
"""

WRITE = r"""
change() (
    location "$1" "$2" "$3" || exit 1
    now=$(cat "$file") || exit 1
    [ "$now" = "$4" ] || exit 1
    [ "$4" = "$5" ] || printf '%s\n' "$5" >"$file" || exit 1
    now=$(cat "$file") && [ "$now" = "$5" ]
)
undo=
rollback() {
    trap - EXIT HUP INT TERM
    for item in $undo; do
        IFS=,; set -- $item; unset IFS
        change "$@" || echo "REVIEW $1"
    done
    echo ROLLBACK
    exit 1
}
trap rollback EXIT HUP INT TERM
put() {
    if [ "$4" != "$5" ]; then
        change "$1" "$2" "$3" "$4" "$4" || exit 1
        undo="$1,$2,$3,$5,$4 $undo"
    fi
    change "$@" || exit 1
}
"""


def remote(code):
    result = subprocess.run(["adb", "shell", "-T", "sh", "-s"], input=code, text=True,
                            capture_output=True, timeout=15)
    if result.returncode:
        raise RuntimeError(result.stdout.strip() or "ADB no completó la operación")
    return result.stdout.strip()


def parse(text):
    rows = {}
    for line in text.splitlines():
        parts = line.split()
        if parts[:1] == ["LMKD"]:
            continue
        if parts[:1] == ["BOOT"] and len(parts) == 3:
            if not re.fullmatch("[a-f0-9-]{36}", parts[1]) or not parts[2].isdigit():
                raise ValueError("identidad inválida")
            rows["BOOT"] = tuple(parts[1:])
            continue
        if len(parts) != 4 or parts[0] not in TARGET or parts[0] in rows:
            raise ValueError("muestra inesperada")
        key, pid, start, value = parts
        if not (pid.isdigit() and start.isdigit() and
                ((key in ADJ and int(pid) > 1 and int(start) > 0)
                 or (key in VM and pid == start == "0"))):
            raise ValueError("PID inválido")
        if not (key == "swap" and value == "max") and not re.fullmatch("-?[0-9]+", value):
            raise ValueError("valor inválido")
        rows[key] = (pid, start, value)
    if set(rows) != set(TARGET) | {"BOOT"}:
        raise ValueError("muestra incompleta")
    return rows


def transaction(rows, targets, session=None):
    boot, uid = rows["BOOT"]
    panel, stamp, _ = rows["panel"]
    code = [COMMON, f'launch={rows["launchd"][0]}',
            f'[ "$boot" = "{boot}" ] && [ "$uid" = "{uid}" ] && [ "$panel" = "{panel}" ] || exit 2',
            WRITE, f'(location panel {panel} {stamp}) || exit 2']
    if session is not None:
        if not re.fullmatch(r"[0-9]+:[0-9]+", session):
            raise ValueError("sesión inválida")
        code.append(f'[ "$(stat -c %i:%Z /data/user/0/$pkg/files/panel.sock)" = "{session}" ] || exit 2')
    for key, wanted in targets.items():
        args = (key, *rows[key], wanted)
        code.append("put " + " ".join(shlex.quote(x) for x in args))
    code.extend(["trap - EXIT HUP INT TERM", "echo VERIFIED", ""])
    return "\n".join(code)


def refresh_plan(current, pid, session):
    # ActivityManager can put the foreground panel back at 0. Never boost
    # a background app, a different Run, or a parent during a warm restart.
    if not re.fullmatch(r"[0-9]+:[0-9]+", session) or pid != current["panel"][0]:
        raise ValueError("cambió la sesión del panel")
    if current["panel"][2] != "0" or any(current[k][2] != ADJ[k] for k in ADJ if k != "panel"):
        return {}
    return {"panel": ADJ["panel"]}


def restore_plan(before, current):
    if current["BOOT"] != before["BOOT"]:
        raise ValueError("cambió el arranque o el propietario")
    plan = {}
    for name, target in reversed(list(TARGET.items())):
        old = before[name]
        if old[2] == target or old == current[name]:
            continue
        if old[:2] == current[name][:2] and current[name][2] == target:
            plan[name] = old[2]
        else:
            print("Se conserva el valor externo o proceso nuevo:", name)
    return plan


def prepare_restart(current):
    # A warm restart forks launchd from the still-running panel. Only release
    # our own protection, and only for a panel whose neutral baseline we saved.
    if current["panel"][2] != ADJ["panel"]:
        return {}
    for path in sorted((ROOT / "work/backups").glob("*/memory/before.txt"), reverse=True):
        checksum = path.with_suffix(".sha256")
        if not checksum.is_file() or checksum.read_text().split()[:1] != [hashlib.sha256(path.read_bytes()).hexdigest()]:
            continue
        saved = parse(path.read_text())
        if saved["BOOT"] == current["BOOT"] and saved["panel"] == (*current["panel"][:2], "0"):
            return {"panel": "0"}
    raise ValueError("panel sin referencia neutral verificada")


def backup(text):
    now = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    folder = ROOT / "work" / "backups" / now / "memory"
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    name = folder / "before.txt"
    with name.open("x") as f:
        f.write(text + "\n")
    with name.with_suffix(".sha256").open("x") as f:
        f.write(hashlib.sha256(name.read_bytes()).hexdigest() + "  before.txt\n")
    return name


def run(args):
    deadline = time.monotonic() + args.wait
    while True:
        result = remote(COMMON + PROBE)
        if not result.endswith(("SKIP esperando", "SKIP ambiguo")) or time.monotonic() >= deadline:
            break
        time.sleep(1)
    if result.startswith("LMKD "):
        flags = result.splitlines()[0].split()[1:]
        print("lmkd swap_util_max y swap_free_low_percentage", *flags,
              "OK" if flags in (["100", "5"], ["95", "5"]) else "(revisar, sin escritura)")
    if "SKIP " in result:
        print("Perfil omitido:", result.splitlines()[-1])
        return 1 if args.restore or args.require_applied else 0
    current = parse(result)
    wanted = prepare_restart(current) if args.prepare_restart else TARGET
    session = None
    if args.refresh_panel:
        pid, session = args.refresh_panel
        wanted = refresh_plan(current, pid, session)
        if not wanted:
            return 0 if current["panel"][2] == ADJ["panel"] else 1
    if args.restore:
        name = args.restore
        if name.with_suffix(".sha256").read_text().split()[0] != hashlib.sha256(name.read_bytes()).hexdigest():
            raise ValueError("respaldo alterado")
        wanted = restore_plan(parse(name.read_text()), current)
    changes = [k for k in wanted if current[k][2] != wanted[k]]
    for k in wanted:
        print(k, current[k][2], "→", wanted[k], flush=True)
    if args.check or not changes:
        return 0
    path = backup(result)
    print("Respaldo:", path.relative_to(ROOT), flush=True)
    message = remote(transaction(current, wanted, session))
    if not message.endswith("VERIFIED"):
        raise RuntimeError(message)
    print("Memoria verificada", len(changes), "ajustes.")
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--apply", action="store_true")
    mode.add_argument("--prepare-restart", action="store_true")
    mode.add_argument("--refresh-panel", nargs=2, metavar=("PID", "SESSION"))
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--restore", type=Path)
    parser.add_argument("--wait", type=int, default=0)
    parser.add_argument("--require-applied", action="store_true",
                        help="Informar al monitor si no se pudo aplicar el perfil")
    try:
        sys.exit(run(parser.parse_args()))
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        sys.exit("Memoria: " + str(error))
