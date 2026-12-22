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
    said="$(Scripts/dev-build.sh project --label "$1")"
    echo "${said%%$'\n'*}"
}
expect() { [[ "$1" == "$2" ]] || { echo "Expected \"$2\", got \"$1\"" >&2; exit 1; }; }
refused() { ! "$@" >/dev/null 2>&1 || { echo "Expected a refusal: $*" >&2; exit 1; }; }

expect "$(build feat/a)" "==> MiniBook Dev (world.sree.minibook.dev): feat/a"
expect "$(build feat/b)" "==> MiniBook Dev 2 (world.sree.minibook.dev2): feat/b"
grep -q 'PRODUCT_BUNDLE_IDENTIFIER: world.sree.minibook.dev2$' Artifacts/dev/project.yml
grep -q 'PRODUCT_BUNDLE_IDENTIFIER: world.sree.minibook.dev2.widgets$' Artifacts/dev/project.yml
expect "$(jq -c '[."fill-specializations"[] | [.appearance, .value."linear-gradient"[0]]]' Artifacts/dev/AppIconDev.icon/icon.json)" \
    '[[null,"srgb:0.72000,0.36000,0.05000,1.00000"],["dark","srgb:0.72000,0.36000,0.05000,1.00000"]]'
# The same work updates the same app.
expect "$(build feat/a)" "==> MiniBook Dev (world.sree.minibook.dev): feat/a"
refused Scripts/dev-build.sh project --label 'a"b'
expect "$(build feat/c)" "==> MiniBook Dev 3 (world.sree.minibook.dev3): feat/c"
expect "$(build feat/d)" "==> MiniBook Dev 4 (world.sree.minibook.dev4): feat/d"
refused Scripts/dev-build.sh project --label feat/e
refused Scripts/dev-build.sh release 5
Scripts/dev-build.sh release 2 >/dev/null
expect "$(build feat/e)" "==> MiniBook Dev 2 (world.sree.minibook.dev2): feat/e"
# A label that says "free" does not look like a free slot.
Scripts/dev-build.sh release 3 >/dev/null
expect "$(Scripts/dev-build.sh list | sed -n 3p)" "3  MiniBook Dev 3  (free)"
build free >/dev/null
expect "$(Scripts/dev-build.sh list | sed -n 3p)" "3  MiniBook Dev 3  free"
# A killed build's file, found by a later build with the same process ID, is not written through.
Scripts/dev-build.sh release 4 >/dev/null
# shellcheck disable=SC2016
bash -c 'ln "$MINIBOOK_DEV_STATE/slots/1" "$MINIBOOK_DEV_STATE/slots/.$$"; exec Scripts/dev-build.sh project --label reused' >/dev/null
expect "$(Scripts/dev-build.sh list | sed -n 1p)" "1  MiniBook Dev  feat/a"
# One build at a time in a checkout, and the next can start when it ends.
mkdir Artifacts/dev.lock
refused Scripts/dev-build.sh project --label free
rmdir Artifacts/dev.lock
# Two checkouts building the same work at once get the same app.
cp -R "$work/copy" "$work/other"
for (( round = 0; round < 10; round++ )); do
    rm -rf "$MINIBOOK_DEV_STATE"
    (cd "$work/other" && build same >"$work/said") &
    expect "$(build same)" "==> MiniBook Dev (world.sree.minibook.dev): same"
    wait $!
    expect "$(cat "$work/said")" "==> MiniBook Dev (world.sree.minibook.dev): same"
done
echo "Dev builds keep to their slots."
