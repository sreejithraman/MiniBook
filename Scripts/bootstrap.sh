#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12-12 for Stagehand.
#
# Generate the Xcode project. SwiftPM resolves dependencies on first use.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }

echo "==> Checking tools"
xcode_version="$(xcodebuild -version 2>/dev/null | awk 'NR == 1 { print $2 }')" || fail "Install Xcode and select its command line tools."
IFS=. read -r major minor _ <<< "$xcode_version"
(( major > 27 || (major == 27 && ${minor:-0} >= 1) )) || fail "Xcode 27.1 or later is needed (found $xcode_version)."
xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 || fail "the iOS platform is missing: Xcode → Settings → Components."
command -v xcodegen >/dev/null || fail "xcodegen is needed to make the Xcode project: brew install xcodegen"
echo "    Xcode $xcode_version, xcodegen $(xcodegen --version | awk '{ print $NF }')"

echo "==> Making the Xcode project"
xcodegen generate --quiet
echo "==> Done. Next: Scripts/test.sh, or open Stagehand.xcodeproj"
