#!/usr/bin/env python3
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
"""Check release preparation with no GitHub or App Store Connect access."""
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Scripts"))
import prepare_release as release


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.version = {"id": "ios", "attributes": {
            "platform": "IOS", "versionString": "1.3.0", "appVersionState": "READY_FOR_DISTRIBUTION"},
            "relationships": {"build": {"data": {"id": "selected"}}}}
        self.build = {"type": "builds", "id": "selected", "attributes": {"version": "478"}}
        self.run = {"path": ".github/workflows/build.yml", "head_branch": "main", "event": "push",
                    "head_sha": "a" * 40, "run_number": 475, "conclusion": "success"}
        self.jobs = [{"name": name, "conclusion": "success"} for name in
                     ("Sign and upload to TestFlight", "Verify Apple processing and What to Test")]

    def draft(self, tags="", marketing="1.3.0"):
        with patch.object(release, "asc", side_effect=[
            {"data": [self.version]}, {"data": self.version, "included": [self.build]}
        ]), patch.object(release, "github", side_effect=[self.run, {"jobs": self.jobs}]), \
                patch.object(release, "git", side_effect=[
                    f'    MARKETING_VERSION: "{marketing}"', tags, "## 1.3.0\n\n- New feature.\n## 1.2.0\n- Old."
                ]) as git:
            result = release.prepare("1.3.0", 1234)
            git.assert_any_call("show", "a" * 40 + ":CHANGELOG.md")
            return result

    def test_draft_uses_shipped_commit(self):
        draft = self.draft()
        for value in ("v1.3.0", "478", "a" * 40, "actions/runs/1234", "New feature."):
            self.assertIn(value, draft)
        self.assertNotIn("Old.", draft)

    def test_existing_tags(self):
        light = "a" * 40 + "\trefs/tags/v1.3.0"
        annotated = "b" * 40 + "\trefs/tags/v1.3.0\n" + light + "^{}"
        for tags in (light, annotated):
            self.assertIn("v1.3.0", self.draft(tags))
            with self.assertRaisesRegex(ValueError, "Do not move"):
                self.draft(tags.replace("a" * 40, "c" * 40))

    def test_unreleased_or_unrelated_build(self):
        with patch.object(release, "asc", return_value={"data": []}):
            with self.assertRaisesRegex(ValueError, "No iOS App Store version found for 1.3.0"):
                release.prepare("1.3.0", 1234)
        self.version["attributes"]["appVersionState"] = "WAITING_FOR_REVIEW"
        with self.assertRaisesRegex(ValueError, "not ready"):
            self.draft()
        self.version["attributes"]["appVersionState"] = "READY_FOR_DISTRIBUTION"
        self.build["id"] = "another"
        with self.assertRaisesRegex(ValueError, "attached"):
            self.draft()

    def test_wrong_source(self):
        with self.assertRaisesRegex(ValueError, "Marketing version"):
            self.draft(marketing="1.4.0")
        self.run["run_number"] = 474
        with self.assertRaisesRegex(ValueError, "Apple build"):
            self.draft()
        self.run["head_branch"] = "next/1.4.0"
        with self.assertRaisesRegex(ValueError, "main"):
            self.draft()

    def test_cancelled_or_skipped_delivery(self):
        self.run["conclusion"] = "cancelled"
        with self.assertRaisesRegex(ValueError, "manual upload"):
            self.draft()
        self.run["conclusion"] = "success"
        self.jobs[0]["conclusion"] = "skipped"
        with self.assertRaisesRegex(ValueError, "manual upload"):
            self.draft()


if __name__ == "__main__":
    unittest.main()
