# SPDX-License-Identifier: GPL-3.0-or-later
"""Use synthetic payloads only. Never contact a phone in the release tests."""
import hashlib
from pathlib import Path
import runpy
import unittest
from unittest import mock

mod = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts/actualizacion-run.py"))


class UpdateTest(unittest.TestCase):
    def test_exact_scope_and_signer(self):
        old, new = Path(__file__).resolve(), Path(__file__).resolve().with_name("test_publicar_run.py")
        before = {"classes.dex": 1, "lib/arm64-v8a/libikernel.so": 1, "AndroidManifest.xml": 1}
        after = {k: v + int(k != "AndroidManifest.xml") for k, v in before.items()}
        digest = lambda f: hashlib.sha256(f.read_bytes()).hexdigest()
        ticket = {"before": digest(old), "after": digest(new)}
        signer = "certificate SHA-256 digest: " + "a" * 64
        def check(plan, second, contents):
            with mock.patch.dict(mod["verify"].__globals__, {
                    "command": mock.Mock(side_effect=[signer, second]),
                    "payload": mock.Mock(side_effect=[before, contents])}), mock.patch.dict("os.environ"):
                mod["verify"](plan, old, new)
        check(ticket, signer, after)
        panel = {**ticket, "scope": "panel"}
        dex_only = {**before, "classes.dex": 2}
        check(panel, signer, dex_only)
        with self.assertRaises(ValueError):
            check(panel, signer, after)
        with self.assertRaises(ValueError):
            check(ticket, signer, dex_only)
        with self.assertRaises(ValueError):
            check({**ticket, "scope": "unknown"}, signer, after)
        with self.assertRaises(ValueError):
            check(ticket, signer.replace("aaaa", "bbbb"), after)
        with self.assertRaises(ValueError):
            check(ticket, signer, {**after, "AndroidManifest.xml": 2})
        with self.assertRaises(ValueError):
            check({**ticket, "after": "0"*64}, signer, after)
        with self.assertRaises(ValueError):
            check(ticket, signer, {**after, "assets/new": 1})

    def test_no_split_or_unknown_package(self):
        for output in ("", "package:/tmp/base.apk", "package:/data/app/x/base.apk\npackage:/other.apk"):
            with mock.patch.dict(mod["installed"].__globals__, {"command": lambda *a: output}):
                with self.assertRaises(ValueError):
                    mod["installed"]()


if __name__ == "__main__":
    unittest.main()
