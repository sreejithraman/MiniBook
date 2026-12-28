#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Says whether main has moved past the commit a push started this Build for. Such a commit can't reach
# TestFlight, so its Mac jobs are left out. Only a clear yes counts: main's commit now must come after
# this one and have a Build of its own, which one marked [skip ci] lacks. A new commit or Build can take
# a moment to show everywhere on GitHub, and then this one goes ahead. A manual run always does.
set -euo pipefail
[[ "$GITHUB_EVENT_NAME/$GITHUB_REF" == push/refs/heads/main ]] || exit 0
api="repos/$GITHUB_REPOSITORY"
tip="$(gh api "$api/git/ref/heads/main" --jq .object.sha)" || tip=unknown
status="$(gh api "$api/compare/$GITHUB_SHA...$tip?per_page=1" --jq .status)" || status=unknown
echo "Compared with this commit, main is: $status"
[[ "$status" == ahead ]] || exit 0
builds="$(gh api "$api/actions/workflows/build.yml/runs?event=push&branch=main&head_sha=$tip&per_page=1" --jq .total_count)" || builds=unknown
echo "Builds of main's commit: $builds"
if [[ "$builds" =~ ^[1-9][0-9]*$ ]]; then
    echo "superseded=true" >> "$GITHUB_OUTPUT"
    echo "Main has moved past this commit, so no Mac job was started for it. The Build of $tip covers it." >> "$GITHUB_STEP_SUMMARY"
fi
