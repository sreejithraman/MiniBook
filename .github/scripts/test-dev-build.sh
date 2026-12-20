#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks which Dev app a build becomes, with a stand-in for XcodeGen and no Xcode.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
printf '#!/bin/sh\n' >"$work/xcodegen"
chmod +x "$work/xcodegen"
export PATH="$work:$PATH" MINIBOOK_DEV_STATE="$work/state"

# In a copy, so that a real archive in Artifacts/dev stays.
mkdir -p "$work/copy/Scripts" "$work/copy/App/MiniBook/Resources"
cp Scripts/dev-build.sh "$work/copy/Scripts/"
cp -R App/MiniBook/Resources/AppIcon.icon "$work/copy/App/MiniBook/Resources/"
cd "$work/copy"

build() {
    local said
    said="$(Scripts/dev-build.sh project --label "$@")"
    echo "${said%%$'\n'*}"
}
expect() { [[ "$1" == "$2" ]] || { echo "Expected \"$2\", got \"$1\"" >&2; exit 1; }; }
refused() { ! "$@" >/dev/null 2>&1 || { echo "Expected a refusal: $*" >&2; exit 1; }; }

expect "$(build feat/a)" "==> MiniBook Dev (world.sree.minibook.dev): feat/a"
expect "$(build feat/b)" "==> MiniBook Dev 2 (world.sree.minibook.dev2): feat/b"
grep -q 'PRODUCT_BUNDLE_IDENTIFIER: world.sree.minibook.dev2$' Artifacts/dev/project.yml
[[ "$(jq -c '[."fill-specializations"[] | [.appearance, .value."linear-gradient"[0]]]' Artifacts/dev/AppIconDev.icon/icon.json)" == \
    '[[null,"srgb:0.72000,0.36000,0.05000,1.00000"],["dark","srgb:0.72000,0.36000,0.05000,1.00000"]]' ]]
# The same work updates the same app.
expect "$(build feat/a)" "==> MiniBook Dev (world.sree.minibook.dev): feat/a"
refused Scripts/dev-build.sh project --label feat/c --slot 2
refused Scripts/dev-build.sh project --label feat/a --slot 3
refused Scripts/dev-build.sh project --label 'a"b'
refused Scripts/dev-build.sh project --label feat/c --slot 5
expect "$(build feat/c --slot 4)" "==> MiniBook Dev 4 (world.sree.minibook.dev4): feat/c"
build feat/d >/dev/null
refused Scripts/dev-build.sh project --label feat/e
Scripts/dev-build.sh release 2 >/dev/null
expect "$(build feat/e)" "==> MiniBook Dev 2 (world.sree.minibook.dev2): feat/e"
echo "Dev builds keep to their slots."
