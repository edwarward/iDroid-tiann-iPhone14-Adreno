#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Java/resource preview only. Reuse the local panel's signed native payload.
# No deployment, device connection, firmware preparation or previous build cleanup.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
jbr="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
if [[ -x "$jbr/bin/javac" ]]; then export JAVA_HOME="$jbr"; export PATH="$JAVA_HOME/bin:$PATH"; fi
jar="$sdk/platforms/android-37.0/android.jar"
[[ -f "$jar" ]] || jar="$sdk/platforms/android-37/android.jar"
bt="$sdk/build-tools/$(ls "$sdk/build-tools" | sort -V | tail -1)"
base=build/apk/idroid.apk
[[ -r "$base" && -r "$jar" && -r build/debug.keystore ]] || {
    echo "Se necesitan la compilación local original, su clave de depuración y Android SDK 37." >&2
    exit 1
}
out=$(mktemp -d build/panel-preview.XXXXXXXX)
echo "$out"
shasum -a 256 "$base" > "$out/original.sha256"
"$bt/apksigner" verify --print-certs "$base" > "$out/original-signature.txt"
# Keep the installed build's version code. A Git commit count can be smaller
# than a local release number, which would make this a downgrade.
version=$("$bt/aapt2" dump badging "$base" | sed -n "s/^package: name='dev.idroid.panel' versionCode='\([0-9]*\)'.*/\1/p")
[[ "$version" =~ ^[0-9]+$ ]] || { echo "No se pudo validar la versión base." >&2; exit 1; }
mkdir "$out"/{classes,hidden-classes,gen,dex}
"$bt/aapt2" compile --dir app/res -o "$out/res.zip"
"$bt/aapt2" link --debug-mode -I "$jar" --manifest app/AndroidManifest.xml \
    --java "$out/gen" --version-name "$(git rev-parse --short HEAD)-panel-preview" \
    --version-code "$version" -o "$out/base.apk" "$out/res.zip"
if [[ -d app/hidden-api ]]; then
    find app/hidden-api -name '*.java' > "$out/stubs.txt"
    javac --release 8 -Xlint:-options -cp "$jar" -d "$out/hidden-classes" "@$out/stubs.txt"
fi
cp_java="$jar:$out/hidden-classes"
runtime=()
for lib in app/libs/runtime/*.jar; do
    [[ -f "$lib" ]] || continue
    cp_java="$cp_java:$lib"
    runtime+=("$lib")
done
find app/src "$out/gen" -name '*.java' > "$out/src.txt"
javac --release 8 -Xlint:-options -cp "$cp_java" -d "$out/classes" "@$out/src.txt"
find "$out/classes" -name '*.class' > "$out/dex.txt"
if (( ${#runtime[@]} )); then printf '%s\n' "${runtime[@]}" >> "$out/dex.txt"; fi
"$bt/d8" --lib "$jar" --min-api 26 --output "$out/dex" "@$out/dex.txt"
python3 - "$base" "$out" <<'PY'
from pathlib import Path
import sys, zipfile
base, out = sys.argv[1], Path(sys.argv[2])
with zipfile.ZipFile(base) as old, zipfile.ZipFile(out / 'base.apk', 'a') as new:
    for entry in old.infolist():
        if entry.filename.startswith(('assets/', 'lib/')):
            new.writestr(entry, old.read(entry))
    for dex in (out / 'dex').glob('classes*.dex'):
        new.write(dex, dex.name, zipfile.ZIP_DEFLATED)
PY
apk="$out/idroid-preview.apk"
"$bt/zipalign" 4 "$out/base.apk" "$out/aligned.apk"
"$bt/apksigner" sign --ks build/debug.keystore --ks-pass pass:android --key-pass pass:android \
    --out "$apk" "$out/aligned.apk"
"$bt/apksigner" verify --print-certs "$apk" > "$out/preview-signature.txt"
cmp "$out/original-signature.txt" "$out/preview-signature.txt"
python3 - "$base" "$apk" <<'PY'
import sys, zipfile, hashlib
def payload(path):
    with zipfile.ZipFile(path) as apk:
        if apk.testzip() or 'classes.dex' not in apk.namelist():
            raise SystemExit("APK incompleto")
        return {n: hashlib.sha256(apk.read(n)).digest() for n in apk.namelist()
                if n.startswith(('lib/', 'assets/'))}
old = payload(sys.argv[1])
if not old or old != payload(sys.argv[2]):
    raise SystemExit("Carga nativa distinta")
print(len(old), "entradas de bibliotecas y recursos idénticas")
PY
shasum -a 256 -c "$out/original.sha256"
shasum -a 256 "$apk"
