#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Starts the jobs of a failed Build again if GitHub never ran them. Reads the run that ended from RUN,
# ATTEMPT, EVENT, BRANCH, HEAD_REPOSITORY and HEAD_SHA.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
api="repos/$GITHUB_REPOSITORY/actions"
if [[ "$EVENT" == pull_request ]]; then
    limit=1
    query=(-f event=pull_request)
elif [[ "$BRANCH" == main && "$HEAD_REPOSITORY" == "$GITHUB_REPOSITORY" ]]; then
    # A beta needs three Mac jobs, and an attempt that finds none takes 15 minutes.
    limit=5
    query=()
else
    echo "Not a Build to restart: $EVENT on $BRANCH."
    exit 0
fi

decide() {
    (( ATTEMPT <= limit )) || { echo "restarted as often as allowed ($limit)"; return; }
    # A rerun acts on the run's latest attempt and cancels newer runs for a pull request, so act only
    # while this attempt is the newest Build of the branch.
    local current head why
    current="$(gh api -X GET "$api/workflows/build.yml/runs" ${query[@]+"${query[@]}"} -f branch="$BRANCH" -f per_page=50 \
        | jq -r --arg head "$HEAD_REPOSITORY" --arg event "$EVENT" \
          '[.workflow_runs[] | select(.head_repository.full_name == $head
                and (.event == "pull_request") == ($event == "pull_request"))][0]
           | "\(.id) \(.run_attempt) \(.status)"')" || return 1
    [[ "$current" == "$RUN $ATTEMPT completed" ]] || { echo "superseded by $current"; return; }
    if [[ "$EVENT" != pull_request ]]; then
        head="$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha)" || return 1
        [[ "$HEAD_SHA" == "$head" ]] || { echo "main has moved on"; return; }
        why="$("$here/upload-unused.sh" "$RUN" "$ATTEMPT")" || { echo "${why:-the attempts could not be checked}"; return; }
    fi
    gh api "$api/runs/$RUN/attempts/$ATTEMPT/jobs?per_page=100" | jq -rf "$here/unstarted.jq"
}
decision="$(decide)"
if [[ "$decision" == "accept "[1-9]* ]]; then
    # A local pass may have been recorded since that job refused.
    if RESULT="" GITHUB_RUN_ID="$RUN" GITHUB_RUN_ATTEMPT="$ATTEMPT" GITHUB_SHA="$HEAD_SHA" GITHUB_STEP_SUMMARY=/dev/null \
        "$here/check-local-pass.sh" iphone > /dev/null; then
        decision="restart only ${decision#accept }"
    else
        decision=restart
    fi
fi
echo "Build attempt $ATTEMPT: $decision" | tee -a "$GITHUB_STEP_SUMMARY"
case "$decision" in
    restart) which=("$RUN" --failed) ;;
    "restart only "[1-9]*) which=(--job "${decision#restart only }") ;;
    *) exit 0 ;;
esac

# Someone may have re-run the jobs by hand since the check above; that is what we wanted.
if ! failure="$(gh run rerun "${which[@]}" -R "$GITHUB_REPOSITORY" 2>&1)"; then
    if (( $(gh api "$api/runs/$RUN" --jq .run_attempt) > ATTEMPT )); then
        echo "Attempt $((ATTEMPT + 1)) was already started." | tee -a "$GITHUB_STEP_SUMMARY"
        exit 0
    fi
    echo "$failure" >&2
    exit 1
fi
echo "Started the unstarted jobs again as attempt $((ATTEMPT + 1))." >> "$GITHUB_STEP_SUMMARY"
