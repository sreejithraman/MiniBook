#!/usr/bin/env python3
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
"""Print the Mac models this Mac knows, by kind, for ComputerKind.numberedModels.

Since 2022 Macs share one family name ("Mac14,2"), so only macOS's own device types tell a MacBook
from a Mac mini. Run on the newest macOS at hand when Apple releases a Mac, and paste the output.

  Scripts/mac-models.py
"""
import glob
import json
import re
import subprocess

BUNDLE = "/System/Library/CoreServices/CoreTypes.bundle"
# Each kind of ComputerKind, by the device type its models conform to. A laptop that belongs to no
# named family, such as the MacBook Neo, is still a MacBook.
KINDS = [
    ("macBook", ["com.apple.macbookair", "com.apple.macbookpro", "com.apple.macbook", "com.apple.mac.laptop"]),
    ("iMac", ["com.apple.imac"]),
    ("macMini", ["com.apple.macmini"]),
    ("macStudio", ["com.apple.macstudio"]),
    ("macPro", ["com.apple.macpro"]),
]

types = {}  # identifier -> (conforms to, model codes)
for path in [f"{BUNDLE}/Contents/Info.plist"] + sorted(glob.glob(f"{BUNDLE}/Contents/Library/*.bundle/Contents/Info.plist")):
    plist = json.loads(subprocess.run(["plutil", "-convert", "json", "-o", "-", path], capture_output=True, check=True).stdout)
    for declaration in plist.get("UTExportedTypeDeclarations", []) + plist.get("UTImportedTypeDeclarations", []):
        def listed(value):
            return [value] if isinstance(value, str) else value or []
        parents, codes = types.setdefault(declaration["UTTypeIdentifier"], (set(), set()))
        parents.update(listed(declaration.get("UTTypeConformsTo")))
        codes.update(code.split("@")[0] for code in listed(declaration.get("UTTypeTagSpecification", {}).get("com.apple.device-model-code")))


def ancestors(identifier, seen):
    for parent in types.get(identifier, ((),))[0]:
        if parent not in seen:
            seen.add(parent)
            ancestors(parent, seen)
    return seen


by_kind = {kind: set() for kind, _ in KINDS}
for identifier, (_, codes) in types.items():
    lineage = ancestors(identifier, {identifier})
    kind = next((kind for kind, families in KINDS if lineage & set(families)), None)
    for code in codes:
        if kind and re.fullmatch(r"Mac\d+,\d+", code):
            by_kind[kind].add(code)

version = subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True).stdout.strip()
print(f"// From macOS {version}.")
for kind, _ in KINDS:
    codes = sorted(by_kind[kind], key=lambda code: [int(n) for n in re.findall(r"\d+", code)])
    print(f".{kind}: [" + ", ".join(f'"{code}"' for code in codes) + "],")
