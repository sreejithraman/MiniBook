#!/usr/bin/env python3
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
"""Checks which tests Scripts/ui-tests.py chooses, and that what it names is there."""
import fnmatch
import importlib.util
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("ui_tests", ROOT / "Scripts/ui-tests.py")
ui_tests = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ui_tests)
SESSION = "App/MiniBook/Session/"


class Choosing(unittest.TestCase):
    def setUp(self):
        self.tests = ui_tests.suites()
        self.normal = [test for test in self.tests if not ui_tests.is_named(test, ui_tests.ON_REQUEST)]

    def chosen(self, *paths):
        return ui_tests.for_changes(paths, self.tests)[0]

    def test_every_test_is_found(self):
        written = "\n".join(path.read_text() for path in (ROOT / ui_tests.TESTS).glob("*.swift"))
        self.assertEqual(len(self.tests), len(re.findall(r"\bfunc test", written)))
        self.assertFalse([test for test in self.tests if test.startswith("None/")])

    def test_every_name_and_pattern_fits_something(self):
        known = set(self.tests) | {test.split("/")[0] for test in self.tests}
        areas = [name for _, area in ui_tests.AREAS if isinstance(area, list) for name in area]
        for name in ui_tests.ON_REQUEST + ui_tests.EVERYDAY + areas:
            self.assertIn(name, known)
        files = subprocess.run(["git", "ls-files"], cwd=ROOT, check=True, capture_output=True, text=True).stdout.splitlines()
        for pattern, _ in ui_tests.AREAS:
            self.assertTrue(fnmatch.filter(files, pattern), pattern)
        self.assertLessEqual(set(ui_tests.EVERYDAY), set(self.normal))

    def test_a_change_gets_its_tests(self):
        self.assertEqual(self.chosen("CHANGELOG.md", "Docs/testing.md"), [])
        everyday = sorted(ui_tests.EVERYDAY)
        self.assertEqual(sorted(self.chosen("Packages/SwiftSSH2/Sources/SwiftSSH2/Session.swift", "README.md")), everyday)
        dictation = self.chosen(SESSION + "DictationBar.swift")
        self.assertEqual(sorted(dictation), sorted(everyday + [test for test in self.normal if test.startswith("DictationTests/")]))

    def test_a_change_to_input_gets_the_tests_for_stray_input(self):
        kit, everyday = "Packages/MiniBookKit/Sources/MiniBookKit/", set(ui_tests.EVERYDAY)
        for path in [kit + "DeckTouchRecognizer.swift", kit + "TitlePanelState.swift", "Packages/RemoteDesktopInteraction/Sources/RemoteDesktopInteraction/ModifierLatch.swift"]:
            chosen = set(self.chosen(path))
            self.assertLess(everyday, chosen)
            self.assertLess(chosen, set(self.normal), path)
            for test in ["SessionFlowTests/testOnlyTheHandleMovesTheToolbar", "MoreMenuTests/testKeysPressedInMoreStayThere",
                         "TitlePanelInputTests/testPanelsKeepAHardwareKeyboardsKeys", "ToolbarTests/testKeysPressedInShortcutsStayThere"]:
                self.assertIn(test, chosen, path)
        self.assertNotIn("SessionFlowTests/testChoosesAnAppIcon", chosen)
        self.assertFalse([test for test in ui_tests.stray_checks() if test.startswith("XCUI")])

    def test_a_file_without_an_area_gets_the_normal_suite(self):
        for path in [SESSION + "SessionScreen.swift", SESSION + "New.swift", "Package.swift", "App/MiniBookUITests/Support.swift", "project.yml", "New/Thing",
                     "App/MiniBook/SSHKeys/SSHKeysView.swift", "App/MiniBook/Settings/SettingsView.swift", SESSION + "FileDropHandler.swift",
                     "Packages/RemoteDesktopCore/Sources/RemoteDesktopSimulated/SimulatedSession.swift"]:
            self.assertEqual(self.chosen("README.md", SESSION + "DictationBar.swift", path), self.normal, path)

    def test_a_changed_test_runs_unless_it_is_on_request(self):
        chosen = self.chosen("App/MiniBookUITests/WakeOnLANTests.swift")
        self.assertTrue([test for test in chosen if test.startswith("WakeOnLANTests/")])
        self.assertEqual(sorted(self.chosen("App/MiniBookUITests/ScreenshotTests.swift")), sorted(ui_tests.EVERYDAY))

    def test_shares_are_the_whole_and_about_as_long(self):
        times = ui_tests.read_times()
        shares = [ui_tests.share(self.normal, number, 4) for number in range(1, 5)]
        self.assertEqual(sorted(sum(shares, [])), sorted(self.normal))
        long = [sum(times.get(test, 0) for test in share) for share in shares]
        self.assertLess(max(long) - min(long), max(times.values()))

    def test_changed_files_include_what_is_not_committed(self):
        with tempfile.TemporaryDirectory() as folder:
            def git(*arguments):
                subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *arguments], cwd=folder, check=True, capture_output=True)
            here = pathlib.Path(folder)
            git("init", "-b", "main")
            for name in ["kept", "moved", "edited"]:
                (here / name).write_text(name * 20)
            git("add", ".")
            git("commit", "-m", "one")
            git("switch", "-c", "topic")
            git("mv", "moved", "new place")
            git("commit", "-m", "two")
            (here / "edited").write_text("other")
            (here / "added").write_text("new")
            root, ui_tests.ROOT = ui_tests.ROOT, here
            try:
                self.assertEqual(ui_tests.changed_files("main"), ["added", "edited", "moved", "new place"])
            finally:
                ui_tests.ROOT = root


if __name__ == "__main__":
    unittest.main()
