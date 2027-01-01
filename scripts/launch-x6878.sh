#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Launch the existing installation even when ADB has no elevated privileges.
set -eu
cd "$(dirname "$0")/.."
export PATH="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools:$PATH"
[ "$(adb shell getprop ro.product.model | tr -d '\r')" = 'Infinix X6878' ] ||
  { echo 'Expected Infinix X6878. Check ANDROID_SERIAL.' >&2; exit 1; }
case "$#" in
  0) ;;
  1) [ "$1" = --install ] || exit 2
     adb install --no-incremental -r build/apk/idroid.apk ;;
  *) exit 2 ;;
esac
adb shell am start -W --activity-single-top -n dev.idroid.panel/.MainActivity
python3 scripts/x6878-memory.py --apply --wait 18 ||
  echo "No se confirmó el perfil de memoria. Revisa la salida anterior." >&2
