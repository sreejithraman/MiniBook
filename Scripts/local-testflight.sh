#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Signs the build of a Build run on main that GitHub gave no Mac to upload.
#
#   Scripts/local-testflight.sh [--upload <build number>] <run id>
#
# Without --upload it only prepares and checks the build. With it, the number can never be used again,
# even if the upload fails.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "error: $*" >&2; exit 1; }
usage() { sed -n '/^#   Scripts\//s/^# //p' "$0" >&2; exit 2; }

upload="" run=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --upload) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage; upload="$2"; shift 2 ;;
        *) [[ -z "$run" && "$1" =~ ^[1-9][0-9]*$ ]] || usage; run="$1"; shift ;;
    esac
done
[[ -n "$run" ]] || usage
# shellcheck source=Scripts/clean-checkout.sh
source Scripts/clean-checkout.sh
scripts=.github/scripts
require_owner
export GITHUB_REPOSITORY="$repository" GITHUB_REPOSITORY_OWNER_ID="$owner"

# The run has ended, no attempt of it started an upload, and no newer Build of main could deliver first.
check_unused() {
    local why newest
    record="$(gh api "$api/actions/runs/$run")" || fail "GitHub does not show run $run"
    [[ "$(jq -r .status <<<"$record")" == completed ]] || fail "run $run has not ended. Cancel it first"
    attempt="$(jq -r .run_attempt <<<"$record")"
    [[ "$attempt" =~ ^[1-9][0-9]*$ ]] || fail "run $run can't be read"
    why="$("$scripts/upload-unused.sh" "$run" "$attempt")" || fail "${why:-the attempts of run $run could not be checked}"
    newest="$(gh api "$api/actions/workflows/build.yml/runs?branch=main&per_page=100" \
        | jq -e '[.workflow_runs[] | select(.event != "pull_request") | .run_number] | max')" || fail "GitHub can't say which Build of main is the newest"
    [[ "$newest" == "$(jq -r .run_number <<<"$record")" ]] || fail "run $run is not the newest Build of main. Nothing was uploaded"
}

# What Build's upload job requires, except that a dispatched run need not have asked to send its build.
# Sets reuse if GitHub made the archive.
check_run() {
    local main jobs all why used uploaded
    check_unused
    jq -e --arg repository "$repository" '.path == ".github/workflows/build.yml" and .head_branch == "main"
        and .head_repository.full_name == $repository and (.event == "push" or .event == "workflow_dispatch")' <<<"$record" >/dev/null \
        || fail "run $run is not a Build of main"
    commit="$(jq -r .head_sha <<<"$record")" number="$(jq -r .run_number <<<"$record")"
    [[ "$commit" =~ ^[0-9a-f]{40}$ && "$number" =~ ^[1-9][0-9]*$ ]] || fail "run $run can't be read"
    build=$((number + 3))
    [[ -z "$upload" || "$upload" == "$build" ]] || fail "run $run is build $build, not $upload"
    main="$(gh api "$api/git/ref/heads/main" --jq .object.sha)" || fail "GitHub does not show main"
    [[ "$commit" == "$main" ]] || fail "main has moved past run $run"
    used="$("$scripts/local-upload.sh" "$commit" "$number")" || fail "GitHub can't say whether build $build was used"
    [[ -z "$used" ]] || fail "build $build was already used by a local upload"
    uploaded="$(asc builds list --app world.sree.minibook --build-number "$build" --processing-state all --output json </dev/null \
        | jq -e '.data | arrays | length')" || fail "asc can't say whether Apple has build $build. Check that it is signed in"
    (( uploaded == 0 )) || fail "Apple already has build $build"

    jobs="$(gh api "$api/actions/runs/$run/attempts/$attempt/jobs?per_page=100")" || fail "the jobs of run $run can't be read"
    all="$(gh api --paginate "$api/actions/runs/$run/jobs?filter=all&per_page=100" | jq -s '[.[].jobs[]]')" || fail "the jobs of run $run can't be read"
    result() { jq -r --arg name "$1" '[.jobs[] | select(.name == $name) | .conclusion] | if length == 1 then .[0] else "unknown" end' <<<"$jobs"; }
    [[ "$(result checks)" == success ]] || fail "checks did not pass on GitHub"
    if [[ "$(result archive)" == success ]]; then
        [[ "$(result test)" == success ]] || fail "test did not pass on GitHub"
    else
        why="$("$scripts/failed-before.sh" archive "$commit" "" "$run/$attempt")" || fail "the archive or its tests did not pass on GitHub: $why"
    fi
    reuse="$(jq 'any(.[]; .name == "archive" and .conclusion == "success")' <<<"$all")"
    why="$(RESULT="$(result "iPhone UI tests")" GITHUB_SHA="$commit" GITHUB_RUN_ID="$run" GITHUB_RUN_ATTEMPT="$attempt" \
        GITHUB_STEP_SUMMARY=/dev/null "$scripts/check-local-pass.sh" iphone)" || fail "$(tail -1 <<<"$why" | sed 's/^::error:://')"
}

# GitHub's own archive, if it is the one GitHub recorded.
fetch_archive() {
    local artifact id digest made
    artifact="$(gh api "$api/actions/runs/$run/artifacts?name=MiniBook.xcarchive&per_page=100" \
        | jq -er --arg sha "$commit" '.artifacts | select(length == 1) | .[0] | select(.expired == false and .workflow_run.head_sha == $sha)
            | "\(.id) \(.digest)"')" || fail "GitHub made the archive but no longer has it. Dispatch a new Build"
    read -r id digest <<<"$artifact"
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || fail "GitHub has no SHA-256 for the archive"
    echo "==> Downloading GitHub's archive"
    gh api "$api/actions/artifacts/$id/zip" > "$work/artifact.zip" || fail "the archive can't be downloaded"
    [[ "sha256:$(shasum -a 256 "$work/artifact.zip" | cut -d' ' -f1)" == "$digest" ]] || fail "the archive's SHA-256 differs from GitHub's record"
    ditto -x -k "$work/artifact.zip" "$work/artifact" || fail "the archive can't be unpacked"
    ditto -x -k "$work/artifact/MiniBook.xcarchive.zip" "$work/artifact" || fail "the archive can't be unpacked"
    archive="$work/artifact/MiniBook.xcarchive"
    made="$(plutil -extract DTXcodeBuild raw -o - "$archive/Products/Applications/MiniBook.app/Info.plist")"
    # An archive keeps the app its own Xcode built. A newer stable Xcode can sign it, but not an older one.
    [[ "$(printf '%s\n' "$made" "$xcode" | sort -V | tail -1)" == "$xcode" ]] || fail "GitHub archived with Xcode build $made, which is newer than $xcode here"
    echo "Archived by Xcode build $made, signing with $xcode"
}

sign() { TMPDIR="$work" Scripts/sign-archive.sh "$1" "$archive" --source "$work/source"; }

# The run is still the one that was prepared: only another attempt can add an archive or replace it.
same_run() { [[ "$attempt $reuse" == "$prepared" ]] || fail "run $run was started again. Nothing was uploaded"; }

# Before the long work, and again before the upload.
check_run
prepared="$attempt $reuse"
git fetch --quiet --no-tags --no-write-fetch-head origin "$commit" || fail "$commit can't be fetched"
check_out "$commit"
if [[ "$reuse" == true ]]; then
    fetch_archive
else
    archive_and_test "$build" full
    unchanged "$commit"
    archive="$work/source/build/MiniBook.xcarchive"
fi
property() { plutil -extract "ApplicationProperties.$1" raw -o - "$archive/Info.plist"; }
[[ "$(property CFBundleVersion)" == "$build" ]] || fail "the archive is not build $build"
marketing="$(property CFBundleShortVersionString)"
sign cloud
if [[ -z "$upload" ]]; then
    echo "Build $build is ready. To send it, add --upload $build."
    exit 0
fi

[[ "$(gh api "$api/actions/variables/MINIBOOK_BETA_DELIVERY_ENABLED" --jq .value)" == true ]] || fail "delivery is switched off"
check_run
same_run
mark() { gh api "$api/statuses/$commit" -f state="$1" -f context="TestFlight upload (local)" -f description="Build $build" --jq .id; }
# From here on the number is used. GitHub's upload job looks for this record; an attempt that started before
# it shows here, and so does another copy of this script.
claim="$(mark pending)" || fail "build $build could not be recorded as used. Nothing was uploaded"
[[ "$claim" =~ ^[1-9][0-9]*$ ]] || fail "build $build could not be recorded as used. Nothing was uploaded"
echo "==> Recorded build $build as used"
for wait in 2 5 10 0; do
    first="$("$scripts/local-upload.sh" "$commit" "$number")" || first=""
    if [[ -n "$first" ]]; then break; fi
    sleep "$wait"
done
[[ "$first" == "used $claim" ]] || fail "another upload of build $build was recorded, or this one doesn't show. Nothing was uploaded"
check_unused
same_run

sign cloud-upload || fail "the upload did not finish, but Apple may have build $build. Check App Store Connect. Don't upload this number again"
last="$("$scripts/last-beta.sh" "$number")" || { last=""; echo "warning: could not find the last beta." >&2; }
delivered="gh api $api/statuses/$commit -f state=success -f context='TestFlight upload (local)' -f description='Build $build' --jq .id"
if ! (cd "$work/source" && Scripts/testflight-notes.sh "$marketing" "$build" ${last:+"$last"}); then
    fail "build $build was uploaded, but its notes were not verified. To finish, run this in a checkout of $commit:
Scripts/testflight-notes.sh $marketing $build${last:+ $last} && $delivered"
fi
mark success >/dev/null || fail "build $build and its notes were delivered, but GitHub has no record of the notes. To finish, run:
$delivered"
echo "Delivered build $build."
