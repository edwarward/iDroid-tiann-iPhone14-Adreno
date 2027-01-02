#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Consume one local, pretested APK ticket for the selected X6878. No ticket by default."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
TICKET = ROOT / "work/panel-run.json"
CHANGES = {"classes.dex", "lib/arm64-v8a/libikernel.so"}
SIGNATURES = {"META-INF/MANIFEST.MF", "META-INF/DEBUG.SF", "META-INF/DEBUG.RSA"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def command(*args, timeout=45):
    return subprocess.run(args, check=True, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          text=True, timeout=timeout).stdout.strip()


def sha(file):
    h = hashlib.sha256()
    with file.open("rb") as reader:
        for chunk in iter(lambda: reader.read(262144), b""):
            h.update(chunk)
    return h.hexdigest()


def installed():
    result = command("adb", "shell", "pm", "path", "dev.idroid.panel")
    require(re.fullmatch(r"package:/data/app/[A-Za-z0-9/_.=~+-]+/base\.apk", result), "APK dividido o ausente")
    return command("adb", "shell", "sha256sum", result[8:]).split()[0]


def payload(path):
    with zipfile.ZipFile(path) as z:
        require(len(z.namelist()) == len(set(z.namelist())), "APK ambiguo")
        return {name: hashlib.sha256(z.read(name)).digest()
                for name in z.namelist() if name not in SIGNATURES}


def verify(ticket, old, new):
    for path, key in [(old, "before"), (new, "after")]:
        require(path.resolve() == path and path.is_file() and sha(path) == ticket[key],
                "respaldo o candidato diferente")
    sdk = Path(os.getenv("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
    bt = sdk / "build-tools/36.0.0"
    jbr = Path("/Applications/Android Studio.app/Contents/jbr/Contents/Home")
    if (jbr / "bin/java").is_file():
        os.environ["JAVA_HOME"] = str(jbr)
    def signer(path):
        report = command(bt / "apksigner", "verify", "--print-certs", path)
        return re.findall(r"certificate SHA-256 digest: ([a-f0-9]{64})", report)
    base = signer(old)
    require(len(base) == 1 and signer(new) == base, "firma distinta")
    a, b = payload(old), payload(new)
    scope = ticket.get("scope", "panel-kernel")
    require(scope in ("panel", "panel-kernel"), "alcance de actualización desconocido")
    changes = {"classes.dex"} if scope == "panel" else CHANGES
    require(a.keys() == b.keys() and {k for k in a if a[k] != b[k]} == changes,
            "el contenido no coincide con los componentes probados")


def run(apply):
    require(TICKET.resolve() == TICKET and TICKET.stat().st_uid == os.getuid()
            and TICKET.stat().st_mode & 0o077 == 0, "el plan local debe ser privado")
    contents = TICKET.read_bytes()
    plan = json.loads(contents)
    stamp = plan["date"]
    require(re.fullmatch(r"[0-9]{8}_[0-9]{6}", stamp), "fecha no válida")
    ident = os.environ["ANDROID_SERIAL"]
    require(hashlib.sha256(ident.encode()).hexdigest() == plan["target"]
            and command("adb", "shell", "getprop", "ro.product.model") == "Infinix X6878",
            "el equipo seleccionado cambió")
    folder = ROOT / "work/backups" / stamp
    old = folder / "installed.apk"
    new = ROOT / "build" / ("validacion-" + stamp) / "candidate.apk"
    verify(plan, old, new)
    require(command(sys.executable, "-B", ROOT / "scripts/publicar-run.py", "--snapshot") ==
            plan["sources"], "código distinto al probado")
    require(installed() == plan["before"], "la instalación actual cambió")
    if not apply:
        return
    # Only one process can reserve this attempt. Never repeat on the next Run,
    # including if the connection drops while Package Manager is installing.
    with (folder / "run-attempt.json").open("xb") as reservation:
        reservation.write(contents)
    require(TICKET.read_bytes() == contents, "plan sustituido")
    TICKET.rename(folder / "run-consumed.json")
    require(sha(new) == plan["after"] and installed() == plan["before"], "APK distinto")
    print("Actualización firmada · misma versión y datos · respaldo verificado", flush=True)
    result = command("adb", "install", "--no-incremental", "-r", str(new), timeout=180)
    require("Success" in result.splitlines() and installed() == plan["after"], "verificar la instalación")
    print("Instalación verificada", plan["after"])


if __name__ == "__main__":
    try:
        require(sys.argv[1:] in (["--verify"], ["--apply"]), "falta modo")
        run(sys.argv[1] == "--apply")
    except (OSError, KeyError, ValueError, TypeError, zipfile.BadZipFile, subprocess.SubprocessError) as error:
        sys.exit("Run detenido sin borrar datos. " + str(error))
