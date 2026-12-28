#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Decides whether this attempt of a Build may sign and upload. Fails if an earlier attempt or a
# local upload may have used the build number, and leaves `current` unset if main has moved on.
set -euo pipefail
[[ "${GITHUB_RUN_ATTEMPT:-}" =~ ^[1-9][0-9]*$ ]] || { echo "::error::Unknown attempt."; exit 1; }
why="$("$(dirname "$0")/upload-unused.sh" "$GITHUB_RUN_ID" $((GITHUB_RUN_ATTEMPT - 1)))" || {
    echo "::error::${why:-The earlier attempts could not be checked.} Dispatch a new Build to get a fresh number. To retry just the notes, rerun the failed notes job."
    exit 1
}
local="$("$(dirname "$0")/local-upload.sh" "$GITHUB_SHA" "$GITHUB_RUN_NUMBER")" || { echo "::error::Could not check for a local upload."; exit 1; }
[[ -z "$local" ]] || { echo "::error::This build number was used by a local upload. Dispatch a new Build to get a fresh number."; exit 1; }
head="$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha)"
if [[ -n "$head" && "$GITHUB_SHA" == "$head" ]]; then
    echo "current=true" >> "$GITHUB_OUTPUT"
else
    echo "Skipped a build superseded on main." >> "$GITHUB_STEP_SUMMARY"
fi
