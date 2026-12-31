#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Does the work of one of Build's Mac jobs on this Mac, from a clean checkout, and records on GitHub that
# it passed. Build then accepts that if GitHub gives the job no Mac of its own. Records nothing
# unless everything passes. Needs gh signed in as the repository's owner. It runs the source's own code
# as you, so all of that must be on branches of this repository, not on a fork's.
#
#   Scripts/record-local-pass.sh --pull-request <number>
#       The archive job, for the proposed merge that the pull request's newest Build tests: the unsigned
#       archive, the string catalogs and, unless only the app changed, the package tests. For a draft,
#       Build then asks GitHub for no Mac once it is marked ready. Otherwise this runs Build's `test`
#       again if it has already failed.
#
#   Scripts/record-local-pass.sh [--phone <udid> [--set <device set>]] [<commit>]
#       The iPhone UI tests, for a commit that heads a branch and is to go to TestFlight. <commit> is
#       HEAD unless given. --phone names an iPhone 17 simulator to use, in another device set with
#       --set; otherwise it is the newest one here, as on GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "error: $*" >&2; exit 1; }

phone="" devices="" commit="" number=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --phone) phone="${2:?--phone needs a simulator}"; shift 2 ;;
        --set) devices="${2:?--set needs a folder}"; shift 2 ;;
        --pull-request) number="${2:?--pull-request needs a number}"; shift 2 ;;
        -*) fail "unknown argument $1" ;;
        *) commit="$1"; shift ;;
    esac
done
# shellcheck source=Scripts/clean-checkout.sh
source Scripts/clean-checkout.sh

# The newest Build of the pull request: its id, attempt and status.
newest() {
    gh api "$api/actions/workflows/build.yml/runs?event=pull_request&head_sha=$head&per_page=50" \
        | jq -er --argjson number "$number" '[.workflow_runs[] | select(any(.pull_requests[]; .number == $number))]
            | max_by(.id) | values | "\(.id) \(.run_attempt) \(.status)"'
}

# Fails if the archive job took a Mac and didn't pass, or is running on one: a local pass would not count.
check_needed() {
    local why
    why="$(GITHUB_REPOSITORY="$repository" .github/scripts/failed-before.sh archive "$head" pull_request "$run/$attempt")" \
        || fail "a local pass would not count: $why"
}

# tested_by <run>: the proposed merge that a Build tests, and "draft" if it was one then, or nothing if it
# doesn't say.
tested_by() {
    local checks id notes merge=""
    # A job that isn't repeated is listed again without its notes.
    checks="$(gh api --paginate "$api/actions/runs/$1/jobs?filter=all&per_page=100" \
        | jq -r '.jobs[] | select(.name == "checks" and .conclusion == "success") | .id')" || return
    for id in $checks; do
        notes="$(gh api "$api/check-runs/$id/annotations")" || return
        merge="$(jq -r '{"Proposed merge": "", "Proposed merge of a draft": " draft"} as $titles
            | map(select($titles[.title // ""]) | .message + $titles[.title])[0] // ""' <<<"$notes")" || return
        if [[ -n "$merge" ]]; then break; fi
    done
    echo "$merge"
}

# Finds the commit that the pull request's newest Build tests, and brings it here. That commit is on no
# branch, and anyone with a fork can make one that looks like it, so it must be what Git makes of merging
# the pull request's head into a commit of its base branch.
find_merge() {
    local pull base tip parents
    [[ "$number" =~ ^[1-9][0-9]*$ ]] || fail "--pull-request needs a number"
    pull="$(gh api "$api/pulls/$number")" || fail "GitHub does not show pull request $number"
    jq -e --arg repository "$repository" '.head.repo.full_name == $repository' <<<"$pull" >/dev/null \
        || fail "pull request $number comes from a fork"
    jq -e '.state == "open"' <<<"$pull" >/dev/null || fail "pull request $number is not open"
    head="$(jq -er .head.sha <<<"$pull")" && base="$(jq -er .base.ref <<<"$pull")" || fail "pull request $number can't be read"

    read -r run attempt _ <<<"$(newest)" && [[ -n "$run" ]] || fail "pull request $number has no Build of its newest commit"
    check_needed
    commit="$(tested_by "$run")" || fail "Build $run can't be read"
    commit="${commit% draft}"
    [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "Build $run doesn't say what it tests. Wait for its checks to pass"

    tip="$(gh api "$api/git/ref/heads/$base" --jq .object.sha)" || fail "GitHub does not show the branch $base"
    git fetch --quiet --no-tags --no-write-fetch-head origin "$commit" "$head" "$tip" || fail "$commit can't be fetched"
    parents="$(git rev-parse "$commit^@")"
    [[ "$(wc -l <<<"$parents" | tr -d ' ')" == 2 && "$(tail -1 <<<"$parents")" == "$head" ]] \
        || fail "$commit does not merge the head of pull request $number"
    git merge-base --is-ancestor "$commit^1" "$tip" || fail "$commit does not merge into $base"
    [[ "$(git merge-tree --write-tree "$commit^1" "$head")" == "$(git rev-parse "$commit^{tree}")" ]] \
        || fail "$commit holds more than the merge of pull request $number"
}

# Before the long work, not after.
require_owner
if [[ -n "$number" ]]; then
    [[ -z "$phone$devices$commit" ]] || fail "--pull-request takes no simulator and no commit"
    find_merge
else
    commit="$(git rev-parse --verify --quiet "${commit:-HEAD}^{commit}")" || fail "there is no such commit here"
    # GitHub shows a fork's commits under this repository too, but not among the heads of its branches.
    heads="$(gh api "$api/commits/$commit/branches-where-head" --jq length)" || fail "$commit is not on GitHub"
    (( heads > 0 )) || fail "$commit does not head a branch of $repository"
fi

check_out "$commit"

test_iphone() {
    local ended counts device kept
    echo "==> Building the iPhone UI tests of $commit"
    clean .github/scripts/iphone-tests.sh build
    if [[ -z "$phone" ]]; then
        phone="$(xcrun simctl list devices available --json | jq -erf .github/scripts/iphone.jq)"
    fi
    echo "==> Testing"
    ended=0
    clean .github/scripts/iphone-tests.sh test "$phone" "$work/result.xcresult" ${devices:+"$devices"} || ended=$?
    counts="$(clean .github/scripts/iphone-tests.sh verify "$work/result.xcresult")" || {
        kept="$(mktemp -d)/iPhone.xcresult"
        if mv "$work/result.xcresult" "$kept" 2>/dev/null; then echo "The result is in $kept"; fi
        fail "not every test passed: ${counts:-no result}"
    }
    (( ended == 0 )) || fail "the test run ended with status $ended"
    echo "$counts"
    device="$(xcrun xcresulttool get test-results summary --path "$work/result.xcresult" \
        | jq -er '[.devicesAndConfigurations[].device | "\(.modelName), iOS \(.osVersion)"] | join("; ")')"
    [[ "$device" =~ ^"iPhone 17, iOS "[0-9.]+$ ]] || fail "the tests ran on $device, not on one iPhone 17"
    context="iPhone UI tests (local)"
    passed="$(sed -E 's/^[^0-9]*([0-9]+) passed.*/\1/' <<<"$counts") passed on $device"
}

test_archive() {
    local scope
    scope="$(clean .github/scripts/pr-scope.sh HEAD^1 HEAD)"
    [[ "$scope" == app || "$scope" == full ]] || fail "pull request $number needs no Mac"
    archive_and_test 1 "$scope"
    context="Archive (local)"
}

if [[ -n "$number" ]]; then test_archive; else test_iphone; fi

unchanged "$commit"
if [[ -n "$number" ]]; then check_needed; fi
gh api "$api/statuses/$commit" -f state=success -f context="$context" \
    -f description="$passed, with Xcode $version." --silent
echo "==> Recorded on $commit"

if [[ -z "$number" ]]; then
    echo "If its Build has already looked for this and isn't restarted, re-run the job Accept the iPhone UI tests there."
    exit 0
fi
# Runs the job test again if it failed for want of this pass. That cancels any other Build of the pull
# request, so it must be the newest one, of the newest commit, and not a draft's, which fails regardless.
restart_test() {
    local wait now current attempt status tested ended
    for wait in 5 10 15 30 0; do
        now="$(gh api "$api/pulls/$number" --jq .head.sha)" && read -r current attempt status <<<"$(newest)" && [[ -n "$current" ]] || return
        if [[ "$now" != "$head" ]]; then echo "The pull request has a newer commit, which this pass does not cover."; return; fi
        tested="$(tested_by "$current")" || return
        if [[ -z "$tested" && "$status" != completed ]]; then
            echo "A newer Build has begun. This pass counts there if it tests the same proposed merge."
            return
        elif [[ "${tested% draft}" != "$commit" ]]; then
            echo "The pull request has a newer Build, which this pass does not cover."
            return
        elif [[ "$tested" == *" draft" ]]; then
            echo "Once the pull request is ready for review, Build asks GitHub for no Mac, unless the base branch has moved on."
            return
        fi
        ended="$(gh api "$api/actions/runs/$current/attempts/$attempt/jobs?per_page=100" \
            | jq -er 'if .total_count == (.jobs | length) then .jobs else halt_error end
                | map(select(.name == "test") | "\(.id) \(.conclusion)")[0] // "none"')" || return
        if [[ "$ended" != *" failure" ]]; then
            if [[ "$status" == completed ]]; then
                echo "Build's job test did not fail, so nothing was started again."
            else
                echo "Build is still running. If GitHub finds no Mac for the archive, its job test looks for this pass."
            fi
            return
        elif [[ "$status" == completed ]]; then
            gh run rerun --job "${ended% failure}" -R "$repository" || return
            echo "Started only the job test again."
            return
        fi
        # The job has failed, and its Build is about to end. Until then GitHub can't start it again.
        sleep "$wait"
    done
    return 1
}
restart_test || fail "the pass is recorded, but GitHub does not say how Build is doing. If its job test failed, re-run that by hand"
