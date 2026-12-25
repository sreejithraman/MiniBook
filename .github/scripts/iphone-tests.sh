#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# The iPhone UI tests a beta needs, as Build and Scripts/record-iphone-pass.sh both run them.
#
#   iphone-tests.sh build [xcodebuild setting…]
#   iphone-tests.sh test <simulator> <result bundle> [device set]
#   iphone-tests.sh verify <result bundle>     prints the counts; fails unless every test ran and passed
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "::error::$*"; exit 1; }

tests=(
    SessionFlowTests/testAboutShowsMiniBookVersionAndUpstreamCredit
    SessionFlowTests/testFoldedLikeALaptopTheKeysAndTrackpadShareTheLowerPane
    SessionFlowTests/testDesktopOnlyClearsTheInputDeckAndRestoresControlsOnDemand
    SessionFlowTests/testTheTrackpadBesideTheMacKeyboardGrowsOverTheKeysWhileAFingerCrossesThem
)

case "${1:-}" in
    build)
        xcodegen generate --quiet
        xcodebuild build-for-testing -project MiniBook.xcodeproj -scheme MiniBook \
            -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData \
            ARCHS=arm64 CODE_SIGNING_ALLOWED=NO "${@:2}" -quiet ;;
    test)
        # The test run file the build wrote. Unlike the project, it needs no package resolution.
        runs=(DerivedData/Build/Products/*.xctestrun)
        [[ ${#runs[@]} == 1 && -f "${runs[0]}" ]] || fail "Expected one .xctestrun, found: ${runs[*]}"
        xcodebuild test-without-building -xctestrun "${runs[0]}" \
            -destination "platform=iOS Simulator,id=$2" ${4:+"-DVTSimulatorSetLocation=$4"} \
            -test-timeouts-enabled YES -default-test-execution-time-allowance 600 \
            -resultBundlePath "$3" -parallel-testing-enabled NO -collect-test-diagnostics never \
            "${tests[@]/#/-only-testing:MiniBookUITests/}" 2>&1 | Scripts/redact.sh ;;
    verify)
        report="$(xcrun xcresulttool get test-results summary --path "$2")"
        jq -r '"iPhone tests — \(.passedTests) passed, \(.failedTests) failed, \(.skippedTests) skipped."' <<<"$report"
        jq -r '.testFailures[]? | .testName + " — " + .failureText' <<<"$report" | Scripts/redact.sh >&2
        jq -e --argjson expected "${#tests[@]}" '.totalTestCount >= $expected and .passedTests == .totalTestCount' <<<"$report" >/dev/null ;;
    *) fail "Expected build, test or verify." ;;
esac
