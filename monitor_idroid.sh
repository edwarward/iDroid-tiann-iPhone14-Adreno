#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -u
umask 077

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
GUARD_PID=""
RUN_PID=""
PROFILE_ATTEMPTS=0
NEUTRAL_SAMPLES=0
LAST_REFRESH=-60
REFRESH_OK=1
HOME_SEEN=0
BOOT_MODE="pendiente"
LAST_MODE_CHECK=-30
CHECK_IAUTH=0
IAUTH_OK=1
NORMAL_SINCE=-1
if [[ -e "$SCRIPT_DIR/work/iauth-guard" || -L "$SCRIPT_DIR/work/iauth-guard" ]]; then
  CHECK_IAUTH=1
fi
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

# A PID or a socket alone can outlive the iOS session. Check the same
# readiness marker used by HomeReady.java, including after logcat rotates.
panel_matches() {
  [[ "$RUN_PID" =~ ^[1-9][0-9]*$ ]] &&
    [[ "$(adb -s "$SERIAL" shell pidof -s dev.idroid.panel 2>/dev/null | tr -d '\r')" == "$RUN_PID" ]] &&
    [[ "$(adb -s "$SERIAL" shell run-as dev.idroid.panel stat -c '%i:%Z' files/panel.sock 2>/dev/null | tr -d '\r')" == "$RUN_SESSION" ]]
}
home_ready() {
  local ready
  ready=$(adb -s "$SERIAL" shell run-as dev.idroid.panel stat -c %Y files/root/private/var/idroid/home-ready 2>/dev/null | tr -d '\r')
  [[ "$ready" =~ ^[0-9]+$ && "$ready" -ge "${RUN_SESSION#*:}" ]]
}
# Inspect the guest's boot flags and the presence of the installed module
# only. Never read a credential, log a command line or clear recovery flags.
boot_mode() {
  adb -s "$SERIAL" shell '
    cd /data/user/0/dev.idroid.panel/files || exit 1
    for f in root/private/var/mobile/.eksafemode root/private/var/jb/var/mobile/.eksafemode \
             root/private/var/jb/usr/lib/ellekit/.safemode root/private/var/idroid/safe-mode.txt; do
      if [ -e "$f" ]; then echo seguro; exit 0; fi
    done
    p=$(pidof -s dev.idroid.panel) || exit 1
    u=$(stat -c %u ..) || exit 1
    group=/sys/fs/cgroup/apps/uid_${u}/pid_$p
    gpu=0 auth=0
    for pid in $(cat "$group/cgroup.procs"); do
      read -r name 2>/dev/null <"/proc/$pid/comm" || continue
      case "$name" in
        libgpuhost.so) gpu=1 ;;
        akd) if grep -qF "/TweakInject/AuthCompat.dylib" "/proc/$pid/maps" 2>/dev/null; then auth=1; fi ;;
      esac
      if [ "$gpu$auth" = 11 ]; then break; fi
    done
    if [ "$gpu" != 1 ]; then echo pendiente
    elif [ ! -f root/private/var/jb/usr/lib/TweakInject/AuthCompat.dylib ]; then echo normal
    elif [ "$auth" = 1 ]; then echo normal-iauth
    else echo sin-confirmar; fi' 2>/dev/null | tr -d '\r'
}
# Rearm only the attempt handed to this monitor. A previous Run, an early
# Ctrl+C or a second crash must never clear a newer attempt's interlock.
confirm_recovery() {
  local dir="$SCRIPT_DIR/work/iauth-guard" saved="${IDROID_RECOVERY:-}"
  [[ "$saved" =~ ^pre-run-springboard\.[A-Za-z0-9]+$ ]] || return 0
  if [[ "$BOOT_MODE" != normal-iauth || "$IAUTH_OK" != 1 ]]; then
    NORMAL_SINCE=-1
    return 0
  fi
  if (( NORMAL_SINCE < 0 )); then NORMAL_SINCE=$SECONDS; fi
  (( SECONDS - NORMAL_SINCE >= 60 )) || return 0
  [[ -d "$dir/recovery-pending" && ! -L "$dir/recovery-pending" &&
     ! -e "$dir/$saved" && ! -L "$dir/$saved" ]] || return 0
  printf '%s %s\n' "$SERIAL" "$RUN_DIGEST" | cmp -s "$dir/normal-boot" - || return 0
  printf '%s\n' "$saved" | cmp -s "$dir/recovery-pending/backup" - || return 0
  panel_matches && home_ready || return 0
  if mv "$dir/recovery-pending" "$dir/$saved"; then
    echo "Recuperación confirmada · Home normal con iAuth durante 60 s" >> "$LOG_MAESTRO"
    unset IDROID_RECOVERY
  fi
}
offer_sync() {
  [[ $INTERRUPTED == 1 && $LIVE == 1 && $HOME_SEEN == 1 && $PROFILE_DONE == 1 && $REFRESH_OK == 1 &&
     -t 0 && -t 1 && "${IDROID_PUBLISH_SNAPSHOT:-}" =~ ^[0-9a-f]{64}$ ]] || return 0
  [[ -z "${IDROID_RECOVERY:-}" ]] || return 0
  panel_matches && home_ready || return 0
  local mode
  mode=$(boot_mode)
  case "$mode" in normal|normal-iauth) ;; *) return 0 ;; esac
  if [[ $CHECK_IAUTH == 1 ]]; then
    [[ $IAUTH_OK == 1 && "$mode" == normal-iauth && -d "$SCRIPT_DIR/work/iauth-guard" ]] || return 0
    ANDROID_SERIAL="$SERIAL" bash "$SCRIPT_DIR/scripts/iauth-guard.sh" || return 0
  fi
  local digest
  digest=$(adb -s "$SERIAL" shell 'p=$(pm path dev.idroid.panel | sed -n "s/^package:\(.*\/base.apk\)$/\1/p"); [ -f "$p" ] && sha256sum "$p"' 2>/dev/null | awk 'NR==1{print $1}')
  [[ "$digest" == "$RUN_DIGEST" ]] || return 0
  grep -aEq "(lowmemorykiller.*Kill .dev.idroid.panel. \\($RUN_PID\\)|ANR in dev.idroid.panel|FATAL EXCEPTION.*dev.idroid.panel)" "$LOG_RAW" && return 0
  python3 -B "$SCRIPT_DIR/scripts/publicar-run.py" "$IDROID_PUBLISH_SNAPSHOT" || true
}
cleanup() {
  [ "$CLEANED" -eq 1 ] && return
  CLEANED=1
  if [[ -n "$GUARD_PID" ]]; then
    if [[ $INTERRUPTED == 1 && $PROFILE_DONE == 1 && $LIVE == 1 && $HOME_SEEN == 1 ]] &&
       panel_matches && home_ready && kill -USR1 "$GUARD_PID" 2>/dev/null; then
      echo "Perfil temporal ligado al invitado en primer plano" >> "$LOG_MAESTRO"
    else
      kill -TERM "$GUARD_PID" 2>/dev/null || true
      wait "$GUARD_PID" || { PROFILE_DONE=-1; echo "Revisar la restauración de lmkd en $LOG_MAESTRO"; }
    fi
  fi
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
# Own the actual logcat PID. Closing it also closes the filter's stdin.
adb -s "$SERIAL" logcat -T "$LOG_FROM" -v time 2>/dev/null > >(
  awk -v raw="$LOG_RAW" -v out="$LOG_FILTRADO" '
    # Do not retain adb command contents, input events or authentication material.
    /adbd.*service requested|sensors-hal|WifiScoreCard|HiberK hiber_report|PHH-Power.*mtkpower/ { next }
    tolower($0) ~ /inputconnection|keyevent|inputdispatcher|authkit|appleaccount|appleid|password|passcode|authorization|bearer |token[=:]|cookie[=:]|@/ { next }
    { print $0 >> raw; fflush(raw) }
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

  printf "  %-14s %b[%s%s]\033[0m %3d%%  (%5d / %5d MiB)\033[K\n" \
    "$label" "$color" "$bar_fill" "$bar_empty" "$pct" "$used" "$total"
}

# Lectura inicial de swappiness (solo lectura; requiere root para modificarla)
SWAPPINESS="$(adb -s "$SERIAL" shell "cat /proc/sys/vm/swappiness 2>/dev/null" | tr -d '\r' | head -n 1 || true)"
[ -z "$SWAPPINESS" ] && SWAPPINESS="n/d"

LAST_RU=0; LAST_RT=0; LAST_ZU=0; LAST_ZT=0

# Activar pantalla alternativa y ocultar cursor (elimina el parpadeo)
printf '\033[?1049h\033[?7l\033[?25l\033[2J\033[H'

# Start the host guard at socket creation, before the burst of boot daemons.
# The child owns its Android connection and restores the original settings on EOF.
if [[ -n "$RUN_SESSION" ]]; then
  RUN_PID=$(adb -s "$SERIAL" shell pidof -s dev.idroid.panel 2>/dev/null | tr -d '\r')
  if [[ -f "$SCRIPT_DIR/work/x6878-perfil-local" ]] && panel_matches; then
    ANDROID_SERIAL="$SERIAL" python3 -Bu "$SCRIPT_DIR/scripts/x6878-session.py" "$RUN_SESSION" "$RUN_PID" </dev/null >> "$LOG_MAESTRO" 2>&1 &
    GUARD_PID=$!
  fi
fi
while [[ "$INTERRUPTED" == 0 ]]; do
  if [[ -n "$RUN_SESSION" && $PROFILE_DONE -ge 0 ]]; then
    if ! panel_matches; then
      PROFILE_DONE=-1
      PROFILE="cambió la sesión · Run pendiente"
      [[ -z "$GUARD_PID" ]] || kill -TERM "$GUARD_PID" 2>/dev/null || true
    elif [[ $HOME_SEEN == 0 ]] && home_ready; then
      HOME_SEEN=1
      echo "Home de la sesión actual confirmado" >> "$LOG_MAESTRO"
    fi
    # Wait for the core processes before protecting the parents. Child processes
    # would otherwise inherit the panel's priority during the first fork.
    if [[ $PROFILE_DONE == 0 ]]; then
      PROFILE_ATTEMPTS=$((PROFILE_ATTEMPTS + 1))
      if ANDROID_SERIAL="$SERIAL" python3 -B "$SCRIPT_DIR/scripts/x6878-memory.py" --apply --wait 1 --require-applied >> "$LOG_MAESTRO" 2>&1; then
        PROFILE_DONE=1
        PROFILE="verificado · esperando Home"
      elif [[ $HOME_SEEN == 1 && $PROFILE_ATTEMPTS -ge 3 ]]; then
        PROFILE_DONE=-1
        PROFILE="sin confirmar · revisar log Maestro"
      fi
    fi
    if [[ $PROFILE_DONE == 1 && $HOME_SEEN == 1 ]]; then
      if (( SECONDS - LAST_MODE_CHECK >= 15 )); then
        LAST_MODE_CHECK=$SECONDS
        mode=$(boot_mode) || mode=""
        if [[ $CHECK_IAUTH == 1 && $IAUTH_OK == 1 ]]; then
          if [[ ! -d "$SCRIPT_DIR/work/iauth-guard" || "$mode" == seguro || "$mode" == normal ]] ||
             ! ANDROID_SERIAL="$SERIAL" bash "$SCRIPT_DIR/scripts/iauth-guard.sh" >> "$LOG_MAESTRO" 2>&1; then
            IAUTH_OK=0
            echo "Revisar iAuth antes de reiniciar. Se conserva la sesión actual." >> "$LOG_MAESTRO"
          fi
        fi
        if [[ "$mode" != "$BOOT_MODE" ]]; then
          case "$mode" in
            normal|normal-iauth|seguro|sin-confirmar) BOOT_MODE=$mode ;;
            *) BOOT_MODE=pendiente ;;
          esac
          echo "Modo de iOS $BOOT_MODE" >> "$LOG_MAESTRO"
        fi
        confirm_recovery
      fi
      case "$BOOT_MODE" in
        normal-iauth) PROFILE="Home OK · normal · iAuth cargado" ;;
        normal) PROFILE="Home OK · normal" ;;
        seguro) PROFILE="modo seguro · publicación bloqueada" ;;
        sin-confirmar) PROFILE="Home OK · iAuth sin confirmar" ;;
        *) PROFILE="Home OK · comprobando modo" ;;
      esac
      if [[ -n "${IDROID_RECOVERY:-}" && "$BOOT_MODE" == normal-iauth ]]; then
        PROFILE="Home normal · verificando estabilidad durante 60 s"
      fi
      if [[ $IAUTH_OK == 0 ]]; then PROFILE="revisar iAuth · publicación bloqueada"; fi
    fi
  fi
  # One sample. Keep byte counters out of Android shell arithmetic (32-bit
  # mksh overflows before the panel reaches 2 GiB). RAM already includes zRAM.
  MEM_LINE="$(adb -s "$SERIAL" shell '
    cat /proc/meminfo
    echo "zram $(cat /sys/block/zram0/mm_stat 2>/dev/null)"
    echo "lmk $(getprop persist.device_config.lmkd_native.swap_util_max) / $(getprop persist.device_config.lmkd_native.swap_free_low_percentage) $(getprop ro.lmk.swap_util_max)"
    p=$(pidof -s dev.idroid.panel) || exit 0
    u=$(stat -c %u /data/user/0/dev.idroid.panel) || exit 0
    g=/sys/fs/cgroup/apps/uid_${u}/pid_$p
    echo "panel $p $(cat /proc/$p/oom_score_adj)"
    echo "guest $(cat "$g/memory.current") $(cat "$g/memory.swap.current")"
  ' 2>/dev/null | tr -d '\r' | awk '
    BEGIN {z=adj=gp=gs=panel=policy="n/d"}
    /^MemTotal:/     {mt=$2}
    /^MemAvailable:/ {ma=$2}
    /^SwapTotal:/    {st=$2}
    /^SwapFree:/     {sf=$2}
    /^zram / && $4 ~ /^[0-9]+$/ {z=int($4/1048576)}
    /^guest / && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ {gp=int($2/1048576); gs=int($3/1048576)}
    /^panel / && $2 ~ /^[1-9][0-9]*$/ && $3 ~ /^-?[0-9]+$/ {panel=$2; adj=$3}
    /^lmk / && $2 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ {policy=$2 "/" $4}
    /^lmk / && $2 == "/" && $3 ~ /^[0-9]+$/ {policy="base-" $3}
    END {
      if (mt > 0 && ma != "" && ma <= mt && sf <= st) {
        ru = int((mt - ma) / 1024)
        rt = int(mt / 1024)
        zu = (st > 0) ? int((st - sf) / 1024) : 0
        zt = (st > 0) ? int(st / 1024) : 0
        printf "%d %d %d %d %s %s %s %s %s %s\n", ru, rt, zu, zt, z, gp, gs, panel, adj, policy
      }
    }
  ')"

  z=n/d gp=n/d gs=n/d panel=n/d adj=n/d policy=n/d
  if [ -n "$MEM_LINE" ]; then
    read -r ru rt zu zt z gp gs panel adj policy <<< "$MEM_LINE"
    if [[ "$ru" =~ ^[0-9]+$ && "$rt" =~ ^[0-9]+$ && "$rt" -gt 0 ]]; then
      LAST_RU=$ru; LAST_RT=$rt; LAST_ZU=$zu; LAST_ZT=$zt
    fi
  fi

  # Revalidate a foreground reset across consecutive samples. Only renew
  # the panel, never the global VM controls or any other app.
  if [[ -n "$GUARD_PID" && $PROFILE_DONE == 1 && $HOME_SEEN == 1 && "$panel" == "$RUN_PID" &&
        "$adj" == 0 && $INTERRUPTED == 0 ]] && kill -0 "$GUARD_PID" 2>/dev/null; then
    NEUTRAL_SAMPLES=$((NEUTRAL_SAMPLES + 1))
    REFRESH_OK=0
    if (( NEUTRAL_SAMPLES >= 3 && SECONDS - LAST_REFRESH >= 30 )) && panel_matches && home_ready; then
      LAST_REFRESH=$SECONDS
      ANDROID_SERIAL="$SERIAL" python3 -B "$SCRIPT_DIR/scripts/x6878-memory.py" \
        --refresh-panel "$RUN_PID" "$RUN_SESSION" --require-applied >> "$LOG_MAESTRO" 2>&1 || true
    fi
  else
    NEUTRAL_SAMPLES=0
    if [[ "$panel" == "$RUN_PID" && "$adj" == -1000 ]]; then REFRESH_OK=1; fi
  fi
  if [[ $REFRESH_OK == 0 ]]; then PROFILE="prioridad del panel pendiente"; fi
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
      STATUS="\033[31mRAM disponible baja\033[0m"
    elif [ "$FREE_MB" -lt 1800 ]; then
      STATUS="\033[33mRAM disponible limitada\033[0m"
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
  draw_bar "Swap usado" "$LAST_ZU" "$LAST_ZT"
  printf "  zRAM en RAM: %s MiB  |  iDroid: %s MiB RAM + %s MiB swap  |  LMKD solicitado: %s  |  adj kernel: %s\033[K\n" "$z" "$gp" "$gs" "$policy" "$adj"
  printf "\033[K\n"
  printf "  Disponible: %d MiB  |  swappiness: %s  |  Estado: %b\033[K\n" "$FREE_MB" "$SWAPPINESS" "$STATUS"
  printf "\033[K\n"
  printf "%s\033[K\n" "--- Eventos en vivo (MEM / GPU / VIDEO / DISP / APP / SELIN / ERROR) | Ctrl+C salir ---"

  tail -n "$LOG_ROWS" "$LOG_FILTRADO" 2>/dev/null | cut -c1-"$MAX_W" | while IFS= read -r l; do
    printf "%s\033[K\n" "$l"
  done

  # Limpiar cualquier sobrante debajo de la última línea
  printf '\033[J'
  } | sed -n "1,$((LINES > 1 ? LINES - 1 : 1))p"
  render_status=$?
  [[ "$INTERRUPTED" == 0 ]] || break
  if [[ $render_status == 0 && -n "$MEM_LINE" && $LAST_RT -gt 0 ]] && kill -0 "$LOGCAT_PID" 2>/dev/null; then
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
