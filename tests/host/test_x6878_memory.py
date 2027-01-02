# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise the actual device transaction against a private fake procfs."""
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

mod = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts/x6878-memory.py"))
lease = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts/x6878-session.py"))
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

    def test_refresh_only_the_same_foreground_panel(self):
        now = self.current()
        self.assertEqual(mod["refresh_plan"](now, "10", "1:2"), {})
        self.assertEqual(self.apply(now, target).returncode, 0)
        now = self.current()
        for value in ("-1000", "900", "-100", "100"):
            now["panel"] = ("10", "999", value)
            self.assertEqual(mod["refresh_plan"](now, "10", "1:2"), {})
        now["panel"] = ("10", "999", "0")
        plan = mod["refresh_plan"](now, "10", "1:2")
        self.assertEqual(plan, {"panel": "-1000"})
        self.assertIn('panel.sock)" = "1:2"', mod["transaction"](now, plan, "1:2"))
        for pid, session in [("11", "1:2"), ("10", "1:2;echo")]:
            with self.assertRaises(ValueError):
                mod["refresh_plan"](now, pid, session)

    def test_lmkd_lease(self):
        # Never run host or device commands. Model a connected phone entirely in Bash.
        stub = """
pid=10 session=1:2
id() { echo 0; }
pidof() { echo 10; }
stat() { echo 1:2; }
sleep() { :; }
getprop() {
    case "$1" in
        ro.product.model) echo 'Infinix X6878';;
        ro.lmk.swap_util_max) echo 77;;
        init.svc.lmkd) echo running;;
        "$a") echo "$va";;
        "$b") echo "$vb";;
    esac
}
setprop() {
    case "$1" in
        "$a") va=$2;;
        "$b") [ "$fail" = 1 ] && return 1; vb=$2;;
        *) exit 4;;
    esac
    echo "values=[$va][$vb]"
}
"""
        def run(prelude, pulses="live\n"):
            return subprocess.run(["/bin/bash", "-c", stub + prelude + lease["PROBE"] + lease["WATCH"]],
                                  input=pulses, text=True, capture_output=True, cwd=self.fs)
        normal = run("va= vb= fail=0\n")
        self.assertEqual(normal.returncode, 0, normal)
        self.assertIn("values=[100][5]\nACTIVE", normal.stdout)
        self.assertTrue(normal.stdout.endswith("values=[][]\nRESTORED\n"))
        for visible, expected in ((True, 4), (False, 3)):
            name = "dev.idroid.panel" if visible else "other"
            focus = "dumpsys() { echo probe >> probes-" + name + "; echo topResumedActivity " + name + "/.MainActivity; }\n"
            test = run("va= vb= fail=0\n" + focus, "foreground\n" * 4)
            self.assertEqual(test.returncode, 0, test)
            self.assertEqual((self.fs / ("probes-" + name)).read_text().count("probe"), expected)
            self.assertTrue(test.stdout.endswith("RESTORED\n"))
        failed = run("va= vb= fail=1\n")
        self.assertNotEqual(failed.returncode, 0)
        self.assertTrue(failed.stdout.endswith("values=[][]\nRESTORED\n"))
        for prelude in ("va=95 vb=5", "id() { echo 2000; }", "session=1:3"):
            skipped = run(prelude + "\n")
            self.assertEqual(skipped.returncode, 3)
            self.assertNotIn("values=", skipped.stdout)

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
