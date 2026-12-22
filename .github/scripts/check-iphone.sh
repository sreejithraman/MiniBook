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

# GitHub's own words on a job it gave up on. A job someone cancelled says who, or what, cancelled it.
attempts=""
for (( attempt = 1; attempt <= GITHUB_RUN_ATTEMPT; attempt++ )); do
    attempts+="$(gh api "$api/actions/runs/$GITHUB_RUN_ID/attempts/$attempt/jobs?per_page=100")" \
        || refuse "GitHub could not say what attempt $attempt did."
done
lost="$(jq -rs -f "$here/iphone-lost.jq" <<<"$attempts" 2>&1)" \
    || refuse "A local run can't stand in for the iPhone UI tests: ${lost:-GitHub gave no answer}."
while read -r job; do
    notes="$(gh api "$api/check-runs/$job/annotations")" || refuse "GitHub could not say why the iPhone job ended."
    jq -e 'type == "array" and length > 0 and all(.message
            == "The job was not acquired by Runner of type hosted even after multiple attempts")' <<<"$notes" > /dev/null \
        || refuse "GitHub does not say that the iPhone job never got a Mac."
done <<<"$lost"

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
# owner's own count, and the newest of them.
for sha in "${same[@]}"; do
    statuses="$(gh api "$api/commits/$sha/statuses?per_page=100")" || refuse "GitHub could not say whether the tests passed locally."
    record="$(jq -c --argjson owner "$GITHUB_REPOSITORY_OWNER_ID" \
        'map(select(.context == "iPhone UI tests (local)" and .creator.type == "User" and .creator.id == $owner)) | first // empty' \
        <<<"$statuses")" || refuse "GitHub's record of the local tests could not be read."
    [[ -n "$record" && "$(jq -r .state <<<"$record")" == success ]] || continue
    echo "::warning title=iPhone UI tests not run on GitHub::This build relies on a local run of them."
    {
        echo "### The iPhone UI tests did not run on GitHub"
        echo
        echo "GitHub gave them no Mac in $(wc -l <<<"$lost" | tr -d ' ') attempt(s). This build relies on the same tests passing on the owner's Mac, from a clean checkout of the same source."
        echo
        jq -r '"\(.description) Recorded \(.created_at) by @\(.creator.login) on "' <<<"$record" | tr -d '\n'
        echo "$sha."
    } | tee -a "$GITHUB_STEP_SUMMARY"
    exit 0
done
refuse "GitHub gave the iPhone UI tests no Mac, and there is no local pass for this source. Run Scripts/record-iphone-pass.sh $GITHUB_SHA."
