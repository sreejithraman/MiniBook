#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12-12 for MiniBook.
#
# Builds MiniBook for a connected device, installs it and launches it. Stops at the first step
# that fails, so that a failed build is never followed by a launch of the app already there.
#
#   install-on-device.sh [device udid] [launch arguments…]
#   install-on-device.sh -- [launch arguments…]      the device from .env
#
# The device and the development profiles come from .env (MINIBOOK_DEVICE,
# MINIBOOK_DEVELOPMENT_PROFILE, MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE; see Scripts/env.sh), or from
# MINIBOOK_DEVELOPMENT_TEAM, MINIBOOK_PROVISIONING_PROFILE and MINIBOOK_WIDGETS_PROVISIONING_PROFILE
# (the profiles' UUIDs) when all three are set. The profiles must cover world.sree.minibook and
# world.sree.minibook.widgets, their App Group and the device. A locked device refuses the launch; the install has still
# succeeded.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
while IFS= read -r -d '' setting; do export "$setting"; done < <(Scripts/env.sh load)

device="${MINIBOOK_DEVICE:-}"
if [[ $# -gt 0 && "$1" != -* ]]; then
    device="$1"
    shift
fi
[[ "${1:-}" == -- ]] && shift
[[ -n "$device" ]] || { echo "No device: pass its UDID, or save the connected one with Scripts/env.sh set MINIBOOK_DEVICE --connected" >&2; exit 2; }

team="${MINIBOOK_DEVELOPMENT_TEAM:-}"
uuid="${MINIBOOK_PROVISIONING_PROFILE:-}"
widgets_uuid="${MINIBOOK_WIDGETS_PROVISIONING_PROFILE:-}"
if [[ -z "$team" || -z "$uuid" || -z "$widgets_uuid" ]]; then
    [[ -n "${MINIBOOK_DEVELOPMENT_PROFILE:-}" ]] || {
        echo "No development profile: save one with Scripts/env.sh set MINIBOOK_DEVELOPMENT_PROFILE <path>" >&2; exit 2; }
    [[ -n "${MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE:-}" ]] || {
        echo "No development profile for the widgets: save one with Scripts/env.sh set MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE <path>" >&2; exit 2; }
    read -r uuid team < <(Scripts/provisioning-profile.sh development "$MINIBOOK_DEVELOPMENT_PROFILE" "$device") || exit 1
    read -r widgets_uuid _ < <(Scripts/provisioning-profile.sh --widgets development "$MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE" "$device") || exit 1
fi

# What xcodebuild and devicectl print can name the team, the profiles and the device.
redact() { Scripts/redact.sh --device "$device" "$team" "$uuid" "$widgets_uuid"; }

echo "==> Building"
xcodebuild build -project MiniBook.xcodeproj -scheme MiniBook -configuration Debug \
    -destination "id=$device" -derivedDataPath DerivedData-device -quiet \
    CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$team" \
    CODE_SIGN_IDENTITY="Apple Development" MINIBOOK_PROVISIONING_PROFILE="$uuid" \
    MINIBOOK_WIDGETS_PROVISIONING_PROFILE="$widgets_uuid" 2>&1 | redact

echo "==> Installing"
xcrun devicectl device install app --device "$device" --quiet \
    DerivedData-device/Build/Products/Debug-iphoneos/MiniBook.app 2>&1 | redact

echo "==> Launching"
if (( $# > 0 )); then
    xcrun devicectl device process launch --device "$device" --terminate-existing --quiet world.sree.minibook -- "$@" 2>&1 | redact
else
    xcrun devicectl device process launch --device "$device" --terminate-existing --quiet world.sree.minibook 2>&1 | redact
fi
