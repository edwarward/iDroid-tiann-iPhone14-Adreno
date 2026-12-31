#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Read-only diagnostics. No pictures, account data, privileged commands or actions.
set -euo pipefail
export PATH="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools:$PATH"
: "${ANDROID_SERIAL:?Selecciona el Infinix con ANDROID_SERIAL}"
case "${1:-status}" in
  audio)
    adb shell 'p=$(pidof -s dev.idroid.panel) || exit 2
      echo "time track active rate frames ready underruns"
      for i in 1 2 3 4 5 6; do
        dumpsys media.audio_flinger | awk -v id="$p/" -v at="$(date +%T)" '\''{i=($1~/^F[0-9]+$/); if($(3+i)==id && ($(2+i)=="yes" || $(2+i)=="no")) print at,$(1+i),$(2+i),$(11+i),$(22+i),$(23+i),$(25+i)}'\''
        sleep 1
      done'
    ;;
  apps)
    adb shell 'run-as dev.idroid.panel grep -aiE "UIKitApplication:.*(Successfully spawned|exited due)" files/root/private/var/log/com.apple.xpc.launchd/launchd.log' |
      python3 -c '
import sys,re
apps=set("TikTok Camera Photos Files AppStore YouTube MobileSafari Chrome Facebook Gemini OneDrive GitHub Drive Developer Maps News Clock MobileTimer Calculator Preferences Weather Videos TV Roblox".split())
seen={}
for line in sys.stdin:
    p=re.search(r"UIKitApplication:[^ ]+ \[(\d+)\]",line)
    if not p: continue
    pid=p[1]
    m=re.search(r"Successfully spawned ([^\[]+)\[",line)
    if m and m[1] in apps: seen[pid]=[m[1],line[:19],"sin salida registrada"]
    if "exited due to " in line and pid in seen: seen[pid][2]=line.split("exited due to ")[1].split(",")[0].strip()
for pid,info in seen.items(): print(pid,*info)'
    ;;
  status)
    adb shell 'p=$(pidof -s dev.idroid.panel) || exit 2
      echo "PID $p"
      dumpsys activity activities | grep -E "topResumedActivity|mLockTaskModeState" |head -2
      run-as dev.idroid.panel grep -E "quick-actions-rotation|guest-fullscreen|quick-actions-opacity|audio-effects" shared_prefs/panel.xml
      grep -E "MemAvailable|SwapFree" /proc/meminfo
      pm path dev.idroid.panel|cut -d: -f2|xargs sha256sum|cut -d" " -f1'
    ;;
  *) exit 2 ;;
esac
