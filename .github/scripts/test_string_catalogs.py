#!/usr/bin/env python3
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
"""Run Scripts/sync-string-catalogs.py on a made-up build of a throwaway checkout."""
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/sync-string-catalogs.py"
APP = "App/MiniBook/Resources/Localizable.xcstrings"
WIDGETS = "App/MiniBookWidgets/Localizable.xcstrings"
KIT = "Packages/Kit/Sources/Kit/Resources/Localizable.xcstrings"


class StringCatalogTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        (self.root / "Scripts").mkdir()
        shutil.copy(SCRIPT, self.root / "Scripts")
        for catalog in (APP, WIDGETS, KIT):
            self.write(catalog, '{"sourceLanguage" : "en", "strings" : {}, "version" : "1.0"}')
        self.build("MiniBook", "App/MiniBook/View.swift", "Connect", "Naïve “quotes”")
        self.build("MiniBookWidgets", "App/MiniBook/Shared.swift", "Computers")
        self.build("Kit", "Packages/Kit/Sources/Kit/Kit.swift", "Waking…")
        self.assertEqual(self.run_script().returncode, 0)

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def extraction(self, target, source):
        # An archive's intermediates are a folder deeper than a build's.
        folder = "DerivedData/Build/Intermediates.noindex/ArchiveIntermediates/App/IntermediateBuildFilesPath"
        return f"{folder}/{target}.build/{Path(source).stem}.stringsdata"

    def build(self, target, source, *keys):
        self.write(self.extraction(target, source), json.dumps(
            {"source": str(self.root / source), "tables": {"Localizable": [{"key": key, "comment": ""} for key in keys]}}))

    def run_script(self, *arguments):
        return subprocess.run([sys.executable, self.root / "Scripts/sync-string-catalogs.py", *arguments], capture_output=True, text=True)

    def catalogs(self):
        return {path: (self.root / path).read_text(encoding="utf-8") for path in (APP, WIDGETS, KIT)}

    def assertFails(self, *expected):
        before = self.catalogs()
        result = self.run_script("--check")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        for text in expected:
            self.assertIn(text, result.stdout)
        self.assertEqual(self.catalogs(), before, "a check changes nothing")

    def test_what_the_script_wrote_passes(self):
        self.assertIn("Naïve “quotes”", self.catalogs()[APP])
        result = self.run_script("--check")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_new_string_fails_until_it_is_added(self):
        self.build("Kit", "Packages/Kit/Sources/Kit/Kit.swift", "Waking…", "Unlock")
        self.assertFails(f"::error::{KIT}: missing 'Unlock'")
        self.run_script()
        self.assertEqual(self.run_script("--check").returncode, 0)

    def test_a_string_that_is_gone_fails(self):
        self.build("MiniBook", "App/MiniBook/View.swift", "Connect")
        self.assertFails(f"::error::{APP}: no longer used 'Naïve “quotes”'")

    def test_a_widget_string_is_looked_for_in_the_widgets_catalog(self):
        self.build("MiniBookWidgets", "App/MiniBook/Shared.swift", "Computers", "Connect")
        self.assertFails(f"::error::{WIDGETS}: missing 'Connect'")

    def test_a_target_without_extracted_strings_is_not_taken_for_checked(self):
        (self.root / self.extraction("Kit", "Kit.swift")).unlink()
        self.assertFails(f"::error::{KIT}: no strings were extracted")

    def test_a_translated_string_that_is_gone_is_kept(self):
        catalog = json.loads(self.catalogs()[APP])
        catalog["strings"]["Connect"] = {"localizations": {"de": {"stringUnit": {"state": "translated", "value": "Verbinden"}}}}
        self.write(APP, json.dumps(catalog))
        self.build("MiniBook", "App/MiniBook/View.swift", "Naïve “quotes”")
        self.run_script()
        self.assertIn("Verbinden", self.catalogs()[APP])
        self.assertEqual(self.run_script("--check").returncode, 0)

    def test_a_checkout_behind_a_link_is_the_same_checkout(self):
        # As in macOS's temporary folder: Xcode writes /var for what is really /private/var.
        elsewhere = tempfile.TemporaryDirectory()
        self.addCleanup(elsewhere.cleanup)
        link = Path(elsewhere.name).resolve() / "link"
        link.symlink_to(self.root)
        for extraction in self.root.glob("DerivedData/**/*.stringsdata"):
            extraction.write_text(extraction.read_text(encoding="utf-8").replace(str(self.root), str(link)), encoding="utf-8")
        result = self.run_script("--check")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_without_a_build_it_fails(self):
        shutil.rmtree(self.root / "DerivedData")
        self.assertNotEqual(self.run_script("--check").returncode, 0)


if __name__ == "__main__":
    unittest.main()
