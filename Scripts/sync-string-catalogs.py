#!/usr/bin/env python3
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12-12 for MiniBook.
#
# Brings each target's Localizable.xcstrings in line with the strings the compiler extracted from
# its source, as Xcode does when it builds in the app: new strings are added, and strings no longer
# in the source are removed unless they carry translations (those are listed instead).
#
#   xcodebuild build -project MiniBook.xcodeproj -scheme MiniBook \
#       -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData ARCHS=arm64
#   Scripts/sync-string-catalogs.py [--check] [derived data folder]
#
# --check changes nothing, and fails where a catalog would change.
import argparse
import collections
import glob
import json
import os
import sys

root = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
arguments = argparse.ArgumentParser()
arguments.add_argument("--check", action="store_true")
arguments.add_argument("derived", nargs="?", default=os.path.join(root, "DerivedData"))
options = arguments.parse_args()
derived = options.derived
extractions = glob.glob(os.path.join(derived, "Build/Intermediates.noindex/**/*.stringsdata"), recursive=True)
if not extractions:
    sys.exit("No extracted strings under %s: build the app into it first." % derived)

catalogs = collections.defaultdict(dict)  # catalog path -> {key: comment}
for extraction in extractions:
    data = json.load(open(extraction))
    parts = os.path.relpath(os.path.realpath(data["source"]), root).split("/")
    # By the target that compiled it: the widgets share some of the app's files, and each bundle looks
    # strings up in its own catalog.
    if parts[0] == "App" and "MiniBookWidgets.build" in extraction.split(os.sep):
        catalog = "App/MiniBookWidgets/Localizable.xcstrings"
    elif parts[:2] == ["App", "MiniBook"]:
        catalog = "App/MiniBook/Resources/Localizable.xcstrings"
    elif parts[0] == "Packages" and len(parts) > 3 and parts[2] == "Sources":
        catalog = "/".join(parts[:4]) + "/Resources/Localizable.xcstrings"
    else:
        continue
    for table, entries in data.get("tables", {}).items():
        if table != "Localizable":
            print("warning: table %s in %s is not synchronised" % (table, "/".join(parts)))
            continue
        for entry in entries:
            catalogs[catalog].setdefault(entry["key"], entry.get("comment") or "")

outdated = []
if options.check:
    # A target that was not built, or whose strings were not extracted, has not been checked.
    paths = glob.glob(os.path.join(root, "App/*/**/Localizable.xcstrings"), recursive=True)
    paths += glob.glob(os.path.join(root, "Packages/*/Sources/*/Resources/Localizable.xcstrings"))
    unchecked = {os.path.relpath(path, root) for path in paths} - set(catalogs)
    outdated = ["%s: no strings were extracted from its target" % catalog for catalog in sorted(unchecked)]

for catalog, extracted in sorted(catalogs.items()):
    path = os.path.join(root, catalog)
    if not os.path.exists(path):
        print("warning: %d strings and no catalog at %s" % (len(extracted), catalog))
        continue
    before = open(path, encoding="utf-8").read()
    contents = json.loads(before)
    strings = contents.get("strings", {})
    added = [key for key in extracted if key not in strings]
    for key, comment in extracted.items():
        entry = strings.setdefault(key, {})
        if comment and "comment" not in entry:
            entry["comment"] = comment
    removed = []
    for key in [key for key in strings if key not in extracted]:
        if strings[key].get("localizations"):
            print("  stale, kept for its translations: %r" % key)
        else:
            del strings[key]
            removed.append(key)
    contents["strings"] = dict(sorted(strings.items(), key=lambda item: item[0].lower()))
    after = json.dumps(contents, indent=2, ensure_ascii=False, separators=(",", " : ")) + "\n"
    print("%4d strings (+%d, -%d)  %s" % (len(strings), len(added), len(removed), catalog))
    if after == before:
        continue
    if not options.check:
        with open(path, "w", encoding="utf-8") as output:
            output.write(after)
        continue
    changes = ["missing %r" % key for key in added] + ["no longer used %r" % key for key in removed]
    outdated.append("%s: %s" % (catalog, "; ".join(changes) or "comments or formatting"))

for problem in outdated:
    # GitHub shows it on the pull request; a line break would end it early.
    print("::error::" + problem.replace("\n", " "))
if outdated:
    sys.exit("The string catalogs are out of sync with the source. Build the app, run Scripts/sync-string-catalogs.py and commit what it changes.")
