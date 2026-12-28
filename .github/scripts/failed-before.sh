#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   failed-before.sh <job> <head commit> <event or ""> [<run>/<attempt>]
#
# Fails with 1 if the job took a Mac in any Build of that head, of that event if one is given, and didn't
# pass: a local pass must not hide such a result. Fails with 2 if GitHub can't tell, or while the job runs.
# GitHub's answer must show the job in the given attempt. Reads GITHUB_REPOSITORY.
set -euo pipefail
job="$1" head="$2" event="$3" own="${4:-}"
actions="repos/$GITHUB_REPOSITORY/actions"
untold() { echo "$*"; exit 2; }

runs="$(gh api "$actions/workflows/build.yml/runs?${event:+event=$event&}head_sha=$head&per_page=100" 2>/dev/null \
    | jq -er 'if (.workflow_runs | type) == "array" and .total_count == (.workflow_runs | length) and .total_count > 0
              then .workflow_runs[].id else halt_error end' 2>/dev/null)" || untold "GitHub could not list the Builds of $head"
jobs=""
for run in $runs; do
    jobs+="$(gh api --paginate "$actions/runs/$run/jobs?filter=all&per_page=100" 2>/dev/null \
        | jq -cs 'if length > 0 and all(.jobs | type == "array") and (map(.jobs[]) | length) == .[0].total_count
                  then map(.jobs[]) else halt_error end' 2>/dev/null)" || untold "GitHub could not list the jobs of Build $run"
done
jq -rs --arg job "$job" --arg own "$own" '
    add | map(select(.name == $job))
    | if any(has("runner_name") and (.steps | type) == "array" | not) or ($own != "" and all("\(.run_id)/\(.run_attempt)" != $own))
      then "GitHub does not show all that the job did" | halt_error(2) else . end
    | map(select(((.runner_name // "") != "" or .steps != []) and .conclusion != "success"))
    | if any(.status == "completed") then "the job took a Mac in Build \(map(select(.status == "completed"))[0].run_id) and did not pass" | halt_error(1)
      elif . != [] then "the job is still running in Build \(.[0].run_id)" | halt_error(2) else empty end' <<<"$jobs" 2>&1
