#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   stable-xcode.sh <app> <version> [<build>]
#
# Succeeds if Build may use this Xcode: a stable 27.1 or later. Says why otherwise.
set -euo pipefail
real="$(realpath "$1")" || { echo "$1 can't be found."; exit 1; }
# An image can name a release candidate or beta by its version alone: Xcode_27.3.app links to
# Xcode_27.3_Release_Candidate.app. Apple ends the build number of a beta with a small letter.
if [[ "${real##*/}" =~ [Bb]eta|[Rr]elease[-_\ ]?[Cc]andidate|[-_\ ]RC || "${3:-}" == *[[:lower:]] ]]; then
    echo "$1 is a beta or release candidate: ${real##*/} ${3:-}"
    exit 1
fi
[[ "$2" =~ ^27\.[1-9][0-9]*(\.[0-9]+)?$ ]] || { echo "$1 is Xcode $2, not 27.1 or a later 27."; exit 1; }
