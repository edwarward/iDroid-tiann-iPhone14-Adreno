# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise the actual device transaction against a private fake procfs."""
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

mod = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts/x6878-memory.py"))
target = mod["TARGET"]


class MemoryTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.fs = Path(self.tmp.name)
        self.before = {"BOOT": ("b" * 36, "12345")}
        for i, (key, desired) in enumerate(target.items(), 10):
            value = "80" if key == "watermark_scale_factor" else "100" if key == "swap" else "0"
            proc = key in mod["ADJ"]
            self.before[key] = (str(i) if proc else "0", "999" if proc else "0", value)
            (self.fs / key).write_text(value + "\n")

    def apply(self, state, plan):
        script = mod["transaction"](state, plan)
        # Replace only the Android-specific discovery and path selection.
        self.assertTrue(script.startswith(mod["COMMON"]))
        code = f"""
boot=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
uid=12345
panel={state["panel"][0]}
location() {{ file="$PWD/$1"; [ "$2" = 0 ] || [ "$3" = 999 ]; }}
""" + script[len(mod["COMMON"]):]
        self.assertNotIn("/proc/", code)
        self.assertNotIn("/sys/", code)
        return subprocess.run(["/bin/sh"], input=code, text=True, capture_output=True,
                              cwd=self.fs)

    def current(self):
        return {**self.before, **{k: (*self.before[k][:2], (self.fs / k).read_text().strip())
                                 for k in target}}

    def test_apply_idempotent_and_restore(self):
        for _ in range(2):
            r = self.apply(self.current(), target)
            self.assertEqual(r.returncode, 0, r)
            self.assertIn("VERIFIED", r.stdout)
            self.assertEqual({k: self.current()[k][2] for k in target}, target)
        now = self.current()
        self.assertEqual(self.apply(now, mod["restore_plan"](self.before, now)).returncode, 0)
        self.assertEqual(self.current(), self.before)

    def test_mid_transaction_conflict(self):
        (self.fs / "gpu").write_text("5\n")
        before = self.current()
        r = self.apply(self.before, target)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("ROLLBACK", r.stdout)
        self.assertEqual(self.current(), before)

    def test_reused_pid(self):
        changed = {**self.before, "SpringBoard": ("17", "1222", "0")}
        self.assertNotEqual(self.apply(changed, target).returncode, 0)
        self.assertEqual(self.current(), self.before)
        self.assertNotIn("SpringBoard", mod["restore_plan"](self.before, changed))

    def test_reboot_and_invalid_backup(self):
        with self.assertRaises(ValueError):
            mod["restore_plan"](self.before, {**self.before, "BOOT": ("c" * 36, "12345")})
        for raw in ("panel 0 0 0", "swap 0 0 invalid", "gpu 10 1 0;echo", "unknown 0 0 1"):
            with self.assertRaises(ValueError):
                mod["parse"](raw)

    def test_no_root(self):
        code = 'getprop() { echo "Infinix X6878"; }; id() { echo 2000; };\n' + mod["COMMON"]
        r = subprocess.run(["/bin/sh"], input=code, text=True, capture_output=True)
        self.assertEqual(r.returncode, 0)
        self.assertIn("SKIP sin-root", r.stdout)


if __name__ == "__main__":
    unittest.main()
