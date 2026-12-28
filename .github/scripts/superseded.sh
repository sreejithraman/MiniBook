#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Says whether main has moved past the commit a push started this Build for. Such a commit can't reach
# TestFlight, so its Mac jobs are left out. Only a clear yes counts: a new commit can take a moment to
# show everywhere on GitHub. A manual run always goes ahead.
set -euo pipefail
[[ "$GITHUB_EVENT_NAME/$GITHUB_REF" == push/refs/heads/main ]] || exit 0
status="$(gh api "repos/$GITHUB_REPOSITORY/compare/$GITHUB_SHA...main?per_page=1" --jq .status)" || status=unknown
echo "Compared with this commit, main is: $status"
if [[ "$status" == ahead ]]; then
    echo "superseded=true" >> "$GITHUB_OUTPUT"
    echo "Main has moved past this commit, so no Mac job was started for it. A newer Build covers it." >> "$GITHUB_STEP_SUMMARY"
fi
