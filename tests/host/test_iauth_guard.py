# SPDX-License-Identifier: GPL-3.0-or-later
"""Read-only guards and opt-in normal boot recovery on a simulated device."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
MODULES = ("TweakInject/AuthCompat.dylib", "TweakInject/AuthCompat.plist",
           "libellekit.dylib", "ellekit/MobileSafety.dylib", "ellekit/OldABI.dylib",
           "ellekit/libinjector.dylib", "ellekit/pspawn.dylib")
CRASH = "[2027-01-02 01:16:12 -05:00] SB crash occured: signal 5"
DIGEST = "0" * 64


class GuardTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        scripts = self.root / "scripts"
        scripts.mkdir()
        shutil.copy(ROOT / "maestro.sh", self.root / "maestro.sh")
        for script in ("iauth-guard.sh", "idroid-seguro.sh"):
            shutil.copy(ROOT / "scripts" / script, scripts)
        self.ref = self.root / "work/iauth-guard/SHA256SUMS"
        self.ref.parent.mkdir(parents=True)
        # An isolated fake run-as, never a real connection.
        self.env = dict(os.environ, ANDROID_HOME=str(self.root), ANDROID_SERIAL="fake")
        bin_dir = self.root / "platform-tools"
        bin_dir.mkdir()
        self.env["PATH"] = str(bin_dir) + os.pathsep + os.environ["PATH"]
        stub = bin_dir / "adb"
        stub.write_text("""#!/bin/sh
case "$*" in
  'shell date +%s') echo 12345 ;;
  'shell getprop ro.product.model') echo 'Infinix X6878' ;;
  'shell -T run-as dev.idroid.panel sh -s') exec sh -s ;;
  *'pm path dev.idroid.panel'*) printf '%064d\\n' 0 ;;
  'shell pidof -s dev.idroid.panel') exit 1 ;;
  'shell run-as dev.idroid.panel stat -c %i:%Z files/panel.sock')
    [ -e started ] && echo 33:12346 || echo 12:12000 ;;
  'shell run-as dev.idroid.panel test -S files/panel.sock') test -e started ;;
  *'/proc/net/unix'*) test -e started ;;
  'shell am start -W --activity-single-top -n dev.idroid.panel/.MainActivity')
    test ! -e files/root/private/var/mobile/.eksafemode || exit 1
    echo start >> started; echo 'Status: ok' ;;
  *) echo called > unexpected; exit 9 ;;
esac
""")
        stub.chmod(0o700)
        sha = bin_dir / 'sha256sum'
        sha.write_text('#!/bin/sh\nexec shasum -a 256 "$@"\n')
        sha.chmod(0o700)
        if sys.platform == 'darwin':
            stat = bin_dir / "stat"
            stat.write_text('#!/bin/sh\nexec /usr/bin/stat -f "%l:%z" "$3"\n')
            stat.chmod(0o700)
        self.var = self.root / "files/root/private/var"
        jb = self.var / "jb"
        jb.mkdir(parents=True)
        (jb / ".installed_dopamine").touch()
        self.prefs = self.root / "shared_prefs/panel.xml"
        self.prefs.parent.mkdir()
        self.prefs.write_text(''.join(f'<boolean name="{n}_enabled_iPhone14,7" value="true" />\n'
                                     for n in ('sileo', 'tweaks')))
        with self.ref.open("x") as out:
            for name in MODULES:
                path = jb / "usr/lib" / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(name.encode())
                print(hashlib.sha256(name.encode()).hexdigest(), " usr/lib/" + name, file=out)
        self.plugin = jb / "usr/lib" / MODULES[0]

    def check(self, *args):
        cmd = args or ("scripts/iauth-guard.sh",)
        result = subprocess.run(["bash", *cmd], env=self.env, cwd=self.root,
                                capture_output=True, timeout=8)
        self.diagnostic = result.stderr.decode()
        self.assertFalse((self.root / "unexpected").exists())
        return result.returncode

    def test_baseline_and_drift(self):
        self.assertEqual(self.check(), 0)
        self.plugin.write_bytes(b"changed")
        self.assertNotEqual(self.check(), 0)
        self.assertEqual(self.plugin.read_bytes(), b"changed")

    def test_recovery_stops_run_before_restart_or_install(self):
        flag = self.var / "mobile/.eksafemode"
        flag.parent.mkdir()
        flag.touch()
        for entry in ("maestro.sh", "scripts/idroid-seguro.sh"):
            self.assertNotEqual(self.check(entry), 0)
            self.assertIn("7/7 archivos intactos", self.diagnostic)
            self.assertIn(".eksafemode", self.diagnostic)
            self.assertTrue(flag.exists())

    def test_no_alternative_boot_modes(self):
        for mode in ("--reiniciar", "--run-only", "--monitor", "--safe", "--rebuild-gpu"):
            self.assertEqual(self.check("maestro.sh", mode), 2)

    def pinned_crash(self):
        flag = self.var / "mobile/.eksafemode"
        flag.parent.mkdir()
        flag.write_text(CRASH)
        (self.ref.parent / "normal-boot").write_text("fake " + DIGEST + "\n")
        return flag

    def test_recover_once_and_keep_backup(self):
        flag = self.pinned_crash()
        self.assertNotEqual(self.check(), 0)
        self.assertEqual(flag.read_text(), CRASH)
        args = ("scripts/iauth-guard.sh", "--normal-boot", DIGEST)
        self.assertEqual(self.check(*args), 0, self.diagnostic)
        self.assertFalse(flag.exists())
        receipt = self.ref.parent / "recovery-pending/backup"
        saved = self.root / "files" / receipt.read_text().strip() / flag.name
        self.assertEqual(saved.read_text(), CRASH)
        self.assertEqual(self.check(), 0)
        flag.write_text(CRASH)
        self.assertNotEqual(self.check(*args), 0)
        self.assertEqual(flag.read_text(), CRASH)
        self.assertEqual(saved.read_text(), CRASH)

    def test_studio_run_and_stability_window(self):
        flag = self.pinned_crash()
        # Use the real monitor's rearm function with simulated time. No real
        # app, network, publisher or interactive dashboard is involved.
        monitor = (ROOT / "monitor_idroid.sh").read_text()
        begin = monitor.index("confirm_recovery() {")
        end = monitor.index("offer_sync() {", begin)
        (self.root / "monitor_idroid.sh").write_text(monitor[begin:end] + """
set -eu
test "$1" = --run && test "$2" = 33:12346 && test "$4" = 12345 || exit 3
RUN_DIGEST=$3 SERIAL=$ANDROID_SERIAL SCRIPT_DIR=$PWD LOG_MAESTRO=test.log
BOOT_MODE=normal-iauth IAUTH_OK=1 NORMAL_SINCE=-1
panel_matches() { return 0; }
home_ready() { return 0; }
SECONDS=1
confirm_recovery
SECONDS=40
BOOT_MODE=pendiente
confirm_recovery
BOOT_MODE=normal-iauth
SECONDS=50
confirm_recovery
SECONDS=85
confirm_recovery
test -d work/iauth-guard/recovery-pending
SECONDS=111
confirm_recovery
test ! -e work/iauth-guard/recovery-pending
""")
        self.assertEqual(self.check("maestro.sh"), 0, self.diagnostic)
        self.assertEqual((self.root / "started").read_text(), "start\n")
        self.assertFalse(flag.exists())
        self.assertIn("60 s", (self.root / "test.log").read_text())
        self.assertEqual(len(list(self.ref.parent.glob("pre-run-springboard.*/backup"))), 1)

    def test_guard_blocks_unsafe_recovery(self):
        flag = self.pinned_crash()
        args = ("scripts/iauth-guard.sh", "--normal-boot", DIGEST)
        self.assertNotEqual(self.check(*args[:-1], "1" * 64), 0)
        self.assertEqual(flag.read_text(), CRASH)
        for invalid in ("", "manual", CRASH + "\nextra", CRASH + "\0"):
            flag.write_text(invalid)
            self.assertNotEqual(self.check(*args), 0)
            self.assertEqual(flag.read_text(), invalid)
        flag.write_text(CRASH)
        for extra in (self.root / "work/panel-run.json", self.plugin.with_name("Other.dylib"),
                      self.plugin.parent.parent / "ellekit/.safemode"):
            extra.touch()
            self.assertNotEqual(self.check(*args), 0)
            self.assertEqual(flag.read_text(), CRASH)
            extra.rename(extra.with_suffix(".disabled"))
        self.plugin.write_bytes(b"changed")
        self.assertNotEqual(self.check(*args), 0)
        self.assertEqual(flag.read_text(), CRASH)

    def test_recovery_does_not_mask_drift(self):
        flag = self.var / "mobile/.eksafemode"
        flag.parent.mkdir()
        flag.write_text("SB crash")
        self.plugin.write_bytes(b"changed")
        self.assertNotEqual(self.check(), 0)
        self.assertIn("cambió o falta", self.diagnostic)
        self.assertNotIn("7/7", self.diagnostic)
        self.assertEqual(flag.read_text(), "SB crash")

    def test_other_recovery_flags_also_stop_run(self):
        for name in ("jb/var/mobile/.eksafemode", "jb/usr/lib/ellekit/.safemode",
                     "idroid/safe-mode.txt"):
            flag = self.var / name
            flag.parent.mkdir(parents=True, exist_ok=True)
            flag.touch()
            self.assertNotEqual(self.check(), 0)
            self.assertIn("Modo seguro detectado", self.diagnostic)
            self.assertTrue(flag.exists())
            flag.rename(flag.with_name(flag.name + ".saved"))

    def test_missing_and_disabled(self):
        self.plugin.rename(self.plugin.with_suffix(".bak"))
        self.assertNotEqual(self.check(), 0)
        self.assertFalse(self.plugin.exists())

    def test_disabled_injection(self):
        self.prefs.write_text(self.prefs.read_text().replace('true', 'false'))
        self.assertNotEqual(self.check(), 0)

    def test_missing_baseline_never_learns(self):
        self.ref.rename(self.ref.with_suffix(".old"))
        self.assertNotEqual(self.check(), 0)
        self.assertFalse(self.ref.exists())

    def test_unconfigured_guest(self):
        self.ref.parent.rename(self.root / "elsewhere")
        self.assertEqual(self.check(), 0)


if __name__ == "__main__":
    unittest.main()
