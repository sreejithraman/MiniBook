#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified for MiniBook by MiniBook contributors.
#
#   Scripts/test.sh [--live] [swift test options]
set -euo pipefail
cd "$(dirname "$0")/.."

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

# An unbounded run creates hundreds of sessions competing for the main actor.
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="${SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH:-$(sysctl -n hw.activecpu)}"
exec swift test "$@"
