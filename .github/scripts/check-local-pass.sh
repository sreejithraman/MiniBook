#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   check-local-pass.sh iphone     lets a Build of main upload
#   check-local-pass.sh archive    lets a pull request pass; never main, which signs what it archived
#   check-local-pass.sh recorded   asks the same as archive before GitHub is asked for a Mac. A no is no
#                                  error, so it doesn't wait to ask again.
#
# Decides whether a Mac job of this Build counts as passed. It passed here, as RESULT says; or
# Scripts/record-local-pass.sh recorded that the same work passed on a Mac of the repository's owner, for
# this same source, and no Build of the head hides another result: wherever the job took a Mac, it passed.
# Refuses in any doubt.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
api="repos/$GITHUB_REPOSITORY"
early=""
if [[ "${1:-}" == recorded ]]; then early=yes; set -- archive; fi
refuse() { if [[ -n "$early" ]]; then echo "$*"; else echo "::error::$*"; fi; exit 1; }

case "${1:-}" in
    iphone) job="iPhone UI tests" context="iPhone UI tests (local)" record="Scripts/record-local-pass.sh $GITHUB_SHA"
        head="$GITHUB_SHA" event="" ;;
    archive) job=archive context="Archive (local)" record="Scripts/record-local-pass.sh --pull-request ${PULL_REQUEST:-<number>}"
        head="${HEAD_SHA:-}" event=pull_request ;;
    *) refuse "Expected iphone, archive or recorded." ;;
esac
if [[ "${RESULT:-}" == success ]]; then
    echo "Passed on GitHub: $job."
    exit 0
fi
if [[ "$1" == archive ]]; then
    [[ "${GITHUB_EVENT_NAME:-}" == pull_request ]] || refuse "Only a pull request can go without an archive from GitHub."
    [[ "${HEAD_REPOSITORY:-}" == "$GITHUB_REPOSITORY" ]] || refuse "A pull request from a fork needs an archive from GitHub."
    [[ -n "$head" ]] || refuse "Unknown head of the pull request."
fi
[[ "$GITHUB_RUN_ID" =~ ^[1-9][0-9]*$ && "$GITHUB_RUN_ATTEMPT" =~ ^[1-9][0-9]*$ ]] || refuse "Unknown attempt."
[[ "$GITHUB_REPOSITORY_OWNER_ID" =~ ^[1-9][0-9]*$ ]] || refuse "Unknown repository owner."

# How look, below, ends without a pass: with a clear no, or without an answer, to ask again.
no() { echo "$*"; exit 1; }
untold() { echo "$*"; exit 2; }
# describe <commit>: its tree and its parents, as one JSON object
describe() {
    gh api "$api/git/commits/$1" 2>/dev/null \
        | jq -ces 'if length == 1 then .[0] | {tree: (.tree.sha | strings), parents: [.parents[].sha]} else halt_error end' 2>/dev/null
}

# Prints the local pass that stands in for the job, or why none does.
look() {
    local answer commit parent same sha records="" pass holder own="$GITHUB_RUN_ID/$GITHUB_RUN_ATTEMPT"
    # Early, this attempt has no such job yet.
    if [[ -n "$early" ]]; then own=""; fi
    "$here/failed-before.sh" "$job" "$head" "$event" "$own" || exit

    # The same source is this commit. For the iPhone tests it can also be a parent with the same tree: the
    # head of a pull request that was up to date when it was merged.
    same=("$GITHUB_SHA")
    if [[ "$1" == iphone ]]; then
        commit="$(describe "$GITHUB_SHA")" || untold "GitHub could not describe this commit"
        for parent in $(jq -r '.parents[]' <<<"$commit"); do
            answer="$(describe "$parent")" || untold "GitHub could not describe a parent of this commit"
            if [[ "$(jq .tree <<<"$answer")" == "$(jq .tree <<<"$commit")" ]]; then same+=("$parent"); fi
        done
    fi

    # Anyone who may push can write a status, and so can a workflow that is given leave to. Only the
    # owner's own count, and the newest of them on any of these commits. To GitHub, a context in other
    # capitals is the same one.
    for sha in "${same[@]}"; do
        answer="$(gh api --paginate "$api/commits/$sha/statuses?per_page=100" 2>/dev/null \
            | jq -cs --arg sha "$sha" --arg context "$context" --argjson owner "$GITHUB_REPOSITORY_OWNER_ID" '
                if length == 0 or any(type != "array") then halt_error else add end | .[]
                | if (.context | type) != "string" then halt_error else . end
                | select((.context | ascii_downcase) == ($context | ascii_downcase))
                | if (.id | type) != "number" or (.creator.id | type) != "number" then halt_error else . end
                | select(.creator.type == "User" and .creator.id == $owner)
                | {id, state, sha: $sha, text: "\(.description) Recorded \(.created_at) by @\(.creator.login) on \($sha)."}' 2>/dev/null)" \
            || untold "GitHub could not say whether the tests passed locally"
        records+="$answer"$'\n'
    done
    pass="$(jq -cs 'max_by(.id) // {} | select(.state == "success")' <<<"$records")"
    [[ -n "$pass" ]] || no "there is no local pass for this source. Run $record"
    # The parent that holds the pass has Builds of its own.
    holder="$(jq -r .sha <<<"$pass")"
    if [[ "$holder" != "$GITHUB_SHA" ]]; then
        "$here/failed-before.sh" "$job" "$holder" "$event" || exit
    fi
    jq -r .text <<<"$pass"
}
for wait in 5 10 15 30 0; do
    status=0
    answer="$(look "$1")" || status=$?
    if [[ -n "$early" ]] || (( status != 2 || wait == 0 )); then break; fi
    echo "$answer. Asking again in $wait seconds."
    sleep "$wait"
done
(( status == 0 )) || refuse "No local run can stand in for the $job: $answer."
if [[ -n "$early" ]]; then echo "$answer"; exit 0; fi

echo "::warning title=Not run on GitHub::This build relies on a local run of the $job."
tee -a "$GITHUB_STEP_SUMMARY" <<EOF
### The $job did not run on GitHub

This build relies on the same work passing on the owner's Mac, from a clean checkout of the same source.

$answer
EOF
