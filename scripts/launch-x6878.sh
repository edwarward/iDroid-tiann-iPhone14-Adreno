#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Rooted X6878 only. Re-run on a cold start since Android recreates the PID cgroup.
set -eu
cd "$(dirname "$0")/.."
case "$(adb shell getprop ro.product.model)" in
  *X6878*) ;;
  *) echo "Expected X6878. Check ANDROID_SERIAL." >&2; exit 1 ;;
esac
root_shell=sh
if [ "$(adb shell id -u)" != 0 ]; then
  root_shell="su -c sh"
fi
adb shell "$root_shell" <<'SYS'
set -e
[ "$(id -u)" = 0 ]
sysctl -w vm.swappiness=100 vm.watermark_scale_factor=80 vm.vfs_cache_pressure=100
SYS
case "$#" in
  0) ;;
  1) [ "$1" = --install ] || exit 2
     adb install --no-incremental -r build/apk/idroid.apk ;;
  *) exit 2 ;;
esac
adb shell am start -W -n dev.idroid.panel/.MainActivity
adb shell "$root_shell" <<'ANDROID'
set -eu
# PackageUpdateActivity may still be handing off to the new process.
i=0
until p=$(pidof -s dev.idroid.panel) && [ -r "/proc/$p/cgroup" ]; do
  i=$((i+1))
  [ "$i" -lt 50 ] || { echo "iDroid did not start" >&2; exit 1; }
  sleep 0.2
done
uid=$(awk '/^Uid:/ {print $2}' /proc/"$p"/status)
group="/apps/uid_$uid/pid_$p"
grep -qx "0::$group" /proc/"$p"/cgroup
# Under the stock swap-util limit LMKD killed the foreground VM at 78%.
# Bound just this process tree. Never raise an existing lower limit.
limit=/sys/fs/cgroup$group/memory.swap.max
old=$(cat "$limit")
if [ "$old" = max ] || [ "$old" -gt 1610612736 ]; then
  echo 1610612736 > "$limit"
fi
echo "iDroid pid=$p swap.max=$(cat "$limit")"
i=0
until gpu=$(pidof -s libgpuhost.so); do
  i=$((i+1))
  [ "$i" -lt 50 ] || { echo "GPU host did not start" >&2; exit 1; }
  sleep 0.2
done
for target in "$p" "$gpu"; do
  grep -qx "0::$group" /proc/"$target"/cgroup || continue
  score=/proc/"$target"/oom_score_adj
  if [ "$(cat "$score")" -gt -350 ]; then
    echo -350 > "$score"
  fi
done
echo "GPU pid=$gpu"
ANDROID
