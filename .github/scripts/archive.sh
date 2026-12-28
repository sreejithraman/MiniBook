#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# The unsigned release archive, as Build and Scripts/record-local-pass.sh both make it.
#
#   archive.sh <build number> [xcodebuild setting…]     leaves build/MiniBook.xcarchive
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "::error::$*"; exit 1; }
build="$1"

xcodegen generate --quiet
xcodebuild archive -project MiniBook.xcodeproj -scheme MiniBook -configuration Release \
    -destination generic/platform=iOS -archivePath build/MiniBook.xcarchive -derivedDataPath DerivedData \
    CURRENT_PROJECT_VERSION="$build" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    "${@:2}" -quiet

property() { plutil -extract "ApplicationProperties.$1" raw build/MiniBook.xcarchive/Info.plist; }
version="$(property CFBundleShortVersionString)"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || fail "The archive's version '$version' is not a release version."
bundle_build="$(property CFBundleVersion)"
[[ "$bundle_build" == "$build" ]] || fail "The archive's build number is '$bundle_build', not $build."
bundle_id="$(property CFBundleIdentifier)"
[[ "$bundle_id" == world.sree.minibook ]] || fail "The archive's bundle ID is '$bundle_id', not world.sree.minibook."
