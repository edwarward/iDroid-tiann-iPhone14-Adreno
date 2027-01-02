#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Local integrity check. Only known plugin files, no account data.
# Provision work/iauth-guard/SHA256SUMS independently from a verified backup.
# Default is read-only. A pinned Studio Run may archive one crash marker.
set -eu
umask 077
cd "$(dirname "$0")/.."
dir=work/iauth-guard
[[ -e "$dir" || -L "$dir" ]] || exit 0
stop() {
    printf 'Protección de iAuth · %s. Revisa la copia local antes de reiniciar.\n' "$1" >&2
    exit 1
}
ref="$dir/SHA256SUMS"
[[ -d "$dir" && ! -L "$dir" && -f "$ref" && ! -L "$ref" && -s "$ref" ]] ||
    stop 'referencia ausente o no válida'
[[ -n "${ANDROID_SERIAL:-}" ]] || stop 'falta seleccionar el dispositivo'

# No preference data leaves the device. Check the files even in recovery.
actual=$(adb shell -T run-as dev.idroid.panel sh -s <<'DEVICE'
set -eu
check() { printf '%s\n' "$1"; exit 0; }
for name in tweaks_enabled_iPhone14,7 sileo_enabled_iPhone14,7; do
    grep -Fq "<boolean name=\"$name\" value=\"true\" />" shared_prefs/panel.xml ||
        check preferences
done
cd files
if [ -e .sileo-installing ] || [ -L .sileo-installing ]; then check bootstrap; fi
cd root/private/var
cd jb
[ -f Library/dpkg/status ] || [ -f .installed_dopamine ] || check bootstrap
for f in usr/lib/TweakInject/AuthCompat.dylib usr/lib/TweakInject/AuthCompat.plist \
         usr/lib/libellekit.dylib usr/lib/ellekit/MobileSafety.dylib usr/lib/ellekit/OldABI.dylib \
         usr/lib/ellekit/libinjector.dylib usr/lib/ellekit/pspawn.dylib; do
    [ -f "$f" ] && [ -s "$f" ] && [ ! -L "$f" ] || check missing
    sha256sum "$f" || check missing
done
cd ..
for flag in jb/var/mobile/.eksafemode jb/usr/lib/ellekit/.safemode idroid/safe-mode.txt mobile/.eksafemode; do
    if [ -e "$flag" ] || [ -L "$flag" ]; then
        printf 'recovery %s\n' "$flag"
        break
    fi
done
DEVICE
) || stop 'no se pudo verificar el invitado'
case "$actual" in
    preferences) stop 'Sileo o la carga de extensiones están desactivados' ;;
    bootstrap) stop 'instalación de Sileo incompleta' ;;
esac
hashes=$(printf '%s\n' "$actual" | sed '/^recovery /d')
[[ "$(printf '%s\n' "$hashes" | grep -Ec '^[0-9a-f]{64}  usr/lib/' || true)" == 7 ]] &&
    printf '%s\n' "$hashes" | cmp -s "$ref" - || stop 'cambió o falta un componente de iAuth o ElleKit'
if [[ "$hashes" != "$actual" ]]; then
    case "${actual##*$'\n'}" in
        'recovery mobile/.eksafemode') ;;
        *) stop '7/7 archivos intactos. Modo seguro detectado en el invitado' ;;
    esac
    [[ "${1:-}" == --normal-boot && -f "$dir/normal-boot" && ! -L "$dir/normal-boot" ]] ||
        stop '7/7 archivos intactos. Modo seguro de ElleKit (.eksafemode). Revisa el fallo de SpringBoard y sus extensiones'
    [[ "${2:-}" =~ ^[0-9a-f]{64}$ && ! -e work/panel-run.json && ! -L work/panel-run.json ]] ||
        stop 'recuperación incompatible con una actualización'
    printf '%s %s\n' "$ANDROID_SERIAL" "$2" | cmp -s "$dir/normal-boot" - ||
        stop 'el dispositivo o APK difiere del arranque verificado'

    # Never touch an intentional safe mode, another crash loop, an active
    # installation, or an unrecognised extension. The only file moved is
    # ElleKit's regular, single-line SpringBoard crash note.
    pending="$dir/recovery-pending"
    mkdir "$pending" 2>/dev/null || stop 'ya se intentó recuperar SpringBoard y falta confirmar un Home estable'
    archive_crash() {
        adb shell -T run-as dev.idroid.panel sh -s <<'RECOVER'
set -eu
umask 077
export LC_ALL=C
cd files
for part in root root/private root/private/var root/private/var/mobile; do
    [ -d "$part" ] && [ ! -L "$part" ] || exit 1
done
base=root/private/var
for other in .sileo-installing "$base/jb/var/mobile/.eksafemode" \
             "$base/jb/usr/lib/ellekit/.safemode" "$base/idroid/safe-mode.txt"; do
    [ ! -e "$other" ] && [ ! -L "$other" ] || exit 1
done
set -- "$base"/jb/usr/lib/TweakInject/*.dylib
[ "$#" = 1 ] && [ "$1" = "$base/jb/usr/lib/TweakInject/AuthCompat.dylib" ] || exit 1
note=$base/mobile/.eksafemode
[ -f "$note" ] && [ ! -L "$note" ] || exit 1
line=$(head -c 80 "$note")
printf '%s\n' "$line" | grep -Eq '^\[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} [+-][0-9]{2}:[0-9]{2}\] SB crash occur(r)?ed: signal [1-9][0-9]?$' || exit 1
[ "$(printf '%s\n' "$line" | wc -l)" -eq 1 ] || exit 1
[ "$(stat -c '%h:%s' "$note")" = "1:${#line}" ] || exit 1
dest=$(mktemp -d pre-run-springboard.XXXXXXXX) || exit 1
mv "$note" "$dest/.eksafemode" || exit 1
printf '%s\n' "$dest"
RECOVER
    }
    if ! saved=$(archive_crash); then
        # Only an empty lock owned by this attempt can be released here.
        rmdir "$pending" 2>/dev/null || true
        stop 'marca de recuperación o extensiones no reconocidas'
    fi
    [[ "$saved" =~ ^pre-run-springboard\.[A-Za-z0-9]+$ ]] || stop 'no se confirmó el respaldo de la marca'
    printf '%s\n' "$saved" > "$pending/backup"
    echo "SpringBoard · marca respaldada en files/$saved · un intento de inicio normal"
    # A new crash or changed module must fail closed, never recurse in repair mode.
    exec bash "$0"
fi
