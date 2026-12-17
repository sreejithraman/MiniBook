#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified for MiniBook by MiniBook contributors.
#
#   Scripts/test.sh [--live] [swift test options]
#   Scripts/test.sh --cache <folder> [xcodebuild options]
#
# --cache runs every package test through xcodebuild, which keeps compilation results in <folder>
# by content, so a fresh checkout reuses them. swift test has no such cache before Swift 6.5.
set -euo pipefail
cd "$(dirname "$0")/.."

# An unbounded run creates hundreds of sessions competing for the main actor.
width="${SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH:-$(sysctl -n hw.activecpu)}"

if [[ "${1:-}" == --cache ]]; then
    [[ $# -ge 2 && "$2" == /* ]] || { echo "usage: $0 --cache <absolute folder> [xcodebuild options]" >&2; exit 2; }
    cas="$2"
    shift 2
    # xcodebuild reads Package.swift only where there is no Xcode project to build instead.
    if compgen -G '*.xcodeproj' >/dev/null; then
        echo "Remove the generated Xcode project first, or xcodebuild tests it instead of the package." >&2
        exit 2
    fi
    # Each run adds to the cache and nothing removes stale entries, so start afresh past 2 GB.
    if [[ -d "$cas" && "$(du -sm "$cas" | cut -f1)" -gt 2048 ]]; then rm -rf "$cas"; fi
    unset MINIBOOK_TEST_HOST
    # xcodebuild passes the tests only the variables it is given with this prefix.
    export TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="$width"
    # One test bundle at a time, as swift test runs them: the timing-sensitive suites need the cores.
    exec xcodebuild test -scheme MiniBookLibraries-Package -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath DerivedData-packages -parallel-testing-enabled NO -enableCodeCoverage NO \
        COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH="$cas" "$@"
fi

if [[ "${1:-}" == --live ]]; then
    shift
    if [[ -z "${MINIBOOK_TEST_HOST:-}" ]]; then
        echo "Set MINIBOOK_TEST_HOST to the address of the test machine." >&2
        exit 2
    fi
    # The live suites share a remote desktop and the local media ports.
    set -- "$@" --no-parallel
else
    unset MINIBOOK_TEST_HOST
fi

export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="$width"
exec swift test "$@"
