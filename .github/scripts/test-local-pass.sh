#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks what Scripts/record-local-pass.sh tests and records, with stand-ins for Xcode and GitHub.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A repository with these scripts. The stand-ins can't see this shell's variables: they get their
# answers from files beside them, and note what they were asked.
repository="$work/repository"
mkdir -p "$repository/Scripts" "$repository/.github" "$work/bin"
cp Scripts/record-local-pass.sh Scripts/clean-checkout.sh Scripts/redact.sh Scripts/test.sh "$repository/Scripts/"
cp -R .github/scripts "$repository/.github/"
printf 'DerivedData/\n*.xcarchive/\n' > "$repository/.gitignore"
echo tested > "$repository/source"
printf '#!/bin/bash\nexec catalogs "$@"\n' > "$repository/Scripts/sync-string-catalogs.py"
chmod +x "$repository/Scripts/sync-string-catalogs.py"
cd "$repository"
git init -q
git config user.name test
git config user.email test@example.com
git remote add origin https://github.com/example/app.git
git add -A
git commit -qm tested
commit="$(git rev-parse HEAD)"

cat > "$work/bin/gh" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
case "$*" in
    "api repos/example/app --jq .owner.id") echo 42 ;;
    "api user --jq .id") cat "$here/user" ;;
    "api repos/example/app/commits/"*"/branches-where-head --jq length") cat "$here/heads" ;;
    "api repos/example/app/statuses/"*) printf '%s\n' "$@" > "$here/recorded" ;;
    "api repos/example/app/pulls/5") cat "$here/pull" ;;
    "api repos/example/app/pulls/5 --jq .head.sha")
        if [[ -f "$here/pushed" ]]; then cat "$here/pushed"; else jq -r .head.sha "$here/pull"; fi ;;
    "api repos/example/app/actions/workflows/build.yml/runs?event=pull_request&head_sha="*"&per_page=50")
        [[ ! -f "$here/recorded" || ! -f "$here/later" ]] || { cat "$here/later"; exit; }
        cat "$here/runs" ;;
    "api --paginate repos/example/app/actions/runs/7/jobs?filter=all&per_page=100") cat "$here/jobs" ;;
    "api --paginate repos/example/app/actions/runs/9/jobs?filter=all&per_page=100") cat "$here/newer" ;;
    "api repos/example/app/actions/runs/9/attempts/2/jobs?per_page=100") cat "$here/newer" ;;
    "api repos/example/app/check-runs/20/annotations") cat "$here/newnotes" ;;
    "api repos/example/app/actions/runs/7/attempts/2/jobs?per_page=100")
        # A push while the recorder reads this.
        if [[ -f "$here/pushing" ]]; then mv "$here/pushing" "$here/pushed"; fi
        cat "$here/jobs" ;;
    "api repos/example/app/actions/workflows/build.yml/runs?event=pull_request&head_sha="*"&per_page=100") cat "$here/builds" ;;
    "api --paginate repos/example/app/actions/runs/6/jobs?filter=all&per_page=100") cat "$here/earlier" ;;
    "api repos/example/app/check-runs/11/annotations") echo '[]' ;;
    "api repos/example/app/check-runs/10/annotations") cat "$here/notes" ;;
    "api repos/example/app/git/ref/heads/main --jq .object.sha") cat "$here/tip" ;;
    "run rerun --job "*" -R example/app") echo "$4" > "$here/rerun" ;;
    *) echo "unexpected: gh $*" >&2; exit 1 ;;
esac
FAKE
cat > "$work/bin/catalogs" <<'FAKE'
#!/bin/bash
if [[ "$*" != --check || -f "$(dirname "$0")/stale" ]]; then exit 1; fi
FAKE
cat > "$work/bin/swift" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
touch "$here/tested"
env > "$here/environment"
if [[ -f "$here/edit" ]]; then echo changed > source; fi
cat "$here/packages"
exit "$(cat "$here/ends")"
FAKE
printf '#!/bin/bash\necho 4\n' > "$work/bin/sysctl"
cat > "$work/bin/plutil" <<'FAKE'
#!/bin/bash
case "$2" in
    *.CFBundleShortVersionString) echo 1.2 ;;
    *.CFBundleVersion) echo 1 ;;
    *.CFBundleIdentifier) cat "$(dirname "$0")/bundle" ;;
esac
FAKE
cat > "$work/bin/xcodegen" <<'FAKE'
#!/bin/bash
cat source > "$(dirname "$0")/built"
FAKE
cat > "$work/bin/xcodebuild" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
case "$1" in
    archive)
        touch "$here/archived"; mkdir -p build/MiniBook.xcarchive; touch build/MiniBook.xcarchive/App
        if [[ -f "$here/taken" ]]; then cp "$here/taken" "$here/jobs"; fi
        if [[ -f "$here/litter" ]]; then mkdir new; touch "new/$(cat "$here/litter")"; fi; exit "$(cat "$here/archives")" ;;
    -version) cat "$here/version" ;;
    build-for-testing)
        [[ " $* " == *" ARCHS=arm64 "* ]] || { echo "It built the packages for Intel too." >&2; exit 1; }
        mkdir -p DerivedData/Build/Products; touch DerivedData/Build/Products/App.xctestrun ;;
    test-without-building)
        printf '%s\n' "$@" > "$here/tested"
        env > "$here/environment"
        while [[ "$1" != -resultBundlePath ]]; do shift; done
        mkdir -p "$2"
        if [[ -f "$here/edit" ]]; then echo changed > source; fi
        if [[ -f "$here/break" ]]; then echo broken > .git/index; fi
        if [[ -f "$here/move" ]]; then git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m moved; fi
        exit "$(cat "$here/ends")" ;;
esac
FAKE
mkdir -p "$work/Xcode.app" "$work/Xcode-beta.app"
ln -s "$work/Xcode_27.4_Release_Candidate.app" "$work/Xcode_27.4.app"
mkdir "$work/Xcode_27.4_Release_Candidate.app"
printf '#!/bin/bash\necho "$(cat "$(dirname "$0")/selected")/Contents/Developer"\n' > "$work/bin/xcode-select"
cat > "$work/bin/xcrun" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
case "$*" in
    "simctl list devices available --json")
        echo '{"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-0": [{"name": "iPhone 17", "udid": "NEWEST"}]}}' ;;
    "xcresulttool get test-results summary --path "*) cat "$here/summary" ;;
    *) echo "unexpected: xcrun $*" >&2; exit 1 ;;
esac
FAKE
chmod +x "$work/bin/"*
export PATH="$work/bin:$PATH"
unset GITHUB_REPOSITORY

summary() { jq -nc --argjson passed "$1" --argjson failed "$2" --argjson skipped "$3" --arg model "${4:-iPhone 17}" \
    '{passedTests: $passed, failedTests: $failed, skippedTests: $skipped, totalTestCount: ($passed + $failed + $skipped),
      testFailures: [], devicesAndConfigurations: [{device: {modelName: $model, osVersion: "27.0"}}]}' > "$work/bin/summary"; }
fail() { echo "$*" >&2; exit 1; }
# record <expected: recorded, or why not> [argument…]
record() {
    local actual=recorded
    rm -f "$work/bin/"{recorded,tested,archived,rerun}
    Scripts/record-local-pass.sh "${@:2}" > "$work/log" 2>&1 || actual="$(tail -1 "$work/log")"
    echo "Expected $1: $actual"
    [[ "$actual" == "$1" || ( "$1" != recorded && "$actual" == *"$1"* ) ]] || { cat "$work/log"; exit 1; }
    # What failed can still be looked at.
    if [[ "$actual" == *"not every test passed"* ]]; then
        local kept
        kept="$(sed -n 's/^The result is in //p' "$work/log")"
        rmdir "$kept" "$(dirname "$kept")" || { echo "The failed result was not kept." >&2; exit 1; }
    fi
    [[ "$([[ -f "$work/bin/recorded" ]] && echo yes || echo no)" == "$([[ "$1" == recorded ]] && echo yes || echo no)" ]] \
        || { echo "What was recorded doesn't match." >&2; exit 1; }
}
xcode() { echo "$work/$1" > "$work/bin/selected"; printf 'Xcode %s\nBuild version %s\n' "$2" "$3" > "$work/bin/version"; }
ready() { echo 42 > "$work/bin/user"; echo 1 > "$work/bin/heads"; echo 0 > "$work/bin/ends"; rm -f "$work/bin/"{edit,break,move}; summary 4 0 0; xcode Xcode.app 27.3 27C47; }

ready
# This checkout's own changes are not what is tested, and its variables reach neither build nor tests.
echo unsaved > source
TEST_RUNNER_MINIBOOK=1 XCODE_XCCONFIG_FILE=/dev/null record recorded
[[ "$(cat "$work/bin/built")" == tested ]] || fail "It built this checkout's own changes."
if grep -E '^(TEST_RUNNER_|XCODE_XCCONFIG_FILE)' "$work/bin/environment"; then fail "This shell's settings reached the tests."; fi
grep -qxF "repos/example/app/statuses/$commit" "$work/bin/recorded"
grep -qxF "state=success" "$work/bin/recorded"
grep -qxF "context=iPhone UI tests (local)" "$work/bin/recorded"
grep -qxF "description=4 passed on iPhone 17, iOS 27.0, with Xcode 27.3." "$work/bin/recorded"
grep -qxF "platform=iOS Simulator,id=NEWEST" "$work/bin/tested"
[[ "$(grep -c '^-only-testing:MiniBookUITests/' "$work/bin/tested")" == 4 ]] || fail "It didn't ask for four tests."
record recorded --phone LEASED --set /devices "$commit"
grep -qxF "platform=iOS Simulator,id=LEASED" "$work/bin/tested"
grep -qxF -- "-DVTSimulatorSetLocation=/devices" "$work/bin/tested"

# The Xcodes Build would not use, refused before the work.
unusable() {
    xcode "$1" "$2" "$3"
    record "$4" "${@:5}"
    [[ ! -f "$work/bin/tested" && ! -f "$work/bin/archived" ]] || fail "Refused too late."
}
unusable Xcode-beta.app 27.4 27D5010a "beta or release candidate"; ready
unusable Xcode.app 27.4 27D5010a "beta or release candidate"; ready
unusable Xcode_27.4.app 27.4 27D50 "beta or release candidate"; ready
unusable Xcode.app 27.0 27A100 "not 27.1 or a later 27"; ready
unusable Xcode.app 26.4 26E100 "not 27.1 or a later 27"; ready
xcode Xcode.app 27.10.1 27K1; record recorded; ready

echo 65 > "$work/bin/ends"; record "ended with status 65"; ready
summary 3 1 0; record "3 passed, 1 failed"; ready
summary 3 0 1; record "1 skipped"; ready
summary 3 0 0; record "3 passed"; ready
summary 0 0 0; record "0 passed"; ready
summary 4 0 0 "iPad mini"; record "not on one iPhone 17"; ready
touch "$work/bin/edit"; record "the checkout changed"; ready
touch "$work/bin/break"; record "can't be compared"; ready
touch "$work/bin/move"; record "the checkout moved"; ready
echo 41 > "$work/bin/user"; record "only the owner"; ready
[[ ! -f "$work/bin/tested" ]] || fail "Refused too late."
# A fork's commit, which GitHub shows here too. Its code must not run.
echo 0 > "$work/bin/heads"; record "does not head a branch"; ready
[[ ! -f "$work/bin/tested" ]] || fail "Refused too late."
record "no such commit" 0123456789

# Pull request 5, whose merge into main GitHub made as a commit on no branch. GitHub is a folder here.
github="$work/github"
git clone -q --bare . "$github"
git -C "$github" config uploadpack.allowAnySHA1InWant true
git config "url.$github.insteadOf" https://github.com/example/app.git
export GITHUB_REPOSITORY=example/app
git checkout -q -- source
main="$(git rev-parse HEAD)"
# change <file>: a commit on main that changes it
change() { git checkout -q --detach "$main"; mkdir -p "$(dirname "$1")"; echo changed > "$1"; git add "$1"; git commit -qm change; git rev-parse HEAD; }
# merge <first parent> <second parent> [tree]
merge() { git commit-tree -p "$1" -p "$2" -m merge "${3:-$(git merge-tree --write-tree "$1" "$2")}"; }
topic="$(change Packages/a.swift)" app="$(change App/a.swift)" docs="$(change README.md)" base="$(change base.txt)"
git checkout -q --detach "$main"

job() { jq -nc --argjson id "$1" --arg name "$2" --arg conclusion "$3" --arg runner "${4:-}" '{$id, $name, $conclusion, runner_name: $runner,
    run_id: 7, run_attempt: 2, status: "completed", steps: []}'; }
lost() { { job 10 checks success r; job 11 checks success r; job 12 archive cancelled; job 13 "test" "${1:-failure}" r; } | jq -sc '{total_count: length, jobs: .}'; }
builds() { jq -nc --argjson id "$1" --arg status "$2" --argjson number "${3:-5}" \
    '{workflow_runs: [{id: 3, run_attempt: 1, status: "completed", pull_requests: [{number: 5}]},
                      {$id, run_attempt: 2, $status, pull_requests: [{$number}]}]}'; }
# archived <conclusion> <runner>: what the archive job did in an earlier Build of the same head
archived() { jq -nc --arg conclusion "$1" --arg runner "$2" '{total_count: 1, jobs: [{run_id: 6, run_attempt: 1, name: "archive", status: "completed",
    $conclusion, runner_name: $runner, steps: []}]}' > "$work/bin/earlier"; }
# pull <head> [merge]: what GitHub says of the pull request and its Build
pull() {
    ready
    rm -f "$work/bin/"{stale,later,taken,litter,pushed,pushing}
    echo '{"total_count": 2, "workflow_runs": [{"id": 7}, {"id": 6}]}' > "$work/bin/builds"
    archived cancelled ""
    merged="${2:-$(merge "$main" "$1")}"
    git push -q "$github" "$merged:refs/heads/scratch" "$1:refs/heads/topic" "$base:refs/heads/main" --force
    git -C "$github" update-ref -d refs/heads/scratch
    jq -nc --arg sha "$1" '{state: "open", draft: false, head: {$sha, repo: {full_name: "example/app"}}, base: {ref: "main"}}' > "$work/bin/pull"
    jq -nc --arg sha "$merged" '[{title: "Something else", message: "no"}, {title: "Proposed merge (ready)", message: $sha}]' > "$work/bin/notes"
    echo "$base" > "$work/bin/tip"
    builds 7 completed > "$work/bin/runs"
    lost > "$work/bin/jobs"
    echo 0 > "$work/bin/archives"
    echo world.sree.minibook > "$work/bin/bundle"
    printf 'Test Suite passed\n✔ Test run with 1200 tests in 90 suites passed after 60.1 seconds.\n' > "$work/bin/packages"
}
edit() { jq -c "$2" "$work/bin/$1" > "$work/edited"; mv "$work/edited" "$work/bin/$1"; }
# Refused before any of the pull request's code ran.
early() { record "$1" --pull-request 5; [[ ! -f "$work/bin/archived" ]] || fail "Refused too late."; }
again() { [[ "$(cat "$work/bin/rerun" 2>/dev/null)" == "$1" ]] || fail "It started '$(cat "$work/bin/rerun" 2>/dev/null)' again, not '$1'."; }

pull "$topic"
TEST_RUNNER_MINIBOOK=1 MINIBOOK_TEST_HOST=host record recorded --pull-request 5
grep -qxF "repos/example/app/statuses/$merged" "$work/bin/recorded"
grep -qxF "context=Archive (local)" "$work/bin/recorded"
grep -qxF "description=Archive, string catalogs and 1200 package tests passed, with Xcode 27.3." "$work/bin/recorded"
if grep -E '^(TEST_RUNNER_|MINIBOOK_)' "$work/bin/environment"; then fail "This shell's settings reached the tests."; fi
again 13
pull "$app"; record recorded --pull-request 5
grep -qxF "description=Archive and string catalogs passed, with Xcode 27.3." "$work/bin/recorded"
[[ ! -f "$work/bin/tested" ]] || fail "A change to the app alone needs no package tests."
pull "$docs"; early "needs no Mac"
# Main has moved on since the Build began: what that Build tests is still what counts.
pull "$topic" "$(merge "$base" "$topic")"; record recorded --pull-request 5

# The job test is started again only where it failed, in the newest Build.
pull "$topic"; builds 7 in_progress > "$work/bin/runs"
edit jobs '.jobs |= (map(select(.name != "test") | if .name == "archive" then .status = "queued" | .conclusion = null else . end)) | .total_count = 3'
record recorded --pull-request 5; again ""
pull "$topic"; lost success > "$work/bin/jobs"; record recorded --pull-request 5; again ""
pull "$topic"; builds 9 queued > "$work/bin/later"; echo '{"total_count": 0, "jobs": []}' > "$work/bin/newer"; record recorded --pull-request 5; again ""
# A draft's Build skipped the archive. Its test must not run again, only the Build of the ready pull request.
draft() { pull "$topic"; edit pull '.draft = true'; edit notes 'map(.title |= sub("ready"; "draft"))'; edit jobs '(.jobs[] | select(.name == "archive")).conclusion = "skipped"'; }
said() { grep -qF "$1" "$work/log" || { cat "$work/log"; fail "It didn't say: $1"; }; }
draft; record recorded --pull-request 5; again ""; said "Once the pull request is ready"
grep -qxF "repos/example/app/statuses/$merged" "$work/bin/recorded"
# Marked ready meanwhile, and that Build has failed for want of a Mac.
newer() { draft; builds 9 completed > "$work/bin/later"; jq -c 'map(.title |= sub("draft"; "ready"))' "$work/bin/notes" > "$work/bin/newnotes"
    { job 20 checks success r; job 21 archive "$1"; job 22 "test" "$2" r; } | jq -sc '{total_count: length, jobs: .}' > "$work/bin/newer"; }
newer cancelled failure; record recorded --pull-request 5; again 22
newer cancelled success; record recorded --pull-request 5; again ""
newer cancelled failure; echo '[{"title": "Proposed merge (ready)", "message": "other"}]' > "$work/bin/newnotes"
record recorded --pull-request 5; again ""; said "which this pass does not cover"
# A ready Build that skipped the archive for a pass that no longer counted. The new one does.
newer skipped failure; record recorded --pull-request 5; again 22
# It has not said yet what it tests.
newer cancelled failure; builds 9 queued > "$work/bin/later"; echo '[]' > "$work/bin/newnotes"
record recorded --pull-request 5; again ""; said "Build is still running"
# Its test may have failed, but GitHub can't start it again yet.
newer cancelled failure; builds 9 in_progress > "$work/bin/later"
record recorded --pull-request 5; again ""; said "If its job test fails, re-run that job"
# unsure: the pass is recorded, but nothing is started again.
unsure() {
    rm -f "$work/bin/"{recorded,rerun}
    if Scripts/record-local-pass.sh --pull-request 5 > "$work/log" 2>&1; then fail "It should have asked for help."; fi
    said "re-run that by hand"; again ""; [[ -f "$work/bin/recorded" ]] || fail "It should have recorded the pass."
}
newer cancelled failure; edit newer '.total_count += 1'; unsure
# A Build from before drafts were told apart.
pull "$topic"; edit notes 'map(.title |= sub(" .ready.$"; ""))'; unsure
# A commit pushed meanwhile has a Build that must not be cancelled.
pull "$topic"; echo "$app" > "$work/bin/pushed"; record recorded --pull-request 5; again ""; said "a newer commit"
pull "$topic"; echo "$app" > "$work/bin/pushing"; unsure
pull "$topic"; builds 9 completed 6 > "$work/bin/runs"; edit runs '.workflow_runs[0].id = 7 | .workflow_runs[0].run_attempt = 2'
record recorded --pull-request 5; again 13

pull "$topic"; unusable Xcode.app 27.4 27D5010a "beta or release candidate" --pull-request 5
# A new file counts whatever the owner's own Git settings ignore, or don't show.
pull "$topic"; echo notes.owner > "$work/bin/litter"; echo '*.owner' > "$work/ignored"
printf '[core]\n\texcludesFile = %s\n[status]\n\tshowUntrackedFiles = no\n' "$work/ignored" > "$work/gitconfig"
GIT_CONFIG_GLOBAL="$work/gitconfig" record "the checkout changed" --pull-request 5
# GitHub's own failure came while this Mac worked.
pull "$topic"; jq -c '(.jobs[] | select(.name == "archive")) |= (.runner_name = "r" | .conclusion = "failure")' "$work/bin/jobs" > "$work/bin/taken"
record "a Mac in Build 7 and did not pass" --pull-request 5
[[ -f "$work/bin/tested" ]] || fail "It should have looked again after the tests."
pull "$topic"; echo 65 > "$work/bin/archives"; record "the archive failed" --pull-request 5
pull "$topic"; echo com.example > "$work/bin/bundle"; record "the archive failed" --pull-request 5
pull "$topic"; touch "$work/bin/stale"; record "string catalogs don't match" --pull-request 5
pull "$topic"; echo 1 > "$work/bin/ends"; record "the package tests failed" --pull-request 5
pull "$topic"; echo "Build complete!" > "$work/bin/packages"; record "don't say how many passed" --pull-request 5
pull "$topic"; touch "$work/bin/edit"; record "the checkout changed" --pull-request 5

pull "$topic"; echo 41 > "$work/bin/user"; early "only the owner"
pull "$topic"; edit pull '.head.repo.full_name = "other/app"'; early "from a fork"
pull "$topic"; edit pull '.head.repo = null'; early "from a fork"
pull "$topic"; edit pull '.state = "closed"'; early "is not open"
pull "$topic"; echo '{"workflow_runs": []}' > "$work/bin/runs"; early "has no Build"
pull "$topic"; edit jobs '(.jobs[] | select(.name == "archive")) |= (.runner_name = "r" | .conclusion = "failure")'; early "a Mac in Build 7 and did not pass"
pull "$topic"; edit jobs '(.jobs[] | select(.name == "archive")) |= (.runner_name = "r" | .status = "in_progress" | .conclusion = null)'; early "still running in Build 7"
pull "$topic"; archived failure r; early "a Mac in Build 6 and did not pass"
pull "$topic"; archived success r; record recorded --pull-request 5
pull "$topic"; echo '{"total_count": 2, "workflow_runs": [{"id": 7}]}' > "$work/bin/builds"; early "could not list the Builds"
pull "$topic"; echo '[]' > "$work/bin/notes"; early "doesn't say what it tests"
# Commits that only look like the merge, such as one from a fork.
pull "$topic" "$topic"; early "does not merge the head"
pull "$topic" "$(merge "$main" "$app")"; early "does not merge the head"
pull "$topic" "$(merge "$main" "$topic" "$(git rev-parse "$app^{tree}")")"; early "holds more than the merge"
pull "$topic" "$(merge "$app" "$topic")"; early "does not merge into main"
pull "$topic"; record "takes no simulator and no commit" --pull-request 5 "$topic"
record "needs a number" --pull-request 5/../6
echo "Local pass checks passed."
