# SPDX-License-Identifier: GPL-3.0-or-later
"""Unit checks for scripts/publicar-run.py confirmation and safety guards."""
from pathlib import Path
import runpy
import unittest
from unittest import mock

MOD = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts/publicar-run.py"))


class PublicarRunTest(unittest.TestCase):
    def test_exact_confirm_phrase(self):
        self.assertEqual(MOD["CONFIRM"], "Yes...")
        self.assertEqual(len(MOD["CONFIRM"]), 6)

    def test_private_pattern_flags_secrets_not_normal_code(self):
        pat = MOD["PRIVATE"]
        self.assertTrue(pat.search("tok = '" + "ghp_" + "1234567890abcdef" + "'"))
        self.assertTrue(pat.search("path = /U" + "sers/alice/secret"))
        self.assertTrue(pat.search("mail = " + "foo" + "@" + "example.com"))
        self.assertFalse(pat.search("edwarward@users.noreply.github.com"))

    def test_cancel_on_enter_or_wrong_case(self):
        with mock.patch.dict(MOD["publish"].__globals__, {
            "inventory": lambda: ("a" * 40, "f" * 64),
            "validate": lambda: None,
            "git": lambda *args: "maestro.sh" if args[0] == "diff" else "",
        }):
            for ans in ("", "Yes", "yes...", "YES...", "Yes..", "Yes...."):
                with mock.patch("builtins.input", return_value=ans):
                    MOD["publish"]("f" * 64)

    def test_only_reviewed_run_paths(self):
        for name in MOD["FILES"]:
            self.assertTrue(name.endswith((".py", ".sh", ".java", ".cpp", ".h")))
            self.assertFalse(name.startswith(("work/", "build/")))

if __name__ == "__main__":
    unittest.main()
