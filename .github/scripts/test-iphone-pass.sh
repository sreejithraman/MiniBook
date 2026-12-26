#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks what Scripts/record-iphone-pass.sh tests and records, with stand-ins for Xcode and GitHub.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A repository with these scripts. The stand-ins can't see this shell's variables: they get their
# answers from files beside them, and note what they were asked.
repository="$work/repository"
mkdir -p "$repository/Scripts" "$repository/.github" "$work/bin"
cp Scripts/record-iphone-pass.sh Scripts/redact.sh "$repository/Scripts/"
cp -R .github/scripts "$repository/.github/"
printf 'DerivedData/\n' > "$repository/.gitignore"
echo tested > "$repository/source"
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
    *) echo "unexpected: gh $*" >&2; exit 1 ;;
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
    -version) printf 'Xcode 27.3\nBuild version 27C47\n' ;;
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
    rm -f "$work/bin/"{recorded,tested}
    Scripts/record-iphone-pass.sh "${@:2}" > "$work/log" 2>&1 || actual="$(tail -1 "$work/log")"
    echo "Expected $1: $actual"
    [[ "$actual" == *"$1"* ]] || { cat "$work/log"; exit 1; }
    # What failed can still be looked at.
    if [[ "$actual" == *"not every test passed"* ]]; then
        local kept
        kept="$(sed -n 's/^The result is in //p' "$work/log")"
        rmdir "$kept" "$(dirname "$kept")" || { echo "The failed result was not kept." >&2; exit 1; }
    fi
    [[ "$([[ -f "$work/bin/recorded" ]] && echo yes || echo no)" == "$([[ "$1" == recorded ]] && echo yes || echo no)" ]] \
        || { echo "What was recorded doesn't match." >&2; exit 1; }
}
ready() { echo 42 > "$work/bin/user"; echo 1 > "$work/bin/heads"; echo 0 > "$work/bin/ends"; rm -f "$work/bin/"{edit,break,move}; summary 4 0 0; }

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
echo "Local pass checks passed."
