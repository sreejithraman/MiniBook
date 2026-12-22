#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Runs Build's iPhone UI tests on this Mac, from a clean checkout of one commit, and records on GitHub
# that they passed. Build then lets that source go to TestFlight if GitHub never gives its own iPhone
# job a Mac. Records nothing unless every test passes. Needs gh signed in as the repository's owner.
#
#   Scripts/record-iphone-pass.sh [--phone <udid> [--set <device set>]] [<commit>]
#
# <commit> is HEAD unless given, and must be on GitHub. --phone names an iPhone 17 simulator to use, in
# another device set with --set; otherwise it is the newest one here, as on GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "error: $*" >&2; exit 1; }

phone="" devices="" commit=HEAD
while [[ $# -gt 0 ]]; do
    case "$1" in
        --phone) phone="${2:?--phone needs a simulator}"; shift 2 ;;
        --set) devices="${2:?--set needs a folder}"; shift 2 ;;
        -*) fail "unknown argument $1" ;;
        *) commit="$1"; shift ;;
    esac
done
commit="$(git rev-parse --verify --quiet "$commit^{commit}")" || fail "there is no such commit here"
tree="$(git rev-parse "$commit^{tree}")"
repository="${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')}"

# Before ten minutes of tests, not after.
owner="$(gh api "repos/$repository" --jq .owner.id)" || fail "GitHub does not show $repository"
[[ "$(gh api user --jq .id)" == "$owner" ]] || fail "only the owner of $repository can record a pass that counts"
[[ "$(gh api "repos/$repository/git/commits/$commit" --jq .tree.sha)" == "$tree" ]] || fail "$commit is not on GitHub"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone --quiet --shared --no-checkout . "$work/source"
git -C "$work/source" checkout --quiet --detach "$commit"
# Without this shell's settings: some change what is built, or reach the tests.
clean() { (cd "$work/source" && env -i HOME="$HOME" USER="$USER" PATH="$PATH" TMPDIR="$work" ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} "$@"); }

echo "==> Building the iPhone UI tests of $commit"
clean .github/scripts/iphone-tests.sh build
if [[ -z "$phone" ]]; then
    phone="$(xcrun simctl list devices available --json | jq -erf .github/scripts/iphone.jq)"
fi
echo "==> Testing"
ended=0
clean .github/scripts/iphone-tests.sh test "$phone" "$work/result.xcresult" ${devices:+"$devices"} || ended=$?
counts="$(clean .github/scripts/iphone-tests.sh verify "$work/result.xcresult")" || fail "not every test passed: ${counts:-no result}"
(( ended == 0 )) || fail "the test run ended with status $ended"
echo "$counts"
device="$(xcrun xcresulttool get test-results summary --path "$work/result.xcresult" \
    | jq -er '[.devicesAndConfigurations[].device | "\(.modelName), iOS \(.osVersion)"] | join("; ")')"
[[ "$device" =~ ^"iPhone 17, iOS "[0-9.]+$ ]] || fail "the tests ran on $device, not on one iPhone 17"
[[ "$(git -C "$work/source" rev-parse 'HEAD^{tree}')" == "$tree" && -z "$(git -C "$work/source" status --porcelain)" ]] \
    || fail "the checkout changed while it was tested"

passed="$(sed -E 's/^[^0-9]*([0-9]+) passed.*/\1/' <<<"$counts")"
gh api "repos/$repository/statuses/$commit" -f state=success -f context="iPhone UI tests (local)" \
    -f description="$passed passed on $device, with $(clean xcodebuild -version | sed -n 1p)." --silent
echo "==> Recorded on $commit"

# A Build that is still going reads it when its iPhone job ends. One that has given up needs a start.
gh api "repos/$repository/actions/workflows/build.yml/runs?branch=main&head_sha=$commit&per_page=1" \
    --jq '.workflow_runs[0] | select(.status == "completed" and .conclusion == "failure") | .id' | while read -r run; do
    gate="$(gh api "repos/$repository/actions/runs/$run/jobs?per_page=100" \
        --jq '.jobs[] | select(.name == "Accept the iPhone UI tests" and .conclusion == "failure") | .id')"
    if [[ -n "$gate" ]]; then
        echo "Its Build has ended. To go on from here, without waiting for a Mac to run these tests again:"
        echo "    gh run rerun --job $gate --repo $repository"
    fi
done
