#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Open the already installed panel and sample public device counters. No build or deployment.
set -euo pipefail
export PATH="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools:$PATH"
cd "$(dirname "$0")/.."
step() { printf '\n[Fase %s/5] %s\n' "$1" "$2"; }
step 1 "Conexión al Infinix"
case "${1:-}" in
  ""|--once|--monitor|--reiniciar|--run-only) ;;
  *) echo "Uso: $0 [--once|--monitor|--reiniciar|--run-only]" >&2; exit 2 ;;
esac
if [[ -z "${ANDROID_SERIAL:-}" ]]; then
  devices=$(adb devices | awk '$2=="device"{print $1}')
  if [[ -z "$devices" || "$devices" == *$'\n'* ]]; then
    echo "Conecta un solo Infinix o selecciona ANDROID_SERIAL." >&2; exit 1
  fi
  export ANDROID_SERIAL="$devices"
fi
model=$(adb shell getprop ro.product.model | tr -d '\r')
case "$model" in
  *X6878*) ;;
  *) echo "El dispositivo seleccionado no es el X6878." >&2; exit 1 ;;
esac
package=dev.idroid.panel
dashboard=0
if [[ "${1:-}" == --run-only || "${1:-}" == --reiniciar ]]; then
  dashboard=1
  # ADB root is opt-in on this workstation. Never restart adbd on other models.
  if [[ -f work/x6878-perfil-local && "$model" == "Infinix X6878" &&
        "$(adb shell id -u | tr -d '\r')" != 0 ]]; then
    adb root || true
    for ((i=0; i<16; i++)); do
      [[ "$(adb get-state 2>/dev/null)" == device ]] && break
      sleep 1
    done
    [[ "$(adb shell getprop ro.product.model | tr -d '\r')" == "$model" ]] || exit 1
  fi
fi
step 2 "Verificación del APK instalado"
apk_digest() {
  adb shell 'p=$(pm path dev.idroid.panel | sed -n "s/^package:\(.*\/base.apk\)$/\1/p"); [ -f "$p" ] && sha256sum "$p"' | awk 'NR==1{print $1}'
}
digest=$(apk_digest)
run_since=$(adb shell date +%s | tr -d '\r')
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || { echo "No se pudo verificar el APK instalado." >&2; exit 1; }
printf '%s  ·  iDroid  ·  SHA-256 %s\n' "$model" "$digest"
panel_session() {
  adb shell run-as "$package" stat -c '%i:%Z' files/panel.sock 2>/dev/null | tr -d '\r'
}
previous=""
was_running=0
if adb shell pidof -s "$package" >/dev/null; then was_running=1; fi
if [[ $dashboard == 1 && ( "$was_running" == 0 || "${1:-}" == --reiniciar ) ]]; then
  previous=$(panel_session) || previous=""
fi
case "${1:-}" in
  --monitor) step 3 "Solo lectura" ;;
  --run-only)
    step 3 "Iniciar o recuperar iOS"
    # Match the requested cold-start sequence. Never evict background tasks
    # when the panel already exists, including a manual am start before Run.
    if [[ $was_running == 0 ]]; then adb shell am kill-all; fi
    started=$(adb shell am start -W -n "$package/.MainActivity" | tr -d '\r')
    printf '%s\n' "$started"
    grep -q '^Status: ok$' <<< "$started" || exit 1
    ;;
  --reiniciar)
    if adb shell pidof -s "$package" >/dev/null && adb shell run-as "$package" test -S files/panel.sock; then
      step 3 "Reiniciar iOS con el menú de iDroid"
      # A protected panel would otherwise pass -1000 to the entire new guest.
      python3 scripts/x6878-memory.py --prepare-restart --wait 4
      python3 scripts/idroid-panel.py reiniciar || {
        python3 scripts/x6878-memory.py --apply --wait 8 || true
        exit 1
      }
    else
      step 3 "Iniciar iDroid"
      adb shell am start -W --activity-single-top -n "$package/.MainActivity"
    fi ;;
  *) step 3 "Abrir iDroid o recuperar la sesión actual"
    adb shell am start -W --activity-single-top -n "$package/.MainActivity" ;;

esac
step 4 "Comprobar la sesión y los ajustes guardados"
if [[ "${1:-}" != --monitor ]]; then
  # A low-memory exit can leave a socket on disk. Wait for the replacement
  # before handing its identity to the dashboard, including on a cold launch.
  for ((i=0;i<60;i++)); do
    session=$(panel_session) || session=""
    if [[ "$session" =~ ^[0-9]+:[0-9]+$ && "$session" != "$previous" ]] &&
       adb shell run-as "$package" test -S files/panel.sock; then break; fi
    sleep 1
  done
  [[ $i -lt 60 ]] || { echo "El panel de iOS sigue sin responder."; exit 1; }
  # A Run already opened the menu to request the restart. Leave the new Home unobstructed.
  if [[ $dashboard == 0 ]]; then python3 scripts/idroid-panel.py panel; fi
  adb shell 'run-as dev.idroid.panel grep -E "quick-actions-rotation|guest-fullscreen|quick-actions-opacity|audio-effects" shared_prefs/panel.xml' || true
fi
[[ "$(apk_digest)" == "$digest" ]] || { echo "El APK cambió durante la ejecución."; exit 1; }
echo "SHA-256 idéntico"
# Wait for the new guest's core processes before protecting any parent.
# An unavailable knob or a non-root device must never hide the dashboard.
profile_ok=1
if [[ -z "${1:-}" ]]; then
  python3 scripts/x6878-memory.py --apply --wait 18 --require-applied || {
    profile_ok=0
    echo "No se confirmó el perfil de memoria. Revisa la salida anterior." >&2
  }
fi
# Restore the project's original live dashboard for Android Studio Run.
if [[ $dashboard == 1 ]]; then
  step 5 "Dashboard TUI en tiempo real (Ctrl+C para salir)..."
  if [[ "$profile_ok" == 1 ]]; then
    if [[ "$(panel_session)" == "$session" && "$run_since" =~ ^[0-9]+$ ]]; then
      # A warm attachment may start after Home. Only accept a marker from the
      # same panel process and socket, with no previous session in the scan.
      stamp=${session#*:}
      if (( stamp < run_since )); then run_since=$stamp; fi
      publish_snap=$(python3 "$PWD/scripts/publicar-run.py" --snapshot 2>/dev/null || true)
      if [[ -n "$publish_snap" ]]; then
        IDROID_PUBLISH_SNAPSHOT="$publish_snap" exec bash "$PWD/monitor_idroid.sh" --run "$session" "$digest" "$run_since"
      fi
      exec bash "$PWD/monitor_idroid.sh" --run "$session" "$digest" "$run_since"
    fi
  fi
  exec bash "$PWD/monitor_idroid.sh"
fi
step 5 "Monitor en vivo · MiB · Ctrl+C para cerrar el monitor"
if [[ -t 0 && "${1:-}" != --monitor ]]; then
  echo "C captura en Mac · I inicio · S selector · B centro de control · P pantalla completa"
  echo "H horizontal · V vertical · A giro automático · M panel"
fi
# Unavailable counters are shown as n/d. Use the actual compressed RAM
# charge (mm_stat[2]) separately from the logical size of pages stored in zRAM.
prev_total=0
prev_idle=0
while true; do
  sample=$(adb shell '
    echo "panel $(pidof -s dev.idroid.panel)"
    echo "gpu $(pidof -s libgpuhost.so)"
    head -1 /proc/stat
    grep -E "^(MemAvailable|MemTotal|SwapTotal|SwapFree):" /proc/meminfo
    echo "zram $(cat /sys/block/zram0/mm_stat 2>/dev/null)"
    echo "busy $(cat /sys/class/kgsl/kgsl-3d0/gpu_busy_percentage 2>/dev/null)"
    echo "freq $(cat /sys/class/kgsl/kgsl-3d0/devfreq/cur_freq 2>/dev/null)"
  ' | tr -d '\r')
  read -r total idle data <<< "$(awk -v old="$prev_total" -v wait="$prev_idle" '
    function mib(n) {return sprintf("%.0f",n/1024)}
    BEGIN {p=g="—"; cpu=busy=freq=z="n/d"}
    $1=="panel" && $2 {p=$2}
    $1=="gpu" && $2 {g=$2}
    $1=="cpu" {for(i=2;i<=9;i++) t+=$i; idle=$5+$6
      if(old>0 && t>old) cpu=sprintf("%.0f%%",100*(1-(idle-wait)/(t-old)))}
    $1=="MemTotal:" {mt=$2}
    $1=="MemAvailable:" {ma=$2}
    $1=="SwapTotal:" {st=$2}
    $1=="SwapFree:" {sf=$2}
    $1=="zram" && NF>=4 {z=mib($2/1024) " en " mib($4/1024) " físicos"}
    $1=="busy" && NF>=2 {busy=$2 "%"}
    $1=="freq" && NF>=2 {freq=sprintf("%.0f MHz",$2/1000000)}
    END {if(t<=0 || mt<=0) exit 1
      printf "%.0f %.0f iDroid %s · vGPU %s · CPU %s · GPU %s %s · RAM disponible %s/%s · swap %s/%s · zRAM %s\n",t,idle,p,g,cpu,busy,freq,mib(ma),mib(mt),mib(st-sf),mib(st),z}
  ' <<< "$sample")"
  printf '%s  %s\n' "$(date +%T)" "$data"
  if [[ "${1:-}" == --once && "$prev_total" != 0 ]]; then break; fi
  prev_total=$total
  prev_idle=$idle
  if [[ -t 0 && "${1:-}" != --monitor && "${1:-}" != --once ]]; then
    key=""
    if IFS= read -r -s -n 1 -t 2 key; then
      case "$key" in
        c|C) python3 scripts/idroid-panel.py captura-ios || true ;;
        m|M) python3 scripts/idroid-panel.py panel || true ;;
        [hHvVaAiIsSpPbB]) python3 scripts/idroid-panel.py "$(echo "$key" | tr A-Z a-z)" || true ;;
      esac
    fi
  else
    sleep 2
  fi
done
