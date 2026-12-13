#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified for Stagehand by Stagehand contributors.
#
#   Scripts/test.sh [--live] [swift test options]
#   Scripts/test.sh --group apple|app|network
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == --live ]]; then
    shift
    if [[ -z "${STAGEHAND_TEST_HOST:-}" ]]; then
        echo "Set STAGEHAND_TEST_HOST to the address of the test machine." >&2
        exit 2
    fi
    # The live suites share a remote desktop and the local media ports.
    set -- "$@" --no-parallel
else
    unset STAGEHAND_TEST_HOST
    if [[ "${1:-}" == --group ]]; then
        # A new test module joins the network group until it needs rebalancing.
        apple='ARDProtocol|ARDCrypto|AppleScreenSharing|RemoteDesktopCore|RemoteDesktopDecode|SwiftSRTP'
        app='StagehandKit|RemoteDesktopInteraction|RemoteDesktopRender'
        case "$#/${2:-}" in
            2/apple)   set -- --filter "^($apple)Tests[./]" ;;
            2/app)     set -- --filter "^($app)Tests[./]" ;;
            2/network) set -- --skip "^($apple|$app)Tests[./]" ;;
            *) echo "Usage: Scripts/test.sh --group apple|app|network" >&2; exit 2 ;;
        esac
    fi
fi

# An unbounded run creates hundreds of sessions competing for the main actor.
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="${SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH:-$(sysctl -n hw.activecpu)}"
exec swift test "$@"
