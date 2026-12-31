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

SERIAL="$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1; exit}')"
if [ -z "$SERIAL" ]; then
  echo "ERROR: No hay dispositivo Android conectado por adb."
  exit 1
fi

touch "$LOG_RAW" "$LOG_FILTRADO"

LOGCAT_PID=""
CLEANED=0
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
}
trap cleanup EXIT
trap 'exit 0' INT TERM

# 2) Captura continua de logcat en segundo plano (sin ruido de adbd/sensores)
(
  adb -s "$SERIAL" logcat -T 1 -v time 2>/dev/null \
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

while true; do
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
  printf "\033[K\n"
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
  printf '\033[J'
  sleep 2
done
