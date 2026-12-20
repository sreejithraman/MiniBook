#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   last-beta.sh <run number>
#
# Prints the commit of the newest Build run before this one whose What to Test notes reached
# testers, or nothing if there is none among the recent runs.
set -euo pipefail
runs="$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/build.yml/runs?branch=main&status=success&per_page=100" \
    | jq -r --argjson before "$1" '.workflow_runs
        | map(select(.event != "pull_request" and .run_number < $before))
        | sort_by(-.run_number)[] | "\(.id) \(.head_sha)"')"
while read -r id sha; do
    [[ -n "$id" ]] || continue
    # A superseded commit skips this job, though its run succeeds.
    if gh api "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?per_page=100" | jq -e '.jobs
        | any(.name == "Verify Apple processing and What to Test" and .conclusion == "success")' >/dev/null; then
        echo "$sha"
        exit 0
    fi
done <<<"$runs"
