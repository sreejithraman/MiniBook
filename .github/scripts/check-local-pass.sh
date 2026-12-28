#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   check-local-pass.sh iphone     lets a Build of main upload
#   check-local-pass.sh archive    lets a pull request pass; never main, which signs what it archived
#
# Decides whether a Mac job of this Build counts as passed. It passed here, as RESULT says; or GitHub
# never gave it a Mac in any attempt, and Scripts/record-local-pass.sh recorded that the same work
# passed on a Mac of the repository's owner, for this same source. If the job took a Mac and failed in
# another Build of the same head, that stands until there is a new commit. Refuses in any doubt.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
api="repos/$GITHUB_REPOSITORY"
refuse() { echo "::error::$*"; exit 1; }

case "${1:-}" in
    iphone) job="iPhone UI tests" context="iPhone UI tests (local)" record="Scripts/record-local-pass.sh $GITHUB_SHA"
        head="$GITHUB_SHA" event="" ;;
    archive) job=archive context="Archive (local)" record="Scripts/record-local-pass.sh --pull-request ${PULL_REQUEST:-<number>}"
        head="${HEAD_SHA:-}" event=pull_request ;;
    *) refuse "Expected iphone or archive." ;;
esac
# Any other word is left to GitHub's record: a lost job is "abandoned" here and "cancelled" there.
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
# one <type> <doubt> <path>…: GitHub's answer, which must be one value of that type.
one() {
    local answer
    answer="$(gh api "${@:3}" 2>/dev/null \
        | jq -cs --arg type "$1" 'if length == 1 and (.[0] | type) == $type then .[0] else halt_error end' 2>/dev/null)" || untold "$2"
    echo "$answer"
}

# Prints the number of jobs GitHub lost and the local pass that stands in for them, or why none does.
look() {
    local attempt answer attempts="" ids id commit tree parents parent same sha records="" pass holder
    for (( attempt = 1; attempt <= GITHUB_RUN_ATTEMPT; attempt++ )); do
        answer="$(one object "GitHub could not say what attempt $attempt did" \
            "$api/actions/runs/$GITHUB_RUN_ID/attempts/$attempt/jobs?per_page=100")" || { echo "$answer"; exit 2; }
        attempts+="$answer"$'\n'
    done
    ids="$(jq -rs --arg job "$job" -f "$here/lost.jq" <<<"$attempts" 2>&1)" || { local status=$?; echo "$ids"; exit "$status"; }
    while read -r id; do
        # GitHub's own words on a job it gave up on. A job someone cancelled says who, or what, did it.
        answer="$(one array "GitHub could not say why the job ended" "$api/check-runs/$id/annotations")" || { echo "$answer"; exit 2; }
        [[ "$answer" != "[]" ]] || untold "GitHub does not say why the job ended"
        jq -e 'all(.message == "The job was not acquired by Runner of type hosted even after multiple attempts")' <<<"$answer" > /dev/null \
            || no "GitHub does not say that no Mac took the job"
    done <<<"$ids"
    answer="$("$here/failed-before.sh" "$job" "$head" $event)" || { local status=$?; echo "$answer"; exit "$status"; }

    # The same source is this commit. For the iPhone tests it can also be a parent with the same tree: the
    # head of a pull request that was up to date when it was merged.
    same=("$GITHUB_SHA") parents=""
    if [[ "$1" == iphone ]]; then
        commit="$(one object "GitHub could not describe this commit" "$api/git/commits/$GITHUB_SHA")" || { echo "$commit"; exit 2; }
        tree="$(jq -er '.tree.sha | strings' <<<"$commit")" && parents="$(jq -r '.parents[].sha' <<<"$commit" 2>/dev/null)" \
            || untold "GitHub's description of this commit could not be read"
    fi
    while read -r parent; do
        [[ -n "$parent" ]] || continue
        answer="$(one object "GitHub could not describe a parent of this commit" "$api/git/commits/$parent")" || { echo "$answer"; exit 2; }
        answer="$(jq -er '.tree.sha | strings' <<<"$answer")" || untold "GitHub's description of a parent of this commit could not be read"
        if [[ "$answer" == "$tree" ]]; then same+=("$parent"); fi
    done <<<"$parents"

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
        answer="$("$here/failed-before.sh" "$job" "$holder" $event)" || { local status=$?; echo "$answer"; exit "$status"; }
    fi
    echo "$(wc -l <<<"$ids" | tr -d ' ') $(jq -r .text <<<"$pass")"
}
for wait in 5 10 15 30 0; do
    status=0
    answer="$(look "$1")" || status=$?
    if (( status != 2 || wait == 0 )); then break; fi
    echo "$answer. Asking again in $wait seconds."
    sleep "$wait"
done
(( status == 0 )) || refuse "No local run can stand in for the $job: $answer."

echo "::warning title=Not run on GitHub::This build relies on a local run of the $job."
tee -a "$GITHUB_STEP_SUMMARY" <<EOF
### The $job did not run on GitHub

GitHub gave this job no Mac in ${answer%% *} attempt(s). This build relies on the same work passing on the owner's Mac, from a clean checkout of the same source.

${answer#* }
EOF
