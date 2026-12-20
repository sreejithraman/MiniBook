#!/usr/bin/env python3
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
"""Run Scripts/changelog.py in a throwaway repository."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/changelog.py"


class ChangelogTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        (self.root / "Scripts").mkdir()
        shutil.copy(SCRIPT, self.root / "Scripts")
        self.write("project.yml", '    MARKETING_VERSION: "1.2.0"\n')
        self.write("App/TestFlight.txt", "Please try it.\n")
        self.write("App/MiniBook/View.swift", "old")
        self.changelog("- Older entry.")
        self.git("init", "-q")
        self.base = self.commit()

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def changelog(self, *lines, version="1.2.0"):
        self.write("CHANGELOG.md", "\n".join(
            ["# Changelog", "", "- Not an entry.", "", f"## {version}", "", *lines, "",
             "## 1.1.0", "", "- Last version."]) + "\n")

    def git(self, *args):
        return subprocess.run(
            ["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
             *args], cwd=self.root, check=True, capture_output=True, text=True).stdout.strip()

    def commit(self):
        self.git("add", "-A")
        self.git("commit", "-qm", "x", "--allow-empty")
        return self.git("rev-parse", "HEAD")

    def run_script(self, *args, description=""):
        return subprocess.run([self.root / "Scripts/changelog.py", *args], input=description,
                              capture_output=True, encoding="utf-8")

    def notes(self, *args):
        result = self.run_script("notes", *args)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.rstrip("\n")

    def check(self, description=""):
        self.commit()
        return self.run_script("check", self.base, description=description).returncode == 0

    def test_new_entries_lead_and_wrapped_lines_join(self):
        self.changelog("- New entry that", "  wraps → here.", "- Older entry.")
        self.assertEqual(self.notes("1.2.0", self.base),
                         "New in this build:\n• New entry that wraps → here.\n\nPlease try it.\n\n"
                         "Also in 1.2.0:\n• Older entry.")

    def test_a_build_with_no_new_entry_says_so(self):
        self.assertEqual(self.notes("1.2.0", self.base),
                         "This build has no changes you should notice.\n\nPlease try it.\n\n"
                         "Also in 1.2.0:\n• Older entry.")

    def test_without_the_last_beta_the_version_is_one_list(self):
        expected = "New in 1.2.0:\n• Older entry.\n\nPlease try it."
        self.assertEqual(self.notes("1.2.0"), expected)
        self.assertEqual(self.notes("1.2.0", "0" * 40), expected)

    def test_long_notes_drop_the_oldest_entries_and_link_to_the_rest(self):
        self.changelog("- Newest.", *(f"- Entry {n} " + "é" * 90 + "." for n in range(60)))
        for args in [("1.2.0",), ("1.2.0", self.base)]:
            notes = self.notes(*args)
            self.assertLessEqual(len(notes), 4000)
            self.assertGreater(len(notes), 3800)
            self.assertIn("• Newest.\n• Entry 0 ", notes)
            self.assertNotIn("Entry 59 ", notes)
            self.assertIn("Please try it.", notes)
            self.assertRegex(notes, r"Full list: https://\S+$")

    def test_the_newest_entry_is_never_dropped(self):
        self.write("App/TestFlight.txt", "a" * 2000)
        self.changelog(*(f"- {n}" + "x" * 999 for n in range(5)))
        for args in [("1.2.0",), ("1.2.0", self.base)]:
            notes = self.notes(*args)
            self.assertLessEqual(len(notes), 4000)
            self.assertIn(":\n• 0xxx", notes)

    def test_text_too_long_to_fit_fails_in_every_comparison(self):
        self.changelog("- " + "x" * 1001)
        self.assertNotEqual(self.run_script("notes").returncode, 0)
        self.assertNotEqual(self.run_script("notes", "1.2.0", self.base).returncode, 0)
        self.assertFalse(self.check())
        self.changelog("- Older entry.")
        self.write("App/TestFlight.txt", "a" * 2001)
        self.assertNotEqual(self.run_script("notes").returncode, 0)

    def test_an_entry_merged_after_a_version_change_still_reaches_testers(self):
        file = self.root / "CHANGELOG.md"
        file.write_text(file.read_text() + "- Late entry.\n")
        notes = self.notes("1.2.0", self.base)
        self.assertTrue(notes.startswith("New in this build:\n• Late entry.\n\n"), notes)
        self.assertNotIn("Last version.", notes)

    def test_notes_default_to_the_project_version(self):
        self.assertEqual(self.notes(), self.notes("1.2.0"))

    def test_a_version_without_a_section_fails(self):
        self.changelog("- Entry.", version="1.3.0")
        self.assertNotEqual(self.run_script("notes").returncode, 0)
        self.assertFalse(self.check("Changelog: none"))

    def test_app_changes_need_an_entry(self):
        for path in ["App/MiniBook/View.swift", "Packages/Kit/Sources/Kit/Session.swift",
                     "App/MiniBook/Café.swift", "Package.swift"]:
            with self.subTest(path):
                self.write(path, "new")
                self.assertFalse(self.check("Mentions Changelog: none in passing"))
                self.assertFalse(self.check("Changelog:\nnone"))
                self.changelog("- ", "- Older entry.")
                self.assertFalse(self.check())
                self.assertTrue(self.check("Summary\r\n\r\nChangelog: none\r\n"))
                self.changelog("- New entry.", "- Older entry.")
                self.assertTrue(self.check())
                self.git("reset", "-q", "--hard", self.base)

    def test_removing_shipped_code_needs_an_entry(self):
        (self.root / "App/MiniBook/View.swift").unlink()
        self.assertFalse(self.check())

    def test_an_entry_under_another_version_does_not_count(self):
        self.write("App/MiniBook/View.swift", "new")
        file = self.root / "CHANGELOG.md"
        file.write_text(file.read_text() + "- Filed in the wrong place.\n")
        self.assertFalse(self.check())

    def test_tests_and_docs_need_no_entry(self):
        for path in ["App/MiniBookUITests/A.swift", "Packages/Kit/Tests/KitTests/A.swift",
                     "Packages/Kit/Sources/KitTestSupport/A.swift", "Docs/a.md", "Scripts/a.sh"]:
            self.write(path, "new")
        self.assertTrue(self.check())


if __name__ == "__main__":
    unittest.main()
