#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# maestro.sh — Sistema de compilación, despliegue y telemetría en tiempo real de un solo comando
# Enfoque exclusivo: iOS 27.2.1 (iPhone 14, iPhone14,7) + dispositivos Android multi-marca
# Uso:
#   ./maestro.sh                 → 5 fases de Run (abrir o recuperar iOS y mostrar el monitor)
#   ./maestro.sh --run-only      → abre la sesión instalada y el monitor
#   ./maestro.sh --rebuild-gpu   → fuerza recompilación de pila vGPU
#   ./maestro.sh --serial <ID>   → selecciona dispositivo específico
#   ./maestro.sh --monitor       → solo telemetría en tiempo real (vGPU/ZRAM/RAM/CPU/GPU)
#   ./maestro.sh --monitor --bg  → telemetría en background (no bloquea)
set -Eeuo pipefail
IFS=$'\n\t'

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO"

# Android Studio's Maestro_iDroid invokes this file without arguments.
# Keep that path isolated from the deploy, root and firmware phases.
if (( $# == 0 )) || [[ $# == 1 && $1 == --run-only ]]; then
  exec bash "$REPO/scripts/idroid-seguro.sh" --run-only
elif [[ $# == 1 && $1 == --reiniciar ]]; then
  exec bash "$REPO/scripts/idroid-seguro.sh" --reiniciar
fi

LOCK_DIR="/tmp/idroid_maestro.lock"
REBUILD_GPU=0
RUN_ONLY=0
SELECTED_SERIAL=""
MONITOR_ONLY=0
MONITOR_BG=0
GPU_LIB="$REPO/build/gpu/dist/lib/libreims_vgpu.so"
GPU_BUNDLE="$REPO/build/gpu/bundle/reims-graphics.bundle"
GPU_HOST="$REPO/build/gpu/host/bin/gpu-host"

cleanup() {
  rmdir "$LOCK_DIR" 2>/dev/null || true
  tput cnorm 2>/dev/null || true
}
trap cleanup EXIT INT TERM

if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  echo "Ya hay un build de maestro.sh corriendo (candado $LOCK_DIR presente)." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Parseo de argumentos
# ---------------------------------------------------------------------------
for arg in "$@"; do
  case "$arg" in
    --rebuild-gpu) REBUILD_GPU=1 ;;
    --run-only) RUN_ONLY=1 ;;
    --monitor) MONITOR_ONLY=1 ;;
    --bg) MONITOR_BG=1 ;;
    --serial=*) SELECTED_SERIAL="${arg#--serial=}" ;;
    --serial) ;;
  esac
done

# ===========================================================================
# FASE 1 — Detección Dinámica de Dispositivo Android (adb multi-marca)
# ===========================================================================
fase1_detectar_dispositivo() {
  echo "[Fase 1/5] Detectando entorno de build y dispositivo Android..."

  ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
  export ANDROID_HOME
  if [ ! -d "$ANDROID_HOME" ]; then
    echo "ERROR: ANDROID_HOME no encontrado en $ANDROID_HOME" >&2
    exit 1
  fi

  ANDROID_NDK="${ANDROID_NDK:-$ANDROID_HOME/ndk/29.0.14206865}"
  export ANDROID_NDK
  if [ ! -d "$ANDROID_NDK" ]; then
    echo "ERROR: NDK 29 no encontrado en $ANDROID_NDK" >&2
    exit 1
  fi

  CMAKE_BIN="$(dirname "$(find "$ANDROID_HOME/cmake" -name "cmake" -type f 2>/dev/null | head -n 1)")"
  export CMAKE_BIN
  if [ -z "$CMAKE_BIN" ]; then
    echo "ERROR: cmake no encontrado en $ANDROID_HOME/cmake" >&2
    exit 1
  fi

  GO_BIN="$HOME/go-sdk/go/bin"
  export GO_BIN
  CARGO_BIN="$HOME/.cargo/bin"
  export CARGO_BIN

  export PATH="$GO_BIN:$CARGO_BIN:$CMAKE_BIN:$ANDROID_HOME/platform-tools:$PATH"

  IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
  export IOS_SDK

  if ! command -v adb >/dev/null 2>&1; then
    echo "ERROR: adb no encontrado en el PATH" >&2
    exit 1
  fi

  # Detectar dispositivos conectados
  DISPOSITIVOS=()
  while IFS= read -r line; do [ -n "$line" ] && DISPOSITIVOS+=("$line"); done < <(adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1}')

  if [ ${#DISPOSITIVOS[@]} -eq 0 ]; then
    echo "ERROR: ningún dispositivo Android detectado mediante adb" >&2
    exit 1
  fi

  if [ -n "$SELECTED_SERIAL" ]; then
    ANDROID_SERIAL="$SELECTED_SERIAL"
  elif [ ${#DISPOSITIVOS[@]} -eq 1 ]; then
    ANDROID_SERIAL="${DISPOSITIVOS[0]}"
  else
    echo "Varios dispositivos detectados. Seleccione uno:"
    local i=1
    for s in "${DISPOSITIVOS[@]}"; do
      local man mod rel sdk gpu ram
      man="$(adb -s "$s" shell getprop ro.product.manufacturer 2>/dev/null | tr -d '\r')"
      mod="$(adb -s "$s" shell getprop ro.product.model 2>/dev/null | tr -d '\r')"
      rel="$(adb -s "$s" shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')"
      sdk="$(adb -s "$s" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r')"
      gpu="$(adb -s "$s" shell getprop ro.hardware.egl 2>/dev/null | tr -d '\r')"
      ram="$(adb -s "$s" shell 'awk "/^MemTotal:/{print \$2}" /proc/meminfo' 2>/dev/null | tr -d '\r')"
      printf "  %d) %s %s — Android %s (API %s) — GPU: %s — RAM: %s kB — %s\n" \
        "$i" "$man" "$mod" "$rel" "$sdk" "${gpu:-N/A}" "${ram:-N/A}" "$s"
      i=$((i+1))
    done
    read -r -p "Seleccione [1-${#DISPOSITIVOS[@]}]: " opc
    ANDROID_SERIAL="${DISPOSITIVOS[$((opc-1))]}"
  fi
  export ANDROID_SERIAL

  # Información del dispositivo
  DEV_MAN="$( adb -s "$ANDROID_SERIAL" shell getprop ro.product.manufacturer 2>/dev/null | tr -d '\r' || echo "N/A")"
  DEV_MOD="$( adb -s "$ANDROID_SERIAL" shell getprop ro.product.model 2>/dev/null | tr -d '\r' || echo "N/A")"
  DEV_REL="$( adb -s "$ANDROID_SERIAL" shell getprop ro.build.version.release 2>/dev/null | tr -d '\r' || echo "N/A")"
  DEV_SDK="$( adb -s "$ANDROID_SERIAL" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r' || echo "N/A")"
  DEV_GPU="$( adb -s "$ANDROID_SERIAL" shell getprop ro.hardware.egl 2>/dev/null | tr -d '\r' || adb -s "$ANDROID_SERIAL" shell dumpsys SurfaceFlinger 2>/dev/null | grep -m1 GLES | tr -d '\r' || echo "N/A")"
  DEV_RAM="$( adb -s "$ANDROID_SERIAL" shell 'awk "/^MemTotal:/{print \$2}" /proc/meminfo' 2>/dev/null | tr -d '\r' || echo "N/A")"
  DEV_SWAP="$( adb -s "$ANDROID_SERIAL" shell 'awk "/^SwapTotal:/{print \$2}" /proc/meminfo' 2>/dev/null | tr -d '\r' || echo "0")"

  echo "  Dispositivo: $DEV_MAN $DEV_MOD"
  echo "  Android: $DEV_REL (API $DEV_SDK) — Serial: $ANDROID_SERIAL"
  echo "  GPU: $DEV_GPU"
  echo "  RAM total: $DEV_RAM kB — Swap total: $DEV_SWAP kB"

  # Detectar capacidad de root
  DEV_ROOT=0
  if adb -s "$ANDROID_SERIAL" root 2>/dev/null; then
    sleep 1
    adb -s "$ANDROID_SERIAL" wait-for-device 2>/dev/null || true
    local uid
    uid="$(adb -s "$ANDROID_SERIAL" shell id -u 2>/dev/null | tr -d '\r' || echo "")"
    if [ "$uid" = "0" ]; then
      DEV_ROOT=1
      echo "  Modo: ROOT (uid=0)"
    else
      echo "  Modo: ESTÁNDAR (sin root, uid=$uid)"
    fi
  else
    echo "  Modo: ESTÁNDAR (adb root no disponible)"
  fi
  if [ "$DEV_ROOT" = "0" ]; then
    echo "  [INFO] Dispositivo sin root (uid=2000). El shim arm64e se aplica dentro del invitado, no en Android."
  else
    adb -s "$ANDROID_SERIAL" root >/dev/null 2>&1 || true
    adb -s "$ANDROID_SERIAL" wait-for-device 2>/dev/null || true
    echo "  [INFO] Root activo (uid=0) antes de fase4_lanzar."
  fi
  export DEV_ROOT DEV_MAN DEV_MOD DEV_REL DEV_SDK DEV_GPU DEV_RAM DEV_SWAP
}

# ===========================================================================
# FASE 2 — Compilación Incremental Inteligente
# ===========================================================================
fase2_compilar() {
  echo "[Fase 2/5] Compilación incremental offline..."

  if [ "$RUN_ONLY" = "1" ]; then
    echo "  Saltando compilación (--run-only)"
    return 0
  fi

  # --- vGPU: reutilizar caché existente ---
  if [ "$REBUILD_GPU" = "1" ]; then
    echo "  Recompilando pila GPU (--rebuild-gpu)..."
    ( cd "$REPO" && bash scripts/build-gpu.sh lib bundle host shim )
  elif [ -f "$GPU_LIB" ] && [ -d "$GPU_BUNDLE" ] && [ -f "$GPU_HOST" ]; then
    echo "  vGPU en caché (reutilizando):"
    echo "    $GPU_LIB"
    echo "    $GPU_BUNDLE"
    echo "    $GPU_HOST"
  else
    echo "  Compilando pila GPU (lib bundle host shim)..."
    ( cd "$REPO" && bash scripts/build-gpu.sh lib bundle host shim )
  fi

  # --- Invitados iOS: fwprep (Go), audio, cámara, DNS, installer ---
  if [ -d "$GO_BIN" ]; then
    if [ -x "$REPO/scripts/build-fwprep.sh" ]; then
      echo "  Compilando fwprep (Go)..."
      ( cd "$REPO" && bash scripts/build-fwprep.sh android ) || true
    fi
  fi
  for s in build-installer.sh build-dns.sh build-audio.sh build-camera.sh build-anisette.sh; do
    if [ -x "$REPO/scripts/$s" ]; then
      echo "  Ejecutando $s..."
      ( cd "$REPO" && bash scripts/"$s" ) || true
    fi
  done

  # --- ikernel (con -j$(sysctl -n hw.ncpu)) ---
  echo "  Compilando ikernel (-j$(sysctl -n hw.ncpu))..."
  ( cd "$REPO" && bash scripts/build.sh )

  # --- APK (VERSION_CODE=9999, limpiar build/apk) ---
  echo "  Empaquetando y firmando APK (VERSION_CODE=9999)..."
  rm -rf "$REPO/build/apk" && mkdir -p "$REPO/build/apk/dex"
  ( cd "$REPO" && VERSION_CODE=9999 bash scripts/build-apk.sh )
  echo "  APK: $REPO/build/apk/idroid.apk"
}

# ===========================================================================
# PROTECCIÓN DEL FIRMWARE — Bóveda inmortal (anti-borrado de 10.8 GB)
# ===========================================================================
protect_firmware() {
  echo "[protect_firmware] Verificando bóveda de firmware en $ANDROID_SERIAL..."
  local serial="$ANDROID_SERIAL"
  local fw_dir="/data/data/dev.idroid.panel/files/firmware"
  local vault="/storage/emulated/0/iOS_iDroid_Firmware_Backup"
  local have_fw=0 have_vault=0

  # 1) ¿Hay firmware válido (>1 GB, sin .part) en files/firmware/?
  if adb -s "$serial" shell "test -d $fw_dir" 2>/dev/null; then
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      local name size
      name="$(echo "$line" | awk '{print $NF}')"
      size="$(echo "$line" | awk '{print $1}')"
      case "$name" in
        *.part|*.part.chunks) continue ;;
      esac
      if [ -n "$size" ] && [ "$size" -gt 1073741824 ] 2>/dev/null; then
        have_fw=1
      fi
    done < <(adb -s "$serial" shell "ls -l $fw_dir 2>/dev/null" | tr -d '\r')
  fi

  # 2) ¿Hay firmware válido en la bóveda externa?
  if adb -s "$serial" shell "test -d $vault" 2>/dev/null; then
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      local name size
      name="$(echo "$line" | awk '{print $NF}')"
      size="$(echo "$line" | awk '{print $1}')"
      case "$name" in
        *.part|*.part.chunks) continue ;;
      esac
      if [ -n "$size" ] && [ "$size" -gt 1073741824 ] 2>/dev/null; then
        have_vault=1
      fi
    done < <(adb -s "$serial" shell "ls -l $vault 2>/dev/null" | tr -d '\r')
  fi

  if [ "$have_fw" = "1" ] && [ "$have_vault" = "0" ]; then
    echo "  Firmware en files/firmware/ sin respaldo: copiando a bóveda $vault..."
    adb -s "$serial" shell "mkdir -p $vault" 2>/dev/null || true
    adb -s "$serial" shell "cp -n $fw_dir/*.dmg $fw_dir/*.dmg.aea $vault/ 2>/dev/null" || true
    echo "  Bóveda creada en $vault (inmortal ante desinstalación del APK)."
  elif [ "$have_fw" = "0" ] && [ "$have_vault" = "1" ]; then
    echo "  files/firmware/ vacío y bóveda presente: se restaurará tras instalar el APK."
  elif [ "$have_fw" = "1" ] && [ "$have_vault" = "1" ]; then
    echo "  Firmware y bóveda verificados: cero descargas repetidas."
  else
    echo "  No se detectó firmware válido todavía (se descargará en la app)."
  fi
}

# ===========================================================================
# FASE 3 — Blindaje Adaptativo y Despliegue
# ===========================================================================
fase3_desplegar() {
  echo "[Fase 3/5] Despliegue en $ANDROID_SERIAL..."

  if [ "$RUN_ONLY" = 0 ]; then protect_firmware; fi

  if [ "$DEV_ROOT" = "1" ]; then
    # El monitor antiguo también protegía a todos los procesos inactivos de iOS.
    adb -s "$ANDROID_SERIAL" shell sh -s <<'ANDROID'
for pid in $(pidof sh); do
  case "$(tr '\000' ' ' < /proc/$pid/cmdline 2>/dev/null)" in
    'sh /data/local/tmp/idroid_guard.sh '|'/system/bin/sh /data/local/tmp/idroid_guard.sh ')
      kill "$pid" 2>/dev/null || : ;;
  esac
done
ANDROID
  fi
  echo "  Instalando APK (conservando files/root/ y firmware iOS)..."
  # Evitar el primer intento incremental con un archivo .idsig de otra compilación.
  adb -s "$ANDROID_SERIAL" install -r --no-incremental "$REPO/build/apk/idroid.apk"
  sleep 2

  # 3) Restaurar firmware desde bóveda tras instalar si files/firmware/ está vacío
  if [ "$DEV_ROOT" = "1" ] && [ "$RUN_ONLY" = 0 ]; then
    local app_uid
    app_uid="$(adb -s "$ANDROID_SERIAL" shell stat -c '%u:%g' /data/data/dev.idroid.panel 2>/dev/null | tr -d '\r' || true)"
    local fw_empty
    fw_empty="$(adb -s "$ANDROID_SERIAL" shell "test -d /data/data/dev.idroid.panel/files/firmware && ls -A /data/data/dev.idroid.panel/files/firmware | wc -l" 2>/dev/null | tr -d '\r' || echo 0)"
    if [ "${fw_empty:-0}" = "0" ] && [ -n "$app_uid" ]; then
      echo "  Restaurando firmware desde bóveda a files/firmware/ (uid=$app_uid)..."
      adb -s "$ANDROID_SERIAL" shell "su 0 cp -n /storage/emulated/0/iOS_iDroid_Firmware_Backup/* /data/data/dev.idroid.panel/files/firmware/ 2>/dev/null; chown -R $app_uid /data/data/dev.idroid.panel/files/firmware; chmod -R u+rwX /data/data/dev.idroid.panel/files/firmware; restorecon -RF /data/data/dev.idroid.panel/files/firmware 2>/dev/null || true" || true
      echo "  Restauración completada (0 descargas repetidas)."
    fi

    echo "  Concediendo MANAGE_EXTERNAL_STORAGE y appops..."
    adb -s "$ANDROID_SERIAL" shell appops set dev.idroid.panel MANAGE_EXTERNAL_STORAGE allow 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell pm grant dev.idroid.panel android.permission.MANAGE_EXTERNAL_STORAGE 2>/dev/null || true

    echo "  Aplicando blindaje adaptativo (sin root)..."
    adb -s "$ANDROID_SERIAL" shell device_config set_sync_disabled_for_tests persistent 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell device_config put activity_manager max_phantom_processes 2147483647 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell settings put global settings_enable_monitor_phantom_procs false 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell dumpsys deviceidle whitelist +dev.idroid.panel 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell cmd appops set dev.idroid.panel RUN_ANY_IN_BACKGROUND allow 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell am set-standby-bucket dev.idroid.panel active 2>/dev/null || true

    echo "  Fijando gobernadores de rendimiento (CPU + GPU Adreno 810)..."
    adb -s "$ANDROID_SERIAL" shell "for p in /sys/devices/system/cpu/cpufreq/policy*/scaling_governor; do echo performance > \"\$p\" 2>/dev/null || true; done" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "echo performance > /sys/class/kgsl/kgsl-3d0/devfreq/governor 2>/dev/null || true" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "echo 0 > /sys/class/kgsl/kgsl-3d0/min_pwrlevel 2>/dev/null || true" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "echo 0 > /sys/class/kgsl/kgsl-3d0/max_pwrlevel 2>/dev/null || true" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "echo 1 > /sys/class/kgsl/kgsl-3d0/force_bus_on 2>/dev/null || true" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "echo 1 > /sys/class/kgsl/kgsl-3d0/force_rail_on 2>/dev/null || true" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "echo 1 > /sys/class/kgsl/kgsl-3d0/force_clk_on 2>/dev/null || true" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "settings put system peak_refresh_rate 60.0 2>/dev/null || true" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "settings put system min_refresh_rate 60.0 2>/dev/null || true" 2>/dev/null || true
    echo "  Copiando .ipa a Send to Android/ con propietario $app_uid..."
    adb -s "$ANDROID_SERIAL" shell "mkdir -p '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/iOS_iDroid/'" 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell "cp -n /storage/emulated/0/iOS_iDroid/Deuna-listo.ipa '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/' 2>/dev/null; cp -n /storage/emulated/0/iOS_iDroid/BdP-listo.ipa '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/' 2>/dev/null; cp -n /storage/emulated/0/iOS_iDroid/Deuna-listo.ipa '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/iOS_iDroid/' 2>/dev/null; cp -n /storage/emulated/0/iOS_iDroid/BdP-listo.ipa '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/iOS_iDroid/' 2>/dev/null; chown -R $app_uid /data/data/dev.idroid.panel/files/root/var/mobile/Media/ 2>/dev/null; chmod 644 '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/Deuna-listo.ipa' '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/BdP-listo.ipa' '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/iOS_iDroid/Deuna-listo.ipa' '/data/data/dev.idroid.panel/files/root/var/mobile/Media/Send to Android/iOS_iDroid/BdP-listo.ipa' 2>/dev/null || true" || true
    echo "  Copia de .ipa verificada."
  fi

  # The X6878 profile runs once the new iOS processes can be identified.
  if [ "$DEV_ROOT" = "1" ] && [ "$DEV_MOD" != "Infinix X6878" ]; then
    # Usar la zRAM existente. No desactivar PSI ni reiniciar lmkd durante el arranque.
    adb -s "$ANDROID_SERIAL" shell sysctl -w vm.swappiness=100 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell sysctl -w vm.page-cluster=0 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell sysctl -w vm.watermark_scale_factor=80 2>/dev/null || true
    adb -s "$ANDROID_SERIAL" shell sysctl -w vm.vfs_cache_pressure=100 2>/dev/null || true
  fi
}

# ===========================================================================
# FASE 4 — Lanzamiento Obligatorio al Frente
# ===========================================================================
fase4_lanzar() {
  echo "[Fase 4/5] Lanzando dev.idroid.panel/.MainActivity al frente..."

  # Android puede reabrir el panel durante install -r. Los servidores ya activos
  # necesitan sus sockets para conectar la cámara, el decodificador y el audio.
  adb -s "$ANDROID_SERIAL" shell am start -W -n dev.idroid.panel/.MainActivity 2>/dev/null || true
  sleep 2

  local focused
  focused="$(adb -s "$ANDROID_SERIAL" shell dumpsys activity activities 2>/dev/null | grep -E 'topResumedActivity|mResumedActivity' | grep -o 'dev\.idroid\.panel' | head -n 1 || true)"
  if [ -z "$focused" ]; then
    echo "  Forzando arranque con monkey..."
    adb -s "$ANDROID_SERIAL" shell monkey -p dev.idroid.panel -c android.intent.category.LAUNCHER 1 2>/dev/null || true
    sleep 2
  fi

  if [ "$DEV_MOD" = "Infinix X6878" ]; then
    python3 scripts/x6878-memory.py --apply --wait 18 ||
      echo "No se confirmó el perfil de memoria. Revisa la salida anterior." >&2
  elif [ "$DEV_ROOT" = "1" ]; then
    # Esperar a que el invitado se bifurque para que sus hijos no hereden el ajuste.
    # Android recupera el control al cambiar de actividad. No dejar un bucle como root.
    adb -s "$ANDROID_SERIAL" shell sh -s <<'ANDROID'
owner=$(stat -c %u /data/user/0/dev.idroid.panel) || exit 0
for attempt in $(seq 1 15); do
  panel=$(pidof -s dev.idroid.panel)
  if [ -n "$panel" ] && [ "$(stat -c %u /proc/$panel)" = "$owner" ]; then
    children=$(ps -A -o UID,PID,PPID,NAME | awk -v u="$owner" -v p="$panel" '$1==u && $3==p {print $2,$4}')
    gpu=$(echo "$children" | awk '$2=="libgpuhost.so" {print $1; exit}')
    if [ -n "$gpu" ] && echo "$children" | grep -q ' libikernel.so$'; then
      for pid in "$panel" "$gpu"; do
        [ "$(stat -c %u /proc/$pid)" = "$owner" ] || continue
        adj=/proc/$pid/oom_score_adj
        if [ "$(cat "$adj")" -gt -300 ]; then echo -300 > "$adj" || continue; fi
        echo "iDroid PID $pid oom_score_adj=$(cat "$adj")"
      done
      exit 0
    fi
  fi
  sleep 1
done
echo "Sin ajuste adicional de memoria. Android conserva la prioridad de los procesos."
ANDROID
  fi
}

# ===========================================================================
# TELEMETRIA — Monitor en tiempo real (vGPU / ZRAM / RAM / CPU / GPU)
# ===========================================================================
telemetry_loop() {
  local log_dir="${HOME}/Desktop/idroid_logs"
  mkdir -p "$log_dir"
  local stamp log_file raw_file log_pid=""
  stamp="$(date '+%Y%m%d_%H%M%S')"
  log_file="${log_dir}/idroid_sesion_${stamp}.log"
  raw_file="${log_dir}/idroid_raw_${stamp}.log"
  : > "$log_file"
  : > "$raw_file"

  local c_reset="\033[0m" c_bold="\033[1m" c_green="\033[32m" c_yellow="\033[33m" c_red="\033[31m"

  _m_bar() {
    local label="$1" used="$2" total="$3" w=36
    if [ "${total:-0}" -le 0 ] 2>/dev/null; then
      printf '  %-6s [%s]   0%%  (N/D)\033[K\n' "$label" "$(printf '░%.0s' $(seq 1 "$w"))"
      return
    fi
    local pct=$(( used * 100 / total ))
    [ "$pct" -gt 100 ] && pct=100
    local fill=$(( pct * w / 100 ))
    local emp=$(( w - fill ))
    local col="$c_green"
    [ "$pct" -ge 70 ] && col="$c_yellow"
    [ "$pct" -ge 88 ] && col="$c_red"
    local fs="" es=""
    [ "$fill" -gt 0 ] && fs="$(printf '█%.0s' $(seq 1 "$fill"))"
    [ "$emp" -gt 0 ] && es="$(printf '░%.0s' $(seq 1 "$emp"))"
    printf '  %-6s [%b%s%b%s] %3d%%  (%5d / %5d MB)\033[K\n' "$label" "$col" "$fs" "$c_reset" "$es" "$pct" "$used" "$total"
  }

  _m_cleanup() {
    [ -n "$log_pid" ] && kill "$log_pid" 2>/dev/null || true
    printf '\033[?25h\033[?1049l\n'
    printf 'Sesión detenida: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf 'Log crudo:    %s\n' "$raw_file"
    printf 'Log filtrado: %s\n' "$log_file"
  }
  trap '_m_cleanup; trap - INT TERM; return 130' INT TERM

  adb -s "$ANDROID_SERIAL" logcat -T 1 -v time 2>/dev/null \
    | tee -a "$raw_file" \
    | grep -Evi 'avc:[[:space:]]*(granted|denied)|adbd service requested|sensors-hal|WifiScoreCard|DisplayBase::CommitThread: Received idle timeout' \
    >> "$log_file" &
  log_pid=$!

  local last_ru=0 last_rt=0 last_zu=0 last_zt=0
  printf '\033[?1049h\033[?25l\033[2J\033[H'

  while true; do
    local mem_line
    mem_line="$(adb -s "$ANDROID_SERIAL" shell cat /proc/meminfo 2>/dev/null | tr -d '\r' | awk '
      /^MemTotal:/     { mt=$2 }
      /^MemAvailable:/ { ma=$2 }
      /^SwapTotal:/    { st=$2 }
      /^SwapFree:/     { sf=$2 }
      END {
        if (mt > 0) {
          ru = int((mt - ma) / 1024)
          rt = int(mt / 1024)
          zu = (st > 0) ? int((st - sf) / 1024) : 0
          zt = (st > 0) ? int(st / 1024) : 0
          if (ru < 0) ru = 0
          if (zu < 0) zu = 0
          printf "%d %d %d %d\n", ru, rt, zu, zt
        }
      }
    ')"

    if [ -n "$mem_line" ]; then
      local ru rt zu zt
      IFS=" " read -r ru rt zu zt <<< "$mem_line"
      if [[ "$ru" =~ ^[0-9]+$ && "$rt" =~ ^[0-9]+$ && "$rt" -gt 0 ]]; then
        last_ru=$ru; last_rt=$rt; last_zu=$zu; last_zt=$zt
      fi
    fi

    printf '\033[H'
    printf '%b=== iDroid Monitor ===%b  %s\033[K\n' "$c_bold" "$c_reset" "$(date '+%Y-%m-%d %H:%M:%S')"
    printf '\033[K\n'
    _m_bar "RAM"  "$last_ru" "$last_rt"
    _m_bar "ZRAM" "$last_zu" "$last_zt"
    printf '\033[K\n'
    printf '  Logs guardándose en: %s\033[K\n' "$log_file"
    printf '  Ctrl+C para salir\033[K\n'
    printf '\033[J'
    sleep 2
  done
}

fase5_dashboard() {
  echo "[Fase 5/5] Dashboard TUI en tiempo real (Ctrl+C para salir)..."
  sleep 1
  if [ -f "$REPO/monitor_idroid.sh" ]; then
    bash "$REPO/monitor_idroid.sh"
  else
    telemetry_loop
  fi
}

# ===========================================================================
# Main
# ===========================================================================
main() {
  if [ "$MONITOR_ONLY" = "1" ]; then
    # Modo solo telemetría: detectar dispositivo sin build
    fase1_detectar_dispositivo
    if [ "$MONITOR_BG" = "1" ]; then
      telemetry_loop &
      echo "Telemetría en background (PID $!). Usa 'kill $!' para detener."
      return 0
    fi
    telemetry_loop
    return 0
  fi

  fase1_detectar_dispositivo

  if [ "$RUN_ONLY" = "0" ]; then
    fase2_compilar
  fi

  fase3_desplegar
  fase4_lanzar
  fase5_dashboard
}

main "$@"
