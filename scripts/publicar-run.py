#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Publish only the same locally tested launch scripts after an interactive Run."""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO = "edwarward/iDroid-tiann-iPhone14-Adreno"
URL = "https://github.com/edwarward/iDroid-tiann-iPhone14-Adreno.git"
CONFIRM = "Yes..."  # exact 6 chars: Y, e, s, ., ., .
FILES = ("maestro.sh", "monitor_idroid.sh", "scripts/idroid-panel.py",
         "scripts/idroid-seguro.sh", "scripts/x6878-memory.py",
         "scripts/x6878-session.py", "scripts/publicar-run.py",
         "tests/host/test_x6878_memory.py", "tests/host/test_publicar_run.py")
# No recursive adds, binaries, generated assets, logs, profiles or keys.
PRIVATE = re.compile(
    r"(?i)(/U" r"sers/[^/\s]+/|[a-z0-9._%+-]+@(?!(?:users\.noreply\.github\.com)\b)"
    r"[a-z0-9.-]+\.[a-z]{2,}|-----BEGIN [A-Z ]*PRIVATE KEY|(?:gh[pousr]_|github_pat_)[a-z0-9_]{12,}"
    r"|(?:password|token|api_key|ssid|device_id|serial)\s*[:=]\s*['" + '"' + r"]?[a-z0-9_-]{7,}"
    r"|(?:[0-9a-f]{2}:){5}[0-9a-f]{2}|[0-9]{7,}[a-z][0-9]{5,})")
ENV = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_AUTHOR_NAME="edwarward",
           GIT_COMMITTER_NAME="edwarward", GIT_AUTHOR_EMAIL="edwarward@users.noreply.github.com",
           GIT_COMMITTER_EMAIL="edwarward@users.noreply.github.com")


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, env=ENV, check=True,
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          text=True, timeout=90).stdout.strip()


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def inventory():
    require(git("branch", "--show-current") == "main", "rama diferente de main")
    require(git("remote", "get-url", "--push", "--all", "edwarward") == URL and
            git("remote", "get-url", "--all", "edwarward") == URL, "destino inesperado")
    require(not git("diff", "--cached", "--name-only"), "hay cambios preparados por separado")
    head = git("rev-parse", "--verify", "HEAD")
    return head, inventory_hash(head)


def inventory_hash(head):
    digest = hashlib.sha256(head.encode())
    for name in FILES:
        p = ROOT / name
        require(p.resolve() == p and p.is_file() and p.stat().st_size < 256 * 1024, name)
        data = p.read_bytes()
        require(b"\0" not in data and not PRIVATE.search(data.decode()), "revisar datos en " + name)
        digest.update(name.encode() + b"\0" + bytes([bool(p.stat().st_mode & 0o111)]) +
                      hashlib.sha256(data).digest())
    return digest.hexdigest()


def validate():
    for name in FILES:
        if name.endswith(".sh"):
            subprocess.run(["bash", "-n", name], cwd=ROOT, check=True)
        else:
            compile((ROOT / name).read_bytes(), name, "exec")
    for test in FILES:
        if test.startswith("tests/"):
            subprocess.run([sys.executable, "-B", test], cwd=ROOT, check=True,
                           stdin=subprocess.DEVNULL, timeout=30, capture_output=True)
    git("diff", "--check", "HEAD", "--", *FILES)


def publish(expected):
    head, fingerprint = inventory()
    require(fingerprint == expected, "los archivos cambiaron durante el Run")
    validate()
    names = set(git("diff", "--name-only", "HEAD", "--", *FILES).splitlines())
    names.update(git("ls-files", "--others", "--exclude-standard", "--", *FILES).splitlines())
    require(names <= set(FILES), "archivos inesperados")
    if not names:
        print("Sin cambios nuevos en los archivos de Run.")
        return
    print("Solo arranque, monitor y pruebas en edwarward/iDroid-tiann-iPhone14-Adreno · main")
    print("\n".join("  " + n for n in sorted(names)))
    if input("¿Actualizar GitHub? Escribe Yes... para publicar o Enter para cancelar [No] ") != CONFIRM:
        print("GitHub sin cambios.")
        return
    require(git("ls-remote", "--exit-code", "--heads", "edwarward", "refs/heads/main").split()
            == [head, "refs/heads/main"], "main remoto difiere de la base probada")
    require(inventory() == (head, fingerprint), "se modificó la ejecución validada")
    git("add", "--", *sorted(names))
    git("diff", "--cached", "--check")
    require(set(git("diff", "--cached", "--name-only").splitlines()) == names, "el índice cambió")
    for name in names:
        require(git("rev-parse", ":" + name) == git("hash-object", "--no-filters", name),
                "el contenido preparado cambió")
    require(inventory_hash(head) == fingerprint and git("rev-parse", "HEAD") == head, "cambió la base")
    tree = git("write-tree")
    git("commit", "-s", "-m", "Validate iDroid Run, scope memory tuning and guard publishing")
    commit = git("rev-parse", "HEAD")
    require(git("rev-parse", "HEAD^{tree}") == tree and git("rev-parse", "HEAD^") == head and
            git("branch", "--show-current") == "main" and
            git("remote", "get-url", "--push", "--all", "edwarward") == URL, "revisar commit local")
    git("push", "--no-follow-tags", "edwarward", commit + ":refs/heads/main")
    require(git("ls-remote", "--exit-code", "--heads", "edwarward", "refs/heads/main").split()
            == [commit, "refs/heads/main"], "falta confirmar el remoto")
    print("GitHub verificado en main", commit[:12])
    upload_release_apk()


def upload_release_apk():
    apk = ROOT / "build/apk/idroid.apk"
    if not apk.is_file():
        print("Release APK omitido: no existe build/apk/idroid.apk.")
        return
    gh = shutil.which("gh")
    if not gh:
        print("Release APK omitido: gh CLI no está instalado en este Mac.")
        return
    auth = subprocess.run([gh, "auth", "status"], stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, timeout=15)
    if auth.returncode != 0:
        print("Release APK omitido: gh CLI no está autenticado.")
        return
    latest = subprocess.run([gh, "release", "view", "--repo", REPO, "--json", "tagName", "-q", ".tagName"],
                            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
    if latest.returncode != 0 or not latest.stdout.strip():
        print("Release APK omitido: no se encontró un release existente en", REPO)
        return
    tag = latest.stdout.strip()
    subprocess.run([gh, "release", "upload", tag, str(apk), "--clobber", "--repo", REPO],
                   check=True, stdin=subprocess.DEVNULL, timeout=180)
    print("Release APK actualizado en", REPO, "tag", tag)


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["--snapshot"]:
            print(inventory()[1])
        elif len(sys.argv) == 2 and sys.stdin.isatty() and sys.stdout.isatty():
            publish(sys.argv[1])
        else:
            sys.exit(2)
    except (OSError, ValueError, EOFError, KeyboardInterrupt, subprocess.SubprocessError) as exc:
        sys.exit("Publicación detenida. Revisa git status y el remoto. " + str(exc))
