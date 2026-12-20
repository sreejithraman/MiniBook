#!/usr/bin/env python3
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
"""Turn CHANGELOG.md into TestFlight notes, and check that a pull request adds to it.

  Scripts/changelog.py notes [<version> [<commit of the last beta>]]
      Print What to Test, for project.yml's version by default. Entries missing from that commit
      are listed as new in this build.

  Scripts/changelog.py check <base commit> < <pull request description>
      Fail if the app changed with no new entry. "Changelog: none" on a line of its own in the
      description says that nobody using the app will notice the change.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

LIMIT = 4000  # Apple's, in characters.
# Small enough that the newest entry, the standing request and the link always fit.
ENTRY_LIMIT, ASK_LIMIT = 1000, 2000
FULL_LIST = "Full list: https://github.com/sreejithraman/MiniBook/blob/main/CHANGELOG.md"
# What ends up in the app, including its Info.plist (project.yml) and native libraries
# (Package.swift). Test targets and their support modules don't.
SHIPS = re.compile(r"App/MiniBook/|project\.yml$|Package\.swift$|"
                   r"Packages/[^/]+/Sources/(?![^/]*(?:TestSupport|Conformance)/)")


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, encoding="utf-8")


def sections(text):
    """Map each version to its entries, joining wrapped lines."""
    found, entries = {}, None
    for line in text.splitlines():
        if line.startswith("## "):
            entries = found.setdefault(line.split()[1], [])
        elif entries is not None and line.startswith("- "):
            entries.append(line[2:].strip())
        elif entries and line.startswith("  ") and line.strip():
            entries[-1] = f"{entries[-1]} {line.strip()}".strip()
    return {version: [entry for entry in entries if entry] for version, entries in found.items()}


def project_version():
    version = re.search(r'^\s*MARKETING_VERSION: "([^"]+)"', Path("project.yml").read_text(), re.M)
    return version[1] if version else sys.exit("error: project.yml has no MARKETING_VERSION.")


def read_changelog(version):
    found = sections(Path("CHANGELOG.md").read_text(encoding="utf-8"))
    if version not in found:
        sys.exit(f"error: CHANGELOG.md has no '## {version}' section.")
    for entries in found.values():
        for entry in entries:
            if len(entry) > ENTRY_LIMIT:
                sys.exit(f"error: Shorten this changelog entry to {ENTRY_LIMIT} characters: {entry[:60]}…")
    return found


def entries_at(commit):
    """Every entry at a commit, or None if it has no changelog."""
    old = git("show", f"{commit}:CHANGELOG.md")
    if old.returncode:
        return None
    return {entry for entries in sections(old.stdout).values() for entry in entries}


def notes(version, last_beta=None):
    changelog = read_changelog(version)
    entries = changelog[version]
    ask = Path("App/TestFlight.txt").read_text(encoding="utf-8").strip()
    if not 0 < len(ask) <= ASK_LIMIT:
        sys.exit(f"error: App/TestFlight.txt needs 1 to {ASK_LIMIT} characters.")
    old = entries_at(last_beta) if last_beta else None
    if old is None:
        new, rest, heading = entries, [], f"New in {version}:"
    else:
        # Any section: a pull request merged after a version change may add to the old one.
        new = [entry for section in changelog.values() for entry in section if entry not in old]
        rest = [entry for entry in entries if entry in old]
        heading = "New in this build:"

    def text(cut):
        top = [heading, *("• " + entry for entry in new)] if new else \
            ["This build has no changes you should notice."]
        parts = ["\n".join(top), ask]
        if rest:
            parts.append("\n".join([f"Also in {version}:", *("• " + entry for entry in rest)]))
        if cut:
            parts.append(FULL_LIST)
        return "\n\n".join(parts)

    result = text(cut=False)
    while len(result) > LIMIT:
        (rest or new).pop()  # The oldest.
        result = text(cut=True)
    return result


def check(base, description):
    version = project_version()
    entries = read_changelog(version)[version]
    diff = git("diff", "--name-only", "--no-renames", "-z", base)
    if diff.returncode:
        sys.exit(f"error: {diff.stderr.strip()}")
    shipped = [path for path in diff.stdout.split("\0") if SHIPS.match(path)]
    if not shipped:
        return "No change to the app itself, so no changelog entry is needed."
    if set(entries) - (entries_at(base) or set()):
        return f"CHANGELOG.md has a new entry for {version}."
    if re.search(r"^[ \t]*Changelog:[ \t]*none[ \t]*\r?$", description, re.I | re.M):
        return "The description says nobody will notice this change."
    sys.exit(f"error: This changes the app ({shipped[0]}) but adds nothing under '## {version}' in "
             "CHANGELOG.md. Add a line saying what people will notice. If they won't notice anything, "
             "put 'Changelog: none' on its own line in the pull request description, then re-run "
             "this job.")


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parent.parent)
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    command, args = sys.argv[1:2], sys.argv[2:]
    if command == ["notes"] and len(args) <= 2:
        print(notes(*(args or [project_version()])))
    elif command == ["check"] and len(args) == 1:
        print(check(args[0], sys.stdin.read()))
    else:
        sys.exit(__doc__)
