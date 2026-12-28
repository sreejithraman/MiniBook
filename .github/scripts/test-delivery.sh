#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Exercise the actual delivery scripts with no network or Apple credentials.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export PATH="$work:$PATH"
export FAKE_STORE="$work/store" EXPECTED_NOTES="$work/notes"
Scripts/changelog.py notes 1.1.0 > "$EXPECTED_NOTES"

# Some Xcode images include device-specific runtimes alongside general releases.
selection="$(jq -erf .github/scripts/iphone.jq <<'RUNTIMES'
{"devices":{
  "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19,1":[{"name":"iPhone 18 Pro","udid":"different-model"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-26-9":[{"name":"iPhone 17","udid":"older"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-27-1-iPhone18,3":[{"name":"iPhone 17","udid":"selected"}],
  "com.apple.CoreSimulator.SimRuntime.watchOS-27-2":[{"name":"Apple Watch","udid":"not-ios"}]
}}
RUNTIMES
)"
[[ "$selection" == selected ]]
if jq -erf .github/scripts/iphone.jq <<<'{"devices": {}}' >/dev/null 2>&1; then
    echo "Expected simulator selection to fail without an iPhone" >&2
    exit 1
fi

cat > "$work/asc" <<'FAKE'
#!/bin/bash
set -euo pipefail
case "$1 $2 $3" in
    "builds wait --app")
        [[ "$*" == "builds wait --app world.sree.minibook --platform IOS --version 1.1.0 --build-number 42 --timeout 30m --fail-on-invalid --output json" ]]
        [[ "$CASE" != timeout ]] || exit 1
        number=42
        state=VALID
        [[ "$CASE" != other ]] || number=43
        [[ "$CASE" != invalid ]] || state=INVALID
        jq -n --arg number "$number" --arg state "$state" \
            '{data:{id:"build-id",attributes:{version:$number,processingState:$state}}}'
        ;;
    "builds test-notes create")
        [[ "$4 $5 $6 $7 $8" == "--build-id build-id --locale en-US --whats-new" ]]
        [[ "$9" == "$(cat "$EXPECTED_NOTES")" ]] || { echo "unexpected notes" >&2; exit 1; }
        printf '%s' "$9" > "$FAKE_STORE"
        ;;
    "builds test-notes list")
        [[ "$*" == "builds test-notes list --build-id build-id --paginate --output json" ]]
        [[ "$CASE" != mismatch ]] || echo "old instructions" > "$FAKE_STORE"
        jq -n --rawfile notes "$FAKE_STORE" '{data:[{attributes:{locale:"en-US",whatsNew:$notes}}]}'
        ;;
    "builds build-beta-detail view")
        [[ "$*" == "builds build-beta-detail view --build-id build-id --output json" ]]
        state=IN_BETA_TESTING
        [[ "$CASE" != compliance ]] || state=MISSING_EXPORT_COMPLIANCE
        jq -n --arg state "$state" '{data:{attributes:{internalBuildState:$state}}}'
        ;;
    "testflight groups list")
        [[ "$*" == "testflight groups list --build-id build-id --internal --output json" ]]
        jq -n --arg test "$CASE" '{complete:true,buildId:"build-id",groups:[
            {type:"internal",name:"MiniBook Internal",hasAccessToAllBuilds:($test != "manual")}
        ]}'
        ;;
    *) exit 1 ;;
esac
FAKE
chmod +x "$work/asc"

reject() {
    if "$@" >"$work/log" 2>&1; then
        echo "Unexpected success in $1" >&2
        exit 1
    fi
}

for CASE in timeout other invalid; do
    export CASE
    reject Scripts/testflight-notes.sh 1.1.0 42
    [[ ! -e "$FAKE_STORE" ]]
done
export CASE=ok
Scripts/testflight-notes.sh 1.1.0 42
Scripts/testflight-notes.sh 1.1.0 42
Scripts/changelog.py notes 1.1.0 HEAD > "$EXPECTED_NOTES"
Scripts/testflight-notes.sh 1.1.0 42 HEAD
Scripts/changelog.py notes 1.1.0 > "$EXPECTED_NOTES"
export CASE=mismatch
reject Scripts/testflight-notes.sh 1.1.0 42
grep -q 'notes differ' "$work/log"
export CASE=compliance
reject Scripts/testflight-notes.sh 1.1.0 42
grep -q 'MISSING_EXPORT_COMPLIANCE' "$work/log"
export CASE=manual
reject Scripts/testflight-notes.sh 1.1.0 42
grep -q 'automatic access' "$work/log"

# The last beta is the newest earlier run of main whose notes reached testers.
cat > "$work/gh" <<'FAKE'
#!/bin/bash
set -euo pipefail
case "$*" in
    *workflows/build.yml/runs*)
        jq -n '{workflow_runs:[
            {id:9, run_number:9, event:"push", head_sha:"later"},
            {id:8, run_number:8, event:"push", head_sha:"this"},
            {id:7, run_number:7, event:"pull_request", head_sha:"fork"},
            {id:6, run_number:6, event:"push", head_sha:"superseded"},
            {id:5, run_number:5, event:"workflow_dispatch", head_sha:"delivered"},
            {id:4, run_number:4, event:"push", head_sha:"older"}]}' ;;
    *runs/6/jobs*)
        [[ "${GH_CASE:-}" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        jq -n '{jobs:[{name:"Verify Apple processing and What to Test", conclusion:"skipped"}]}' ;;
    *runs/[459]/jobs*) jq -n '{jobs:[{name:"Verify Apple processing and What to Test", conclusion:"success"}]}' ;;
    *commits/superseded/statuses*)
        jq -n --arg state "${LOCAL:-pending}" '[{id:1, $state, context:"TestFlight upload (local)", description:"Build 9", creator:{id:42, type:"User"}}]' ;;
    *commits/*/statuses*) echo '[]' ;;
    "api repos/example/app --jq .owner.id") echo 42 ;;
    *) exit 1 ;;
esac
FAKE
chmod +x "$work/gh"
unset GITHUB_REPOSITORY_OWNER_ID
export GITHUB_REPOSITORY=example/app
[[ "$(.github/scripts/last-beta.sh 8)" == delivered ]]
[[ -z "$(.github/scripts/last-beta.sh 4)" ]]
# A build uploaded from elsewhere counts once its notes reached testers.
[[ "$(LOCAL=success .github/scripts/last-beta.sh 8)" == superseded ]]
# An outage must not pass for a skipped job and pick an older beta.
export GH_CASE=outage
reject .github/scripts/last-beta.sh 8
grep -qF 'name: Verify Apple processing and What to Test' .github/workflows/build.yml

# No upload from a branch, a developer's Mac, or an unconfigured environment.
mkdir "$work/MiniBook.xcarchive"
touch "$work/MiniBook.xcarchive/Info.plist"
export GITHUB_REF=refs/heads/example RUNNER_ENVIRONMENT=github-hosted
unset APPLE_API_KEY_ID
reject .github/scripts/upload-ios.sh "$work/MiniBook.xcarchive"
grep -q 'hosted runner on main' "$work/log"
export GITHUB_REF=refs/heads/main RUNNER_ENVIRONMENT=self-hosted
reject .github/scripts/upload-ios.sh "$work/MiniBook.xcarchive"
grep -q 'hosted runner on main' "$work/log"
export RUNNER_ENVIRONMENT=github-hosted
reject .github/scripts/upload-ios.sh "$work/MiniBook.xcarchive"
grep -q 'Missing apple-release secret APPLE_API_KEY_ID' "$work/log"
echo "TestFlight delivery checks passed."
