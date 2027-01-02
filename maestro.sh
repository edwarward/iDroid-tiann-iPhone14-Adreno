#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Android Studio and the terminal use the same full five-phase Run.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")"
if (( $# )); then
  echo "Usa ./maestro.sh sin argumentos o pulsa Run en Maestro_iDroid." >&2
  exit 2
fi
export PATH="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools:$PATH"
step() { printf '\n[Fase %s/5] %s\n' "$1" "$2"; }
step 1 "Conexión al Infinix"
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
unset IDROID_RECOVERY IDROID_PUBLISH_SNAPSHOT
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
step 2 "Verificación del APK instalado"
apk_digest() {
  adb shell 'p=$(pm path dev.idroid.panel | sed -n "s/^package:\(.*\/base.apk\)$/\1/p"); [ -f "$p" ] && sha256sum "$p"' | awk 'NR==1{print $1}'
}
digest=$(apk_digest)
run_since=$(adb shell date +%s | tr -d '\r')
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || { echo "No se pudo verificar el APK instalado." >&2; exit 1; }
printf '%s  ·  iDroid  ·  SHA-256 %s\n' "$model" "$digest"
if [[ -e work/iauth-guard || -L work/iauth-guard ]]; then
  bash scripts/iauth-guard.sh --normal-boot "$digest"
  if [[ -f work/iauth-guard/recovery-pending/backup ]]; then
    IDROID_RECOVERY=$(cat work/iauth-guard/recovery-pending/backup)
    export IDROID_RECOVERY
  fi
  echo "iAuth y ElleKit · archivos verificados"
fi
# A separately authorised, signed update must pass the same checks. It never
# selects a different boot path, and cannot be combined with recovery.
if [[ -e work/panel-run.json || -L work/panel-run.json ]]; then
  [[ -z "${IDROID_RECOVERY:-}" ]] || { echo "Confirma primero el arranque normal." >&2; exit 1; }
  python3 -B scripts/actualizacion-run.py --apply
  digest=$(apk_digest)
  [[ "$digest" =~ ^[0-9a-f]{64}$ ]] || exit 1
  bash scripts/iauth-guard.sh
fi
panel_session() {
  adb shell run-as "$package" stat -c '%i:%Z' files/panel.sock 2>/dev/null | tr -d '\r'
}
panel_live() {
  # The filesystem socket can survive a low-memory exit. A root shell on
  # the X6878 can also verify the listener without opening a new connection.
  adb shell run-as "$package" test -S files/panel.sock &&
    adb shell '
      if [ "$(id -u)" = 0 ] && [ -r /proc/net/unix ]; then
        grep -Eq " 00010000 +0001 +01 +[0-9]+ +/data/user/0/dev[.]idroid[.]panel/files/panel[.]sock$" /proc/net/unix
      fi'
}
start_panel() {
  local started
  started=$(adb shell am start -W --activity-single-top -n "$package/.MainActivity" | tr -d '\r') || return 1
  printf '%s\n' "$started"
  grep -q '^Status: ok$' <<< "$started"
}
previous=$(panel_session) || previous=""
if adb shell pidof -s "$package" >/dev/null && panel_live; then
  step 3 "Reiniciar solo el invitado iOS con el menú de iDroid"
  IDROID_RELEASE_PANEL=1 python3 -B scripts/idroid-panel.py reiniciar || {
    python3 -B scripts/x6878-memory.py --apply --wait 8 || true
    exit 1
  }
else
  step 3 "Iniciar iDroid"
  start_panel
fi
step 4 "Comprobar la nueva sesión y el APK"
# A low-memory exit can leave a socket on disk. Wait for the replacement
# before handing its identity to the dashboard, including on a cold launch.
for ((i=0;i<60;i++)); do
  session=$(panel_session) || session=""
  if [[ "$session" =~ ^[0-9]+:[0-9]+$ && "$session" != "$previous" ]] &&
     panel_live; then break; fi
  sleep 1
done
[[ $i -lt 60 ]] || { echo "El panel de iOS sigue sin responder."; exit 1; }
[[ "$(apk_digest)" == "$digest" ]] || { echo "El APK cambió durante la ejecución."; exit 1; }
[[ "$(panel_session)" == "$session" && "$run_since" =~ ^[0-9]+$ ]] || {
  echo "Cambió la sesión antes de iniciar el monitor." >&2
  exit 1
}
echo "SHA-256 idéntico"
step 5 "Monitor en vivo · comprobando Home y memoria · Ctrl+C para salir"
IDROID_PUBLISH_SNAPSHOT=$(python3 -B scripts/publicar-run.py --snapshot 2>/dev/null || true)
export IDROID_PUBLISH_SNAPSHOT
exec bash "$PWD/monitor_idroid.sh" --run "$session" "$digest" "$run_since"
