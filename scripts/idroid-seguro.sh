#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Open the already installed panel and sample public device counters. No build or deployment.
set -euo pipefail
export PATH="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools:$PATH"
cd "$(dirname "$0")/.."
step() { printf '\n[Fase %s/5] %s\n' "$1" "$2"; }
step 1 "Conexión al Infinix"
case "${1:-}" in
  ""|--once|--monitor|--reiniciar) ;;
  *) echo "Uso: $0 [--once|--monitor|--reiniciar]" >&2; exit 2 ;;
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
step 2 "Verificación del APK instalado"
apk_digest() {
  adb shell 'p=$(pm path dev.idroid.panel | sed -n "s/^package:\(.*\/base.apk\)$/\1/p"); [ -f "$p" ] && sha256sum "$p"' | awk 'NR==1{print $1}'
}
digest=$(apk_digest)
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || { echo "No se pudo verificar el APK instalado." >&2; exit 1; }
printf '%s  ·  iDroid  ·  SHA-256 %s\n' "$model" "$digest"
case "${1:-}" in
  --monitor) step 3 "Solo lectura" ;;
  --reiniciar)
    if adb shell pidof -s "$package" >/dev/null && adb shell run-as "$package" test -S files/panel.sock; then
      step 3 "Reiniciar iOS con el menú de iDroid"
      python3 scripts/idroid-panel.py reiniciar
    else
      step 3 "Iniciar iDroid"
      adb shell am start -W --activity-single-top -n "$package/.MainActivity"
    fi ;;
  *) step 3 "Abrir iDroid o recuperar la sesión actual"
    adb shell am start -W --activity-single-top -n "$package/.MainActivity" ;;

esac
step 4 "Comprobar la sesión y los ajustes guardados"
if [[ "${1:-}" != --monitor ]]; then
  if ! adb shell run-as "$package" test -S files/panel.sock; then
    for ((i=0;i<60;i++)); do
      if adb shell run-as "$package" test -S files/panel.sock; then break; fi
      sleep 1
    done
    [[ $i -lt 60 ]] || { echo "El panel de iOS sigue sin responder."; exit 1; }
  fi
  python3 scripts/idroid-panel.py panel
  adb shell 'run-as dev.idroid.panel grep -E "quick-actions-rotation|guest-fullscreen|quick-actions-opacity|audio-effects" shared_prefs/panel.xml' || true
fi
[[ "$(apk_digest)" == "$digest" ]] || { echo "El APK cambió durante la ejecución."; exit 1; }
echo "SHA-256 idéntico"
# Restore the project's original live dashboard for Android Studio Run.
if [[ "${1:-}" == --reiniciar ]]; then
  step 5 "Dashboard TUI en tiempo real (Ctrl+C para salir)..."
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
        c|C) python3 scripts/idroid-panel.py captura || true ;;
        m|M) python3 scripts/idroid-panel.py panel || true ;;
        [hHvVaAiIsSpPbB]) python3 scripts/idroid-panel.py "$(echo "$key" | tr A-Z a-z)" || true ;;
      esac
    fi
  else
    sleep 2
  fi
done
