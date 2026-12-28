#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks what Scripts/local-testflight.sh refuses, records and sends, with stand-ins for Xcode, Apple and
# GitHub, and that sign-archive.sh uploads only when it is told to.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
bin="$work/bin" repository="$work/repository"
mkdir -p "$repository/Scripts" "$repository/.github" "$bin/later" "$bin/claimed" "$work/Xcode.app" "$work/tmp"
cp Scripts/local-testflight.sh Scripts/clean-checkout.sh Scripts/test.sh "$repository/Scripts/"
cp -R .github/scripts "$repository/.github/"
signer="$PWD/Scripts/sign-archive.sh"
printf 'DerivedData/\n*.xcarchive/\n' > "$repository/.gitignore"

# Stand-ins get their answers from files beside them. A switch is on if its file holds something.
cat > "$repository/Scripts/sign-archive.sh" <<'FAKE'
#!/bin/bash
here="$(dirname "$(command -v gh)")"
[[ -f "$2/Info.plist" && "$3" == --source && -f "$4/source" ]] || exit 1
echo "$1" >> "$here/signed"
# What happens on GitHub during the work here.
if [[ "$1" == cloud ]]; then for file in run jobs moved builds; do if [[ -s "$here/later/$file" ]]; then cp "$here/later/$file" "$here/$file"; fi; done; fi
if [[ "$1" == cloud-upload ]]; then
    # The record must be there first.
    jq -e 'any(.[]; .context == "TestFlight upload (local)" and .state == "pending" and .description == "Build 42")' "$here/statuses" >/dev/null || exit 1
    [[ ! -s "$here/uploadfails" ]] || exit 1
fi
FAKE
cat > "$repository/Scripts/testflight-notes.sh" <<'FAKE'
#!/bin/bash
here="$(dirname "$(command -v gh)")"
echo "$*" > "$here/noted"
if [[ -s "$here/notesfail" ]]; then exit 1; fi
FAKE
printf '#!/bin/bash\nexit 0\n' > "$repository/Scripts/sync-string-catalogs.py"
cat > "$bin/gh" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
sha="$(cat "$here/main")"
[[ ! -s "$here/outage" || "$*" != *"$(cat "$here/outage")"* ]] || { echo "HTTP 502" >&2; exit 1; }
case "$*" in
    "api repos/example/app --jq .owner.id") echo 42 ;;
    "api user --jq .id") cat "$here/user" ;;
    "api repos/example/app/actions/runs/7") cat "$here/run" ;;
    "api repos/example/app/actions/runs/7/attempts/"*) attempt="${2#*attempts/}"
        jq --argjson attempt "${attempt%%/*}" 'map(select(.run_attempt == $attempt)) | {total_count: length, jobs: .}' "$here/jobs" ;;
    "api --paginate repos/example/app/actions/runs/7/jobs?filter=all&per_page=100") jq '{total_count: length, jobs: .}' "$here/jobs" ;;
    "api repos/example/app/actions/workflows/build.yml/runs?head_sha="*) echo '{"total_count": 1, "workflow_runs": [{"id": 7}]}' ;;
    "api repos/example/app/actions/workflows/build.yml/runs?branch=main&per_page=100")
        cat "$here/builds" ;;
    "api repos/example/app/actions/runs/5/jobs?per_page=100") echo '{"jobs": [{"name": "Verify Apple processing and What to Test", "conclusion": "success"}]}' ;;
    "api repos/example/app/git/ref/heads/main --jq .object.sha") if [[ -s "$here/moved" ]]; then echo elsewhere; else echo "$sha"; fi ;;
    "api repos/example/app/git/commits/"*) echo '{"tree": {"sha": "tree"}, "parents": []}' ;;
    "api --paginate repos/example/app/commits/$sha/statuses?per_page=100") cat "$here/statuses" ;;
    "api repos/example/app/actions/runs/7/artifacts?name=MiniBook.xcarchive&per_page=100") cat "$here/artifacts" ;;
    "api repos/example/app/actions/artifacts/8/zip") cat "$here/artifact.zip" ;;
    "api repos/example/app/actions/variables/MINIBOOK_BETA_DELIVERY_ENABLED --jq .value") cat "$here/enabled" ;;
    "api repos/example/app/statuses/$sha -f state="*" -f context=TestFlight upload (local) -f description=Build 42 --jq .id")
        if [[ "$4" == state=success && -s "$here/marksfail" ]]; then echo "HTTP 502" >&2; exit 1; fi
        id="$(jq '([.[].id] | max // 100) + 1' "$here/statuses")"
        # Someone else was first.
        if [[ -s "$here/race" ]]; then rival=$((id - 50)); else rival=null; fi
        jq --argjson id "$id" --arg state "${4#state=}" --argjson rival "$rival" '
            def status($id; $state): {$id, $state, context: "TestFlight upload (local)", description: "Build 42", creator: {id: 42, type: "User"}};
            . + [status($id; $state)] + (if $rival then [status($rival; "pending")] else [] end)' "$here/statuses" > "$here/next"
        mv "$here/next" "$here/statuses"
        if [[ -s "$here/restarted" ]]; then jq "$(cat "$here/restarted")" "$here/run" > "$here/next"; mv "$here/next" "$here/run"; fi
        if [[ -s "$here/claimed/builds" ]]; then cp "$here/claimed/builds" "$here/builds"; fi
        echo "$id" ;;
    *) echo "unexpected: gh $*" >&2; exit 1 ;;
esac
FAKE
cat > "$bin/asc" <<'FAKE'
#!/bin/bash
[[ "$*" == "builds list --app world.sree.minibook --build-number 42 --processing-state all --output json" ]] || exit 1
cat "$(dirname "$0")/apple"
FAKE
cat > "$bin/plutil" <<'FAKE'
#!/usr/bin/env python3
import json, plistlib, sys
arguments = [a for i, a in enumerate(sys.argv[1:]) if a != "-o" and sys.argv[i] != "-o"]
with (sys.stdin.buffer if arguments[-1] == "-" else open(arguments[-1], "rb")) as file:
    value = plistlib.loads(file.read())
if arguments[0] == "-extract":
    for key in arguments[1].split("."):
        value = value[key]
    print(value if arguments[2] == "raw" else json.dumps(value))
else:
    print(json.dumps(value))
FAKE
cat > "$bin/ditto" <<'FAKE'
#!/usr/bin/env python3
import shutil, sys, zipfile
if sys.argv[1] == "-x":
    zipfile.ZipFile(sys.argv[3]).extractall(sys.argv[4])
else:
    shutil.copytree(sys.argv[1], sys.argv[2])
FAKE
# make-archive <folder> <build number>: an archive as Xcode makes it
cat > "$bin/make-archive" <<'FAKE'
#!/usr/bin/env python3
import os, plistlib, sys
folder, build = sys.argv[1:]
app = folder + "/Products/Applications/MiniBook.app"
def write(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        plistlib.dump(value, file)
def info(identifier):
    return {"CFBundleIdentifier": identifier, "CFBundleShortVersionString": "1.2", "CFBundleVersion": build, "DTXcodeBuild": "27C47"}
write(folder + "/Info.plist", {"ApplicationProperties": info("world.sree.minibook")})
write(app + "/Info.plist", info("world.sree.minibook"))
write(app + "/PlugIns/MiniBookWidgets.appex/Info.plist", info("world.sree.minibook.widgets"))
FAKE
cat > "$bin/xcodebuild" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
case "$1" in
    -version) printf 'Xcode %s\nBuild version %s\n' $(cat "$here/xcode") ;;
    archive)
        echo archived >> "$here/built"
        for setting in "$@"; do if [[ "$setting" == CURRENT_PROJECT_VERSION=* ]]; then build="${setting#*=}"; fi; done
        make-archive build/MiniBook.xcarchive "$build"
        if [[ -s "$here/archivefails" ]]; then exit 1; fi ;;
esac
FAKE
cat > "$bin/swift" <<'FAKE'
#!/bin/bash
echo tested >> "$(dirname "$0")/built"
if [[ -s "$(dirname "$0")/testsfail" ]]; then exit 1; fi
if [[ -s "$(dirname "$0")/testschange" ]]; then echo changed > source; fi
echo '✔ Test run with 1200 tests in 90 suites passed after 60.1 seconds.'
FAKE
printf '#!/bin/bash\necho "%s/Xcode.app/Contents/Developer"\n' "$work" > "$bin/xcode-select"
printf '#!/bin/bash\necho 4\n' > "$bin/sysctl"
for name in xcodegen sleep; do printf '#!/bin/bash\n' > "$bin/$name"; done
chmod +x "$bin/"* "$repository/Scripts/"*
export PATH="$bin:$PATH" TMPDIR="$work/tmp"
unset GITHUB_REPOSITORY_OWNER_ID MINIBOOK_DEVELOPMENT_TEAM
export GITHUB_REPOSITORY=example/app

cd "$repository"
echo tested > source
git init -q
git config user.name test
git config user.email test@example.com
git add -A
git commit -qm tested
commit="$(git rev-parse HEAD)"
git clone -q --bare . "$work/github"
git remote add origin https://github.com/example/app.git
git config "url.$work/github.insteadOf" https://github.com/example/app.git
make-archive "$work/made/MiniBook.xcarchive" 42
make-archive "$work/other/MiniBook.xcarchive" 41
pack() { python3 - "$1" "$2" <<'PACK'
import shutil, sys, zipfile
shutil.make_archive(sys.argv[2] + ".inner", "zip", sys.argv[1])
with zipfile.ZipFile(sys.argv[2], "w") as file:
    file.write(sys.argv[2] + ".inner.zip", "MiniBook.xcarchive.zip")
PACK
}
pack "$work/made" "$work/made.zip"
pack "$work/other" "$work/other.zip"

fail() { echo "$*" >&2; exit 1; }
edit() { jq -c "$2" "$bin/$1" > "$work/edited"; mv "$work/edited" "$bin/$1"; }
clear() { local name; for name in "$@"; do : > "$bin/$name"; done; }
turn_on() { echo on > "$bin/$1"; }
# job <attempt> <name> <conclusion> [runner]
job() { jq -nc --argjson attempt "$1" --arg name "$2" --arg conclusion "$3" --arg runner "${4:-}" '{run_id: 7, run_attempt: $attempt, $name, $conclusion,
    status: "completed", runner_name: $runner, steps: (if $runner == "" then [] else [{}] end)}'; }
# attempt <attempt> <archive> <iPhone tests> [the archive's runner] [the iPhone tests' runner]
attempt() {
    local gate=success accepted=success
    [[ "$2" == success ]] || gate=failure
    [[ "$3" == success ]] || accepted=failure
    job "$1" checks success r; job "$1" archive "$2" "${4:-}"; job "$1" "test" "$gate" r; job "$1" "iPhone UI tests" "$3" "${5:-}"
    job "$1" "Accept the iPhone UI tests" "$accepted" r; job "$1" "Sign and upload to TestFlight" cancelled; job "$1" "Verify Apple processing and What to Test" skipped
}
artifact() { cp "$1" "$bin/artifact.zip"; jq -nc --arg digest "sha256:$(shasum -a 256 "$1" | cut -d' ' -f1)" --arg sha "$commit" \
    '{artifacts: [{id: 8, expired: false, $digest, workflow_run: {head_sha: $sha}}]}' > "$bin/artifacts"; }
# GitHub made and tested everything, and only the upload found no Mac.
ready() {
    clear outage moved race restarted uploadfails notesfail marksfail archivefails testsfail testschange later/run later/jobs later/moved later/builds claimed/builds
    echo 42 > "$bin/user"; echo "$commit" > "$bin/main"; echo true > "$bin/enabled"; echo '27.3 27C47' > "$bin/xcode"
    echo '[]' > "$bin/statuses"; echo '{"data": []}' > "$bin/apple"
    jq -nc --arg sha "$commit" '{id: 7, path: ".github/workflows/build.yml", event: "push", head_branch: "main", status: "completed",
        run_attempt: 2, run_number: 39, head_sha: $sha, head_repository: {full_name: "example/app"}}' > "$bin/run"
    # A fork's pull request can come from a branch called main too.
    echo '{"workflow_runs": [{"id": 9, "run_number": 50, "event": "pull_request", "head_sha": "fork"}, {"id": 7, "run_number": 39, "event": "push"},
        {"id": 5, "run_number": 5, "event": "push", "head_sha": "lastbeta"}]}' > "$bin/builds"
    { attempt 1 cancelled cancelled; attempt 2 success success r r; } | jq -sc . > "$bin/jobs"
    artifact "$work/made.zip"
}
# GitHub never made the archive.
lost() { ready; { attempt 1 cancelled cancelled; attempt 2 cancelled success "" r; } | jq -sc . > "$bin/jobs"; echo '{"artifacts": []}' > "$bin/artifacts"; }
passed() { jq -nc --arg state "${1:-success}" '[{id: 3, $state, context: "iPhone UI tests (local)", description: "4 passed.", created_at: "now", creator: {id: 42, type: "User", login: "someone"}}]' > "$bin/statuses"; }

# run <expected last line> <signings> [argument…]
run() {
    clear signed built noted
    Scripts/local-testflight.sh "${@:3}" > "$work/log" 2>&1 || true
    echo "Expected $1: $(tail -1 "$work/log")"
    [[ "$(tail -1 "$work/log")" == *"$1"* ]] || { cat "$work/log"; exit 1; }
    [[ "$(paste -sd ' ' "$bin/signed")" == "$2" ]] || fail "It signed '$(cat "$bin/signed")', not '$2'."
    [[ -z "$(ls "$TMPDIR")" ]] || fail "It left files behind: $(ls "$TMPDIR")"
}
claims() { [[ "$(jq '[.[] | select(.context == "TestFlight upload (local)")] | length' "$bin/statuses")" == "$1" ]] || fail "Expected $1 records."; }
prepared="Build 42 is ready"

ready; run "$prepared" cloud 7; claims 0
[[ ! -s "$bin/built" ]] || fail "It built what GitHub already had."
lost; run "$prepared" cloud 7; claims 0
[[ "$(paste -sd ' ' "$bin/built")" == "archived tested" ]] || fail "It did not archive and test."
ready; edit run '.event = "workflow_dispatch"'; run "$prepared" cloud 7
# GitHub's archive outlives an attempt that lost the job.
ready; { attempt 1 success cancelled r; attempt 2 cancelled success "" r; } | jq -sc . > "$bin/jobs"; run "$prepared" cloud 7
[[ ! -s "$bin/built" ]] || fail "It built what GitHub already had."
ready; edit jobs 'map(if .name == "iPhone UI tests" then .conclusion = "cancelled" | .runner_name = "" | .steps = [] else . end)'
run "no local pass for this source" "" 7
passed failure; run "no local pass for this source" "" 7
passed; run "$prepared" cloud 7

# refuse <expected> [option…]: before anything is signed or recorded
refuse() { run "$1" "" "${@:2}" 7; claims "${CLAIMS:-0}"; }
ready; echo 41 > "$bin/user"; refuse "only the owner"
ready; edit run '.status = "in_progress"'; refuse "has not ended"
ready; edit run '.head_branch = "topic"'; refuse "is not a Build of main"
ready; edit run '.event = "pull_request"'; refuse "is not a Build of main"
ready; edit run '.path = ".github/workflows/native.yml"'; refuse "is not a Build of main"
ready; edit run '.head_repository.full_name = "other/app"'; refuse "is not a Build of main"
ready; turn_on moved; refuse "main has moved past run 7"
ready; refuse "run 7 is build 42, not 43" --upload 43
for change in '.runner_name = "r"' '.conclusion = "success" | .runner_name = "r" | .steps = [{}]' '.status = "queued"'; do
    ready; edit jobs "map(if .run_attempt == 1 and .name == \"Sign and upload to TestFlight\" then $change else . end)"; refuse "Attempt 1 may have used this build number"
done
ready; edit jobs 'map(if .name == "checks" then .conclusion = "failure" else . end)'; refuse "checks did not pass"
ready; edit jobs 'map(if .name == "test" then .conclusion = "failure" else . end)'; refuse "test did not pass"
ready; { attempt 1 failure cancelled r; attempt 2 cancelled success "" r; } | jq -sc . > "$bin/jobs"; refuse "the archive or its tests did not pass on GitHub"
ready; edit jobs 'map(if .run_attempt == 2 and .name == "iPhone UI tests" then .conclusion = "failure" else . end)'; passed; refuse "the job took a Mac in Build 7 and did not pass"
ready; echo '{"data": [{}]}' > "$bin/apple"; refuse "Apple already has build 42"
for answer in '' '{}' '<html>'; do ready; echo "$answer" > "$bin/apple"; refuse "asc can't say"; done
for outage in "runs/7" "runs?branch=main" "attempts/2" "heads/main" "statuses?"; do ready; echo "$outage" > "$bin/outage"; refuse "error: "; done
ready; echo '27.4 27D5010a' > "$bin/xcode"; refuse "beta or release candidate"
ready; echo '27.2 27B52' > "$bin/xcode"; refuse "GitHub archived with Xcode build 27C47, which is newer"
ready; echo '27.4 27D50' > "$bin/xcode"; run "$prepared" cloud 7
ready; cp "$work/other.zip" "$bin/artifact.zip"; refuse "SHA-256 differs"
ready; artifact "$work/other.zip"; refuse "the archive is not build 42"
ready; edit artifacts '.artifacts[0].expired = true'; refuse "no longer has it"
ready; edit artifacts '.artifacts[0].workflow_run.head_sha = "other"'; refuse "no longer has it"
ready; edit artifacts '.artifacts[0].digest = null'; refuse "no SHA-256"
lost; turn_on archivefails; refuse "the archive failed"
lost; turn_on testsfail; refuse "the package tests failed"
lost; turn_on testschange; refuse "the checkout changed while it was tested"
ready; for arguments in "" "--upload 7" "--upload" "7 8" "--send 7" "--upload x 7"; do
    # shellcheck disable=SC2086
    if Scripts/local-testflight.sh $arguments > /dev/null 2>&1; then fail "It accepted '$arguments'."; fi
done

# The number is spent before the upload starts, whatever comes of it, for this script and for GitHub's.
github() {
    if GITHUB_REPOSITORY=example/app GITHUB_REPOSITORY_OWNER_ID=42 GITHUB_SHA="$commit" GITHUB_RUN_ID=7 GITHUB_RUN_NUMBER=39 GITHUB_RUN_ATTEMPT=3 \
        GITHUB_OUTPUT="$work/output" GITHUB_STEP_SUMMARY=/dev/null .github/scripts/check-upload.sh > "$work/log" 2>&1; then echo allowed; else sed 's/^::error:://' "$work/log"; fi
}
delivery() { GITHUB_REPOSITORY=example/app .github/scripts/local-upload.sh "$commit" 39; }
spent() {
    [[ "$(github)" == *"used by a local upload"* ]] || fail "GitHub would upload the number again."
    CLAIMS="$1" refuse "already used by a local upload" --upload 42
    CLAIMS="$1" refuse "already used by a local upload"
}
ready; [[ "$(github)" == allowed ]] || fail "GitHub should be able to upload an unused number."
run "Delivered build 42" "cloud cloud-upload" --upload 42 7; claims 2
[[ "$(cat "$bin/noted")" == "1.2 42 lastbeta" ]] || fail "The notes were asked for as '$(cat "$bin/noted")'."
[[ "$(delivery)" == "delivered "* ]] || fail "The delivery was not recorded."
spent 2
ready; turn_on uploadfails; run "Apple may have build 42" "cloud cloud-upload" --upload 42 7; claims 1; spent 1
# The command it gives finishes the notes and then records them, without another upload.
finish() { tail -1 "$work/log" > "$work/finish"; bash -e "$work/finish" > /dev/null; }
ready; turn_on notesfail; run "Scripts/testflight-notes.sh 1.2 42 lastbeta && gh api " "cloud cloud-upload" --upload 42 7; claims 1
grep -q "its notes were not verified" "$work/log" || fail "It did not say what went wrong."
if finish; then fail "It finished without the notes."; fi
claims 1; clear notesfail; finish; claims 2
[[ "$(delivery)" == "delivered "* && "$(cat "$bin/noted")" == "1.2 42 lastbeta" ]] || fail "The command did not finish the delivery."
[[ "$(paste -sd ' ' "$bin/signed")" == "cloud cloud-upload" ]] || fail "The command signed something."
spent 2
ready; turn_on marksfail; run "gh api " "cloud cloud-upload" --upload 42 7; claims 1
clear marksfail; finish; [[ "$(delivery)" == "delivered "* ]] || fail "The command did not record the delivery."
# GitHub changes during the work here, before anything is recorded.
ready; turn_on later/moved; run "main has moved past run 7" cloud --upload 42 7; claims 0
for name in checks "test"; do
    ready; jq --arg name "$name" 'map(if .name == $name then .conclusion = "failure" else . end)' "$bin/jobs" > "$bin/later/jobs"
    run "$name did not pass" cloud --upload 42 7; claims 0
done
# A second Build of the same commit, before the work here, during it, and just as the number is recorded.
local_record() { jq -nc --arg build "Build $1" --arg state "$2" '[{id: 60, $state, context: "TestFlight upload (local)", description: $build, creator: {id: 42, type: "User"}}]'; }
newer() { jq '.workflow_runs += [{id: 8, run_number: 40, event: "workflow_dispatch"}]' "$bin/builds"; }
ready; newer > "$work/newer"; cp "$work/newer" "$bin/builds"; local_record 43 success > "$bin/statuses"
CLAIMS=1 refuse "is not the newest Build of main" --upload 42
ready; cp "$work/newer" "$bin/later/builds"; run "is not the newest Build of main" cloud --upload 42 7; claims 0
ready; cp "$work/newer" "$bin/claimed/builds"; run "is not the newest Build of main" cloud --upload 42 7; claims 1
# The newest Build can still go out after an earlier one of the commit was used up.
ready; local_record 41 pending > "$bin/statuses"; run "Delivered build 42" "cloud cloud-upload" --upload 42 7; claims 3
# It makes an archive of its own, or another one.
for before in lost ready; do
    "$before"; jq '.run_attempt = 3' "$bin/run" > "$bin/later/run"; { attempt 1 cancelled cancelled; attempt 2 cancelled success "" r; attempt 3 success success r r; } | jq -sc . > "$bin/later/jobs"
    run "was started again. Nothing was uploaded" cloud --upload 42 7; claims 0
done
# Another upload began at the same moment.
ready; turn_on race; run "Nothing was uploaded" cloud --upload 42 7; spent 2
ready; echo '.run_attempt = 3 | .status = "queued"' > "$bin/restarted"; run "has not ended" cloud --upload 42 7; claims 1
ready; edit jobs '. + (map(select(.run_attempt == 2) | .run_attempt = 3))'; echo '.run_attempt = 3' > "$bin/restarted"
run "was started again" cloud --upload 42 7; claims 1
ready; echo "app/statuses/" > "$bin/outage"; run "Nothing was uploaded" cloud --upload 42 7; claims 0
ready; echo false > "$bin/enabled"; run "delivery is switched off" cloud --upload 42 7; claims 0

# Signing with the account in Xcode, by the real script.
cat > "$bin/defaults" <<'FAKE'
#!/bin/bash
cat "$(dirname "$0")/teams"
FAKE
cat > "$bin/xcodebuild" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
output="" options=""
for (( i = 1; i <= $#; i++ )); do
    next=$((i + 1))
    case "${!i}" in -exportPath) output="${!next}" ;; -exportOptionsPlist) options="${!next}" ;; esac
done
[[ " $* " == *" -allowProvisioningUpdates "* && "$*" != *authenticationKey* ]] || exit 1
[[ "$(plutil -extract signingStyle raw -o - "$options") $(plutil -extract teamID raw -o - "$options")" == "automatic TEAM" ]] || exit 1
plutil -extract destination raw -o - "$options" >> "$here/exports"
leftovers="$here/leftovers"
logs="$leftovers/MiniBook_2026-12-28_12-13-26.329.xcdistributionlogs"
mkdir -p "$logs" "$leftovers/XcodeDistPipeline.~~~abc123" "$leftovers/XcodeDistPipeline.~~~other1"
touch "$leftovers/cms~~~def456"
echo "made $leftovers/XcodeDistPipeline.~~~abc123/a and cms~~~def456" > "$logs/a.log"
echo "IDEDistribution: Created bundle at path \"$logs\"."
if [[ -s "$here/refusal" ]]; then cat "$here/refusal"; exit 70; fi
mkdir -p "$output/app/Payload"
cp -R "$(dirname "$options")/MiniBook.xcarchive/Products/Applications/MiniBook.app" "$output/app/Payload/"
python3 -c 'import shutil, sys; shutil.make_archive(sys.argv[1], "zip", sys.argv[1])' "$output/app"
mv "$output/app.zip" "$output/MiniBook.ipa"
FAKE
cat > "$bin/codesign" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
for bundle in "$@"; do :; done
case "$1" in
    --force) [[ -f "$5" ]] ;;
    --verify) ;;
    -dvv) printf 'Identifier=app\nAuthority=%s\nAuthority=Root\n' "$(cat "$here/authority")" >&2 ;;
    -d) sed "s/BUNDLE/$(plutil -extract CFBundleIdentifier raw -o - "$bundle/Info.plist")/" "$here/entitlements" ;;
esac
FAKE
chmod +x "$bin/"*
printf '#!/bin/bash\ncat\n' > Scripts/redact.sh
printf '#!/bin/bash\n' > Scripts/env.sh
cp "$signer" Scripts/sign-archive.sh
chmod +x Scripts/*
mkdir -p App/MiniBook App/MiniBookWidgets
touch App/MiniBook/MiniBook.entitlements App/MiniBookWidgets/MiniBookWidgets.entitlements
plist() { python3 -c 'import json, plistlib, sys; sys.stdout.buffer.write(plistlib.dumps(json.loads(sys.argv[1])))' "$1"; }
signed_in() {
    clear refusal
    plist '{"IDEProvisioningTeamByIdentifier": {"someone": [{"teamID": "TEAM", "isFreeProvisioningTeam": false}, {"teamID": "FREE", "isFreeProvisioningTeam": true}]}}' > "$bin/teams"
    plist '{"application-identifier": "TEAM.BUNDLE", "com.apple.developer.team-identifier": "TEAM", "beta-reports-active": true,
        "com.apple.security.application-groups": ["group.world.sree.minibook"]}' > "$bin/entitlements"
    echo "Apple Distribution: Someone" > "$bin/authority"
}
# sign <expected> <exports> <mode> [option…]
sign() {
    clear exports
    Scripts/sign-archive.sh "$3" "$work/made/MiniBook.xcarchive" "${@:4}" > "$work/log" 2>&1 || true
    echo "Expected $1: $(tail -1 "$work/log")"
    grep -qF -- "$1" "$work/log" || { cat "$work/log"; exit 1; }
    [[ -z "$2" || "$(ls "$bin/leftovers")" == "XcodeDistPipeline.~~~other1" ]] || fail "Xcode's files were left, or another's removed: $(ls "$bin/leftovers")"
    [[ "$(paste -sd ' ' "$bin/exports")" == "$2" ]] || fail "It exported for '$(paste -sd ' ' "$bin/exports")', not '$2'."
}
signed_in; sign "Nothing was uploaded." export cloud
sign "Uploaded MiniBook 1.2 (42)." "export upload" cloud-upload --source .
for refusal in "error: No Accounts" "error: Your session has expired. Please log in." "error: Failed to log in with account"; do
    echo "$refusal" > "$bin/refusal"; sign "Sign in again under Xcode" export cloud-upload
done
echo "error: someone@example.com has no permission" > "$bin/refusal"; sign "error: ‹account› has no permission" export cloud
signed_in; plist '{}' > "$bin/teams"; sign "Sign in again under Xcode" "" cloud
signed_in; plist '{"IDEProvisioningTeamByIdentifier": {"someone": [{"teamID": "ONE"}, {"teamID": "TWO"}]}}' > "$bin/teams"; sign "several teams" "" cloud
MINIBOOK_DEVELOPMENT_TEAM=TEAM sign "Nothing was uploaded." export cloud
signed_in; echo "Apple Development: Someone" > "$bin/authority"; sign "is not signed for TestFlight" export cloud-upload
# entitled <entitlement> <value>
entitled() { python3 -c 'import json, plistlib, sys
path, key, value = sys.argv[1:]
with open(path, "rb") as file: entitlements = plistlib.load(file)
entitlements[key] = json.loads(value)
with open(path, "wb") as file: plistlib.dump(entitlements, file)' "$bin/entitlements" "$1" "$2"; }
signed_in; entitled beta-reports-active false; sign "is not signed for TestFlight" export cloud-upload
signed_in; entitled com.apple.developer.team-identifier '"OTHER"'; sign "is not signed for the profile's team" export cloud-upload
echo "Local TestFlight checks passed."
