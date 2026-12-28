#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   last-beta.sh <run number>
#
# Prints the commit of the newest Build run before this one whose What to Test notes reached
# testers, or nothing if there is none among the recent runs. Fails if GitHub can't say.
set -euo pipefail
runs="$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/build.yml/runs?branch=main&per_page=100" \
    | jq -r --argjson before "$1" '.workflow_runs
        | map(select(.event != "pull_request" and .run_number < $before))
        | sort_by(-.run_number)[] | "\(.id) \(.run_number) \(.head_sha)"')"
while read -r id number sha; do
    [[ -n "$id" ]] || continue
    # The job, not the run: a superseded commit skips this job, though its run succeeds.
    delivered="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?per_page=100" | jq '.jobs
        | any(.name == "Verify Apple processing and What to Test" and .conclusion == "success")')"
    if [[ "$delivered" != true ]]; then
        local="$("$(dirname "$0")/local-upload.sh" "$sha" "$number")"
        if [[ "$local" == "delivered "* ]]; then delivered=true; fi
    fi
    if [[ "$delivered" == true ]]; then
        echo "$sha"
        exit 0
    fi
done <<<"$runs"
