#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export PATH="$sdk/platform-tools:$PATH"
: "${ANDROID_SERIAL:?Selecciona el Infinix con ANDROID_SERIAL}"
out=build/infinix-16/vip-externo
mkdir -p "$out"
ndk=${ANDROID_NDK:-$sdk/ndk/29.0.14206865}
compiler=("$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android33-clang++)
"${compiler[0]}" -O2 -Wall -Wextra -Werror -std=c++20 -static-libstdc++ tools/control-vip/panel-probe.cpp -o "$out/panel-probe"
[[ $# == 3 && "$1" =~ ^[0-9]+$ && "$2" =~ ^[0-9]+$ && "$3" =~ ^[0-9]+$ ]]
pkg=dev.idroid.panel
remote=$(adb shell run-as "$pkg" mktemp files/dev/probe16.XXXXXX)
[[ "$remote" =~ ^files/dev/probe16\.[a-zA-Z0-9]{6}$ ]]
trap 'adb shell run-as "$pkg" unlink "$remote" >/dev/null' EXIT
adb shell -T "run-as $pkg sh -c 'cat > $remote && chmod 700 $remote'" <"$out/panel-probe"
adb shell run-as "$pkg" "$remote" "$1" "$2" "$3"
