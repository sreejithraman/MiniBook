#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   failed-before.sh <job> <head commit> [<event>]
#
# Fails with 1 if the job took a Mac and didn't pass in any Build of that head, of that event if one is
# given: a local pass must not hide such a result. Only a job stopped for a newer Build of the same pull
# request says nothing. Fails with 2 if GitHub can't tell. Reads GITHUB_REPOSITORY.
set -euo pipefail
job="$1" head="$2" event="${3:-}"
actions="repos/$GITHUB_REPOSITORY/actions"
untold() { echo "$*"; exit 2; }

runs="$(gh api "$actions/workflows/build.yml/runs?${event:+event=$event&}head_sha=$head&per_page=100" 2>/dev/null \
    | jq -er 'if (.workflow_runs | type) == "array" and .total_count == (.workflow_runs | length) and .total_count > 0
              then .workflow_runs[].id else halt_error end' 2>/dev/null)" || untold "GitHub could not list the Builds of $head"
for run in $runs; do
    # A job that isn't repeated is listed again under a new id, without its notes but with the same times.
    results="$(gh api --paginate "$actions/runs/$run/jobs?filter=all&per_page=100" 2>/dev/null \
        | jq -rs --arg job "$job" 'if length > 0 and all(.jobs | type == "array") and (map(.jobs[]) | length) == .[0].total_count
            then map(.jobs[]) else halt_error end
            | map(select(.name == $job) | if has("runner_name") then . else halt_error end
                | select((.runner_name // "") != "" and .conclusion != "success"))
            | group_by([.started_at, .completed_at])[] | min_by(.id)
            | "\(.id) \(if .status != "completed" then "running"
                elif .conclusion == "cancelled" and (.steps | type) == "array" and all(.steps[]; .conclusion != "failure") then "stopped"
                else "failed" end)"' 2>/dev/null)" || untold "GitHub could not list the jobs of Build $run"
    while read -r id result; do
        case "$result" in
            "") ;;
            running) untold "the job is still running in Build $run" ;;
            stopped)
                notes="$(gh api "repos/$GITHUB_REPOSITORY/check-runs/$id/annotations" 2>/dev/null)" || untold "GitHub could not say why the job ended in Build $run"
                jq -e 'any(.[]; .message | startswith("Canceling since a higher priority waiting request for "))' <<<"$notes" >/dev/null 2>&1 \
                    || { echo "the job started in Build $run and was stopped"; exit 1; } ;;
            *) echo "the job ran and failed in Build $run"; exit 1 ;;
        esac
    done <<<"$results"
done
