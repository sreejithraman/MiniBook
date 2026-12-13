#!/bin/bash
# Copyright © 2026 Stagehand contributors
# SPDX-License-Identifier: Apache-2.0
#
# Exercise the local release archives before publishing them.
set -euo pipefail
cd "$(dirname "$0")/.."
(cd Artifacts/Native && shasum -a 256 -c SHA256SUMS)
export STAGEHAND_TEST_NATIVE=1
Scripts/test.sh
Scripts/bootstrap.sh
for platform in iOS "iOS Simulator"; do
    xcodebuild build -project Stagehand.xcodeproj -scheme Stagehand -configuration Release \
        -destination "generic/platform=$platform" -derivedDataPath DerivedData-native \
        CODE_SIGNING_ALLOWED=NO -quiet
done
