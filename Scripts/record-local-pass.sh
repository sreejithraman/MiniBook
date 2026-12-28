#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Does the work of one of Build's Mac jobs on this Mac, from a clean checkout, and records on GitHub that
# it passed. Build then accepts that if GitHub never gives the job a Mac of its own. Records nothing
# unless everything passes. Needs gh signed in as the repository's owner. It runs the source's own code
# as you, so all of that must be on branches of this repository, not on a fork's.
#
#   Scripts/record-local-pass.sh --pull-request <number>
#       The archive job, for the proposed merge that the pull request's newest Build tests: the unsigned
#       archive, the string catalogs and, unless only the app changed, the package tests. Then runs
#       Build's `test` again if it has already failed.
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
repository="${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')}"
api="repos/$repository"

# The newest Build of the pull request: its id, attempt and status.
newest() {
    gh api "$api/actions/workflows/build.yml/runs?event=pull_request&head_sha=$head&per_page=50" \
        | jq -er --argjson number "$number" '[.workflow_runs[] | select(any(.pull_requests[]; .number == $number))]
            | max_by(.id) | values | "\(.id) \(.run_attempt) \(.status)"'
}

# Fails unless the pull request still needs a local pass, and one would count.
check_needed() {
    local jobs why
    jobs="$(gh api --paginate "$api/actions/runs/$run/jobs?filter=all&per_page=100" | jq -s '[.[].jobs[]]')" || fail "Build $run can't be read"
    jq -e 'any(.name == "archive" and (.runner_name // "") != "") | not' <<<"$jobs" >/dev/null \
        || fail "GitHub gave the archive job of Build $run a Mac, so its own result counts"
    why="$(GITHUB_REPOSITORY="$repository" .github/scripts/failed-before.sh archive "$head" pull_request)" \
        || fail "a local pass would not count: $why"
    # A job that isn't repeated is listed again without its notes.
    checks="$(jq -r '.[] | select(.name == "checks" and .conclusion == "success") | .id' <<<"$jobs")"
}

# Finds the commit that the pull request's newest Build tests, and brings it here. That commit is on no
# branch, and anyone with a fork can make one that looks like it, so it must be what Git makes of merging
# the pull request's head into a commit of its base branch.
find_merge() {
    local pull base tip id notes parents
    [[ "$number" =~ ^[1-9][0-9]*$ ]] || fail "--pull-request needs a number"
    pull="$(gh api "$api/pulls/$number")" || fail "GitHub does not show pull request $number"
    jq -e --arg repository "$repository" '.head.repo.full_name == $repository' <<<"$pull" >/dev/null \
        || fail "pull request $number comes from a fork"
    jq -e '.state == "open"' <<<"$pull" >/dev/null || fail "pull request $number is not open"
    jq -e '.draft == false' <<<"$pull" >/dev/null || fail "pull request $number is a draft. Mark it ready first"
    head="$(jq -er .head.sha <<<"$pull")" && base="$(jq -er .base.ref <<<"$pull")" || fail "pull request $number can't be read"

    read -r run _ <<<"$(newest)" && [[ -n "$run" ]] || fail "pull request $number has no Build of its newest commit"
    check_needed
    commit=""
    for id in $checks; do
        notes="$(gh api "$api/check-runs/$id/annotations")" || fail "Build $run doesn't say what it tests"
        commit="$(jq -r 'map(select(.title == "Proposed merge") | .message)[0] // ""' <<<"$notes")"
        if [[ -n "$commit" ]]; then break; fi
    done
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
owner="$(gh api "$api" --jq .owner.id)" || fail "GitHub does not show $repository"
[[ "$(gh api user --jq .id)" == "$owner" ]] || fail "only the owner of $repository can record a pass that counts"
if [[ -n "$number" ]]; then
    [[ -z "$phone$devices$commit" ]] || fail "--pull-request takes no simulator and no commit"
    find_merge
else
    commit="$(git rev-parse --verify --quiet "${commit:-HEAD}^{commit}")" || fail "there is no such commit here"
    # GitHub shows a fork's commits under this repository too, but not among the heads of its branches.
    heads="$(gh api "$api/commits/$commit/branches-where-head" --jq length)" || fail "$commit is not on GitHub"
    (( heads > 0 )) || fail "$commit does not head a branch of $repository"
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone --quiet --shared --template= --no-checkout . "$work/source"
git -C "$work/source" checkout --quiet --detach "$commit"
# Without this shell's settings: some change what is built, or reach the tests.
clean() { (cd "$work/source" && env -i HOME="$HOME" USER="$USER" PATH="$PATH" TMPDIR="$work" ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} "$@"); }

# As strict as Build about Xcode, which must also stay the same one until the end.
DEVELOPER_DIR="$(clean xcode-select -p)" || fail "no Xcode is selected"
export DEVELOPER_DIR
xcode="$(clean xcodebuild -version | tr '\n' ' ')" || fail "no Xcode is selected"
[[ "$xcode" =~ ^"Xcode "([0-9.]+)" Build version "([0-9A-Za-z]+)" "$ ]] || fail "this is no Xcode to use: $xcode"
version="${BASH_REMATCH[1]}"
why="$(.github/scripts/stable-xcode.sh "${DEVELOPER_DIR%/Contents/Developer}" "$version" "${BASH_REMATCH[2]}")" || fail "Build uses a stable Xcode 27.1 or later. $why"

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
    local scope count
    scope="$(clean .github/scripts/pr-scope.sh HEAD^1 HEAD)"
    [[ "$scope" == app || "$scope" == full ]] || fail "pull request $number needs no Mac"
    echo "==> Archiving $commit"
    clean .github/scripts/archive.sh 1 || fail "the archive failed"
    clean Scripts/sync-string-catalogs.py --check || fail "the string catalogs don't match the source"
    passed="Archive and string catalogs passed"
    if [[ "$scope" == full ]]; then
        echo "==> Testing the packages"
        clean Scripts/test.sh 2>&1 | tee "$work/tests.log" || fail "the package tests failed"
        count="$(sed -nE 's/^.*Test run with ([0-9]+) tests? .*passed after.*$/\1/p' "$work/tests.log" | awk '{ sum += $1 } END { print sum + 0 }')"
        (( count > 0 )) || fail "the package tests don't say how many passed"
        passed="Archive, string catalogs and $count package tests passed"
    fi
    context="Archive (local)"
}

if [[ -n "$number" ]]; then test_archive; else test_iphone; fi

[[ "$(git -C "$work/source" rev-parse HEAD)" == "$commit" ]] || fail "the checkout moved while it was tested"
# By the repository's own .gitignore alone.
changes="$(git -C "$work/source" -c core.excludesFile=/dev/null status --porcelain --untracked-files=all)" || fail "the checkout can't be compared with the commit"
[[ -z "$changes" ]] || fail "the checkout changed while it was tested"
if [[ -n "$number" ]]; then check_needed; fi
gh api "$api/statuses/$commit" -f state=success -f context="$context" \
    -f description="$passed, with Xcode $version." --silent
echo "==> Recorded on $commit"

if [[ -z "$number" ]]; then
    echo "If its Build has already looked for this and isn't restarted, re-run the job Accept the iPhone UI tests there."
    exit 0
fi
# A re-run cancels a newer Build of the pull request, so only the newest is touched.
read -r current attempt status <<<"$(newest)"
[[ -n "$current" ]] || fail "GitHub does not say how Build is doing. If its job test failed, re-run that by hand"
if [[ "$current" != "$run" ]]; then
    echo "The pull request has a newer Build, which this pass does not cover."
elif [[ "$status" != completed ]]; then
    echo "Build is still running. If GitHub finds no Mac for the archive, its job test looks for this pass."
else
    gate="$(gh api "$api/actions/runs/$run/attempts/$attempt/jobs?per_page=100" \
        | jq -r '.jobs[] | select(.name == "test" and .conclusion == "failure") | .id')"
    if [[ -n "$gate" ]]; then
        gh run rerun --job "$gate" -R "$repository"
        echo "Started only the job test again."
    else
        echo "Build's job test did not fail, so nothing was started again."
    fi
fi
