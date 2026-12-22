#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Decides whether the iPhone UI tests let this Build of main upload. They passed here, in IPHONE's
# words; or GitHub never gave them a Mac in any attempt, and Scripts/record-iphone-pass.sh recorded
# that they passed on a Mac of the repository's owner, for this same source. Refuses in any doubt.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
api="repos/$GITHUB_REPOSITORY"
refuse() { echo "::error::$*"; exit 1; }

if [[ "$IPHONE" == success ]]; then
    echo "The iPhone UI tests passed."
    exit 0
fi
[[ "$IPHONE" == cancelled ]] || refuse "The iPhone UI tests ended in ${IPHONE:-an unknown state}."
[[ "$GITHUB_RUN_ID" =~ ^[1-9][0-9]*$ && "$GITHUB_RUN_ATTEMPT" =~ ^[1-9][0-9]*$ ]] || refuse "Unknown attempt."
[[ "$GITHUB_REPOSITORY_OWNER_ID" =~ ^[1-9][0-9]*$ ]] || refuse "Unknown repository owner."

# Prints the ids of the iPhone jobs GitHub gave up on, or why a local run can't stand in for them. Ends
# with status 1 if one of them did anything else, and 2 if GitHub doesn't say.
lost() {
    local attempt jobs attempts="" ids job notes
    for (( attempt = 1; attempt <= GITHUB_RUN_ATTEMPT; attempt++ )); do
        jobs="$(gh api "$api/actions/runs/$GITHUB_RUN_ID/attempts/$attempt/jobs?per_page=100" 2>/dev/null \
            | jq -cs 'if length == 1 then .[0] else halt_error end' 2>/dev/null)" \
            || { echo "GitHub could not say what attempt $attempt did"; return 2; }
        attempts+="$jobs"$'\n'
    done
    ids="$(jq -rs -f "$here/iphone-lost.jq" <<<"$attempts" 2>&1)" || { local status=$?; echo "$ids"; return "$status"; }
    while read -r job; do
        # GitHub's own words on a job it gave up on. A job someone cancelled says who, or what, did it.
        notes="$(gh api "$api/check-runs/$job/annotations" 2>/dev/null)" || { echo "GitHub could not say why the job ended"; return 2; }
        jq -e 'type == "array" and length > 0' <<<"$notes" > /dev/null 2>&1 || { echo "GitHub does not say why the job ended"; return 2; }
        jq -e 'all(.message == "The job was not acquired by Runner of type hosted even after multiple attempts")' <<<"$notes" > /dev/null \
            || { echo "GitHub does not say that no Mac took the job"; return 1; }
    done <<<"$ids"
    echo "$ids"
}
for wait in 5 10 15 30 0; do
    status=0
    answer="$(lost)" || status=$?
    if (( status != 2 || wait == 0 )); then break; fi
    echo "$answer. Asking again in $wait seconds."
    sleep "$wait"
done
(( status == 0 )) || refuse "A local run can't stand in for the iPhone UI tests: $answer."

# The same source is this commit, or a parent with the same tree: the head of a pull request that was
# up to date when it was merged.
commit="$(gh api "$api/git/commits/$GITHUB_SHA")" || refuse "GitHub could not describe this commit."
tree="$(jq -er '.tree.sha' <<<"$commit")" || refuse "GitHub's description of this commit could not be read."
parents="$(jq -er '[.parents[].sha] | join("\n")' <<<"$commit")" || refuse "GitHub's description of this commit could not be read."
same=("$GITHUB_SHA")
while read -r parent; do
    [[ -n "$parent" ]] || continue
    other="$(gh api "$api/git/commits/$parent" --jq .tree.sha)" || refuse "GitHub could not describe a parent of this commit."
    if [[ "$other" == "$tree" ]]; then same+=("$parent"); fi
done <<<"$parents"

# Anyone who may push can write a status, and so can a workflow that is given leave to. Only the
# owner's own count, and the newest of them on any of these commits.
records=""
for sha in "${same[@]}"; do
    statuses="$(gh api "$api/commits/$sha/statuses?per_page=100")" || refuse "GitHub could not say whether the tests passed locally."
    records+="$(jq -c --arg sha "$sha" --argjson owner "$GITHUB_REPOSITORY_OWNER_ID" \
        'if type != "array" then halt_error else .[] end
         | select(.context == "iPhone UI tests (local)" and .creator.type == "User" and .creator.id == $owner)
         | {id, state, sha: $sha, text: "\(.description) Recorded \(.created_at) by @\(.creator.login) on \($sha)."}' \
        <<<"$statuses" 2>/dev/null)"$'\n' || refuse "GitHub's record of the local tests could not be read."
done
record="$(jq -cs 'max_by(.id) // empty' <<<"$records")"
[[ -n "$record" && "$(jq -r .state <<<"$record")" == success ]] \
    || refuse "GitHub gave the iPhone UI tests no Mac, and there is no local pass for this source. Run Scripts/record-iphone-pass.sh $GITHUB_SHA."

echo "::warning title=iPhone UI tests not run on GitHub::This build relies on a local run of them."
tee -a "$GITHUB_STEP_SUMMARY" <<EOF
### The iPhone UI tests did not run on GitHub

GitHub gave them no Mac in $(wc -l <<<"$answer" | tr -d ' ') attempt(s). This build relies on the same tests passing on the owner's Mac, from a clean checkout of the same source.

$(jq -r .text <<<"$record")
EOF
