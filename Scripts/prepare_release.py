#!/usr/bin/env python3
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
"""Prepare a local GitHub release draft for an iOS version already on the App Store."""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
from urllib.request import urlopen

sys.dont_write_bytecode = True  # Leave the checkout clean when importing the changelog reader.
from changelog import sections

REPO = "sreejithraman/MiniBook"
APP = "6848305694"
ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, encoding="utf-8").strip()


def asc(*args):
    return json.loads(subprocess.check_output(["asc", "versions", *args, "--output", "json"]))


def github(path):
    with urlopen(f"https://api.github.com/repos/{REPO}/{path}", timeout=30) as response:
        return json.load(response)


def store_build(version):
    rows = asc("list", "--app", APP, "--platform", "IOS", "--version", version, "--paginate")["data"]
    if not rows:
        raise ValueError(f"No iOS App Store version found for {version}. A TestFlight build is not enough.")
    if len(rows) != 1:
        raise ValueError(f"Multiple iOS App Store versions found for {version}.")
    detail = asc("view", "--version-id", rows[0]["id"], "--include", "build")
    record = detail["data"]
    attrs = record["attributes"]
    if (attrs["platform"], attrs["versionString"], attrs["appVersionState"]) != (
            "IOS", version, "READY_FOR_DISTRIBUTION"):
        raise ValueError("This iOS version is not ready for distribution.")
    selected = record["relationships"]["build"]["data"]
    for item in detail.get("included", []):
        if selected and item["type"] == "builds" and item["id"] == selected["id"]:
            return item["attributes"]["version"]
    raise ValueError("Could not identify the build attached to the App Store version.")


def prepare(version, run_id):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or run_id < 1:
        raise ValueError("Expected a three-part version and a positive GitHub run ID.")
    build = store_build(version)
    path = f"actions/runs/{run_id}"
    run = github(path)
    sha = run["head_sha"]
    if (run["path"] != ".github/workflows/build.yml" or run["head_branch"] != "main"
            or run["event"] not in ("push", "workflow_dispatch") or not re.fullmatch("[0-9a-f]{40}", sha)):
        raise ValueError("Expected a Build run on main.")
    if str(run["run_number"] + 3) != build:
        raise ValueError(f"Run number does not match Apple build {build}.")
    jobs = github(f"{path}/jobs?per_page=100")["jobs"]
    passed = {job["name"] for job in jobs if job["conclusion"] == "success"}
    if run["conclusion"] != "success" or not {
        "Sign and upload to TestFlight", "Verify Apple processing and What to Test"
    } <= passed:
        raise ValueError("No confirmed CI delivery. Check the archive and manual upload receipts.")
    project = git("show", f"{sha}:project.yml")
    if re.findall(r'^\s*MARKETING_VERSION: "([^"]+)"', project, re.M) != [version]:
        raise ValueError("Marketing version does not match the selected build.")

    tag = "v" + version
    repo = f"https://github.com/{REPO}"
    refs = git("ls-remote", "--tags", repo + ".git", f"refs/tags/{tag}", f"refs/tags/{tag}^{{}}")
    tags = {ref: oid for oid, ref in (line.split() for line in refs.splitlines())}
    target = tags.get(f"refs/tags/{tag}^{{}}", tags.get(f"refs/tags/{tag}"))
    if target and target != sha:
        raise ValueError(f"{tag} already exists on another commit. Do not move it.")
    changes = sections(git("show", f"{sha}:CHANGELOG.md"))[version]
    if not changes:
        raise ValueError("The release changelog is empty.")
    bullets = "\n".join(f"- {entry}" for entry in changes)
    return (f"# MiniBook {version}\n\n[App Store](https://apps.apple.com/app/id{APP}) · "
            f"[Source for build {build}]({repo}/tree/{sha}) · [Build run]({repo}/{path})\n\n"
            f"{bullets}\n\nGit tag: `{tag}` · Commit: `{sha}`")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version")
    parser.add_argument("run_id", type=int, help="numeric ID in the GitHub Actions run URL")
    args = parser.parse_args()
    try:
        print(prepare(args.version, args.run_id))
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError, TypeError) as error:
        sys.exit(f"Could not prepare the release: {error}")
