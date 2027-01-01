#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_DIR="$HOME/Desktop/idroid_logs"
mkdir -p "$LOG_DIR"

TS="$(date '+%Y%m%d_%H%M%S')"
LOG_MAESTRO="$LOG_DIR/idroid_maestro_${TS}.log"
LOG_RAW="$LOG_DIR/idroid_raw_${TS}.log"
LOG_FILTRADO="$LOG_DIR/idroid_sesion_${TS}.log"

SERIAL="${ANDROID_SERIAL:-$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1; exit}')}"
if [ -z "$SERIAL" ]; then
  echo "ERROR: No hay dispositivo Android conectado por adb."
  exit 1
fi

touch "$LOG_RAW" "$LOG_FILTRADO"

LOGCAT_PID=""
CLEANED=0
INTERRUPTED=0
LIVE=0
RUN_SESSION=""
RUN_DIGEST=""
LOG_FROM=1
PROFILE_DONE=0
CAPTURE=""
PROFILE="lectura"
if [[ $# == 4 && ${1:-} == --run && $2 =~ ^[0-9]+:[0-9]+$ && $3 =~ ^[0-9a-f]{64}$ && $4 =~ ^[0-9]+$ ]]; then
  RUN_SESSION=$2
  PROFILE="esperando Home"
  RUN_DIGEST=$3
  LOG_FROM=$4.000
fi

# Ask only for a complete Run with a live dashboard and this guest's Home signal.
# Requires the exact 6-character confirmation "Yes..." (Enter/empty = No).
offer_sync() {
  [[ $INTERRUPTED == 1 && $LIVE == 1 && $PROFILE_DONE == 1 && -n "$RUN_SESSION" && -t 0 && -t 1 ]] || return 0
  local session pid digest answer owner request remote head
  session=$(adb -s "$SERIAL" shell run-as dev.idroid.panel stat -c '%i:%Z' files/panel.sock 2>/dev/null | tr -d '\r')
  [[ "$session" == "$RUN_SESSION" ]] || return 0
  pid=$(adb -s "$SERIAL" shell pidof -s dev.idroid.panel 2>/dev/null | tr -d '\r')
  [[ "$pid" =~ ^[0-9]+$ ]] || return 0
  grep -aEq "I/iDroid *\\( *$pid\\): orientation sync event=home-ready " "$LOG_RAW" || return 0
  digest=$(adb -s "$SERIAL" shell 'p=$(pm path dev.idroid.panel | sed -n "s/^package:\(.*\/base.apk\)$/\1/p"); [ -f "$p" ] && sha256sum "$p"' 2>/dev/null | awk 'NR==1{print $1}')
  [[ "$digest" == "$RUN_DIGEST" ]] || return 0
  [[ "$(git -C "$SCRIPT_DIR" branch --show-current)" == main ]] || return 0
  remote=$(git -C "$SCRIPT_DIR" remote get-url --push --all edwarward 2>/dev/null) || return 0
  [[ "$remote" =~ ^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)edwarward/iDroid-tiann-iPhone14-Adreno(\.git)?$ ]] || return 0
  if [[ -n "${IDROID_PUBLISH_SNAPSHOT:-}" && -f "$SCRIPT_DIR/scripts/publicar-run.py" ]]; then
    printf '\n'
    python3 "$SCRIPT_DIR/scripts/publicar-run.py" "$IDROID_PUBLISH_SNAPSHOT" || true
    return 0
  fi
  head=$(git -C "$SCRIPT_DIR" rev-parse --verify HEAD) || return 0
  printf '\n¿Funcionó bien el Run y deseas preparar la actualización de edwarward/iDroid-tiann-iPhone14-Adreno en main?\nEscribe Yes... (6 caracteres exactos) para continuar o Enter para cancelar [No] '
  IFS= read -r answer || return 0
  [[ "$answer" == "Yes..." ]] || { echo "GitHub sin cambios."; return 0; }
  printf 'Escribe el identificador exacto del propietario del repositorio '
  IFS= read -r owner || return 0
  [[ "$owner" == edwarward ]] || { echo "GitHub sin cambios."; return 0; }
  [[ "$(git -C "$SCRIPT_DIR" rev-parse HEAD)" == "$head" &&
     "$(git -C "$SCRIPT_DIR" branch --show-current)" == main &&
     "$(git -C "$SCRIPT_DIR" remote get-url --push --all edwarward)" == "$remote" ]] || return 0
  request="$SCRIPT_DIR/work/backups/$(date '+%Y%m%d_%H%M%S')"
  (umask 077; mkdir -p "$request" && set -C && printf '%s\n' "$head" > "$request/github-pendiente.txt") &&
    printf 'Solicitud local guardada en %s/github-pendiente.txt. Falta revisar el diff. No se ha subido nada.\n' "$request"
}
cleanup() {
  [ "$CLEANED" -eq 1 ] && return
  CLEANED=1
  if [ -n "$LOGCAT_PID" ]; then
    kill "$LOGCAT_PID" 2>/dev/null || true
    wait "$LOGCAT_PID" 2>/dev/null || true
  fi
  # Restaurar terminal normal y cursor
  printf '\033[?7h\033[?25h\033[?1049l\n'
  echo "=== Monitor detenido ($(date '+%Y-%m-%d %H:%M:%S')) ==="
  echo "Logs guardados:"
  [ -f "$LOG_MAESTRO" ] && echo "  Maestro:  $LOG_MAESTRO"
  echo "  Filtrado: $LOG_FILTRADO"
  echo "  Crudo:    $LOG_RAW"
  offer_sync
}
trap cleanup EXIT
# Finish the timed keyboard read before reading the GitHub answer. In macOS
# Bash 3.2 a second read inside the interrupted read's EXIT trap can spin.
trap 'INTERRUPTED=1' INT
trap 'exit 0' TERM

# 2) Captura continua de logcat en segundo plano (sin ruido de adbd/sensores)
(
  adb -s "$SERIAL" logcat -T "$LOG_FROM" -v time 2>/dev/null \
  | tee -a "$LOG_RAW" \
  | awk -v out="$LOG_FILTRADO" '
    /adbd.*service requested|sensors-hal|WifiScoreCard|HiberK hiber_report|PHH-Power.*mtkpower/ { next }
    {
      cat = ""
      if ($0 ~ /TranMemoryInfo|kswapd|page allocation failure|Excep MemAva|lowmemorykiller|Binder transaction failure|Out of memory|Killed process/) {
        cat = "MEM  "
      } else if ($0 ~ /avc:[ ]*denied|audit_lost/) {
        cat = "SELIN"
      } else if ($0 ~ /libgpuhost|gpu-host|reims|metal2vulkan|Adreno|vulkan|Rgfx|RGFX|vkQueue|vkCreate/) {
        cat = "GPU  "
      } else if ($0 ~ /QC2Comp|QC2Registry|IMGTXRFILTER|MediaCodec|avcE_|studio\.screen\.sharing|VirtualDisplay|YCbCr|IOSurface|video/) {
        cat = "VIDEO"
      } else if ($0 ~ /SurfaceFlinger|DisplayPowerController|VSYNC|SDM |HWC|idle timeout|DisplayBase/) {
        cat = "DISP "
      } else if ($0 ~ /SpringBoard|backboardd|com\.apple\.WebKi|Chrome|Safari|dev\.idroid\.panel|iDroidAudio|ActivityManager|LaunchServices|runningboardd/) {
        cat = "APP  "
      } else if ($0 ~ /FATAL|CRASH|Exception|No such file|error: -28|timed out|failed|SIGSEGV|SIGABRT/) {
        cat = "ERROR"
      }

      if (cat != "") {
        ts = substr($2, 1, 8)
        print "[" ts "] [" cat "] " $0 >> out
        fflush(out)
      }
    }
  '
) &
LOGCAT_PID=$!

# 3) Barra visual (sin parpadeo)
draw_bar() {
  local label="$1"
  local used="$2"
  local total="$3"
  local width=34
  local pct=0 filled=0 empty=0

  if [ "$total" -gt 0 ]; then
    pct=$(( used * 100 / total ))
    [ "$pct" -gt 100 ] && pct=100
    filled=$(( pct * width / 100 ))
  fi
  empty=$(( width - filled ))

  local bar_fill="" bar_empty="" i
  for ((i=0; i<filled; i++)); do bar_fill="${bar_fill}█"; done
  for ((i=0; i<empty; i++)); do bar_empty="${bar_empty}░"; done

  local color="\033[32m"
  [ "$pct" -ge 70 ] && color="\033[33m"
  [ "$pct" -ge 85 ] && color="\033[31m"

  printf "  %-14s %b[%s%s]\033[0m %3d%%  (%5d / %5d MB)\033[K\n" \
    "$label" "$color" "$bar_fill" "$bar_empty" "$pct" "$used" "$total"
}

# Lectura inicial de swappiness (solo lectura; requiere root para modificarla)
SWAPPINESS="$(adb -s "$SERIAL" shell "cat /proc/sys/vm/swappiness 2>/dev/null" | tr -d '\r' | head -n 1 || true)"
[ -z "$SWAPPINESS" ] && SWAPPINESS="n/d"

LAST_RU=0; LAST_RT=0; LAST_ZU=0; LAST_ZT=0

# Activar pantalla alternativa y ocultar cursor (elimina el parpadeo)
printf '\033[?1049h\033[?7l\033[?25l\033[2J\033[H'

while [[ "$INTERRUPTED" == 0 ]]; do
  # Let launchd fork its boot services at the original priority. The dashboard
  # stays visible throughout boot. Apply once, only to this new session.
  if [[ -n "$RUN_SESSION" && $PROFILE_DONE == 0 ]] && grep -aq 'orientation sync event=home-ready ' "$LOG_RAW"; then
    pid=$(adb -s "$SERIAL" shell pidof -s dev.idroid.panel 2>/dev/null | tr -d '\r')
    if [[ "$pid" =~ ^[0-9]+$ ]] && grep -aEq "I/iDroid *\\( *$pid\\): orientation sync event=home-ready " "$LOG_RAW" &&
       [[ "$(adb -s "$SERIAL" shell run-as dev.idroid.panel stat -c '%i:%Z' files/panel.sock | tr -d '\r')" == "$RUN_SESSION" ]] &&
       ANDROID_SERIAL="$SERIAL" python3 "$SCRIPT_DIR/scripts/x6878-memory.py" --apply --wait 8 --require-applied >> "$LOG_MAESTRO" 2>&1; then
      PROFILE_DONE=1
      PROFILE="verificado"
    else
      PROFILE_DONE=-1
      PROFILE="sin confirmar · revisar log Maestro"
    fi
  fi
  # Leer /proc/meminfo en crudo y calcular localmente en macOS
  MEM_LINE="$(adb -s "$SERIAL" shell cat /proc/meminfo 2>/dev/null | tr -d '\r' | awk '
    /^MemTotal:/     {mt=$2}
    /^MemAvailable:/ {ma=$2}
    /^SwapTotal:/    {st=$2}
    /^SwapFree:/     {sf=$2}
    END {
      if (mt > 0) {
        ru = int((mt - ma) / 1024)
        rt = int(mt / 1024)
        zu = (st > 0) ? int((st - sf) / 1024) : 0
        zt = (st > 0) ? int(st / 1024) : 0
        printf "%d %d %d %d\n", ru, rt, zu, zt
      }
    }
  ')"

  if [ -n "$MEM_LINE" ]; then
    read -r ru rt zu zt <<< "$MEM_LINE"
    if [[ "$ru" =~ ^[0-9]+$ && "$rt" =~ ^[0-9]+$ && "$rt" -gt 0 ]]; then
      LAST_RU=$ru; LAST_RT=$rt; LAST_ZU=$zu; LAST_ZT=$zt
    fi
  fi

  TOT_U=$(( LAST_RU + LAST_ZU ))
  TOT_T=$(( LAST_RT + LAST_ZT ))
  FREE_MB=$(( LAST_RT - LAST_RU ))

  COLS="$(tput cols 2>/dev/null || echo 120)"
  LINES="$(tput lines 2>/dev/null || echo 36)"
  LOG_ROWS=$(( LINES - 12 ))
  [ "$LOG_ROWS" -lt 0 ] && LOG_ROWS=0
  MAX_W=$(( COLS - 1 ))
  [ "$MAX_W" -lt 40 ] && MAX_W=40

  STATUS="\033[32mOK\033[0m"
  if [ "$LAST_RT" -gt 0 ]; then
    if [ "$FREE_MB" -lt 1200 ]; then
      STATUS="\033[31mCRÍTICO (kswapd saturado / riesgo de pantalla negra)\033[0m"
    elif [ "$FREE_MB" -lt 1800 ]; then
      STATUS="\033[33mPRESIÓN ALTA (cierra Chrome o WebKit si no los usas)\033[0m"
    fi
  fi

  # Redibujar en su sitio sin limpiar toda la pantalla (cero parpadeo)
  {
  printf '\033[H'
  printf "=== iDroid Monitor en vivo ===  %s  [Dispositivo: %s]\033[K\n" "$(date '+%Y-%m-%d %H:%M:%S')" "$SERIAL"
  printf "Filtrado: %s\033[K\n" "$LOG_FILTRADO"
  printf "Crudo:    %s\033[K\n" "$LOG_RAW"
  printf "Perfil de memoria %s  |  C captura iOS en Mac  %s\033[K\n" "$PROFILE" "$CAPTURE"
  draw_bar "RAM Física"   "$LAST_RU" "$LAST_RT"
  draw_bar "ZRAM Virtual" "$LAST_ZU" "$LAST_ZT"
  draw_bar "Total (8+8)"  "$TOT_U"   "$TOT_T"
  printf "\033[K\n"
  printf "  Libre física: %d MB  |  swappiness: %s  |  Estado: %b\033[K\n" "$FREE_MB" "$SWAPPINESS" "$STATUS"
  printf "\033[K\n"
  printf "%s\033[K\n" "--- Eventos en vivo (MEM / GPU / VIDEO / DISP / APP / SELIN / ERROR) | Ctrl+C salir ---"

  tail -n "$LOG_ROWS" "$LOG_FILTRADO" 2>/dev/null | cut -c1-"$MAX_W" | while IFS= read -r l; do
    printf "%s\033[K\n" "$l"
  done

  # Limpiar cualquier sobrante debajo de la última línea
  printf '\033[J'
  } | sed -n "1,$((LINES > 1 ? LINES - 1 : 1))p"
  if [[ $? == 0 && -n "$MEM_LINE" && $LAST_RT -gt 0 ]] && kill -0 "$LOGCAT_PID" 2>/dev/null; then
    LIVE=1
  else
    LIVE=0
  fi
  printf '\033[J'
  [[ "$INTERRUPTED" == 0 ]] || break
  if [[ -t 0 ]]; then
    if IFS= read -rsn 1 -t 2 key && [[ "$key" == [Cc] ]]; then
      if shot=$(ANDROID_SERIAL="$SERIAL" python3 "$SCRIPT_DIR/scripts/idroid-panel.py" captura-ios 2>>"$LOG_MAESTRO"); then
        CAPTURE=${shot##*/}
        printf '%s\n' "$shot" >> "$LOG_MAESTRO"
      else
        CAPTURE="captura fallida · revisar log Maestro"
      fi
    fi
  else
    sleep 2
  fi
done
trap 'exit 0' INT
cleanup
