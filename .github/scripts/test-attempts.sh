#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks when a Build may upload and when it is restarted, against what GitHub
# answered for real runs (fixtures/attempts.json: each run and attempt, without the other jobs' steps).
set -euo pipefail
cd "$(dirname "$0")/../.."
scripts="$PWD/.github/scripts"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export PATH="$work:$PATH" FIXTURES="$scripts/fixtures/attempts.json" RERUNS="$work/reruns" SLEPT="$work/slept"
: > "$SLEPT"

# The rules go by these names.
grep -qxF '    name: Sign and upload to TestFlight' .github/workflows/build.yml
grep -qxF '      - name: Sign and upload the verified archive' .github/workflows/build.yml
grep -qxF '    name: iPhone UI tests' .github/workflows/build.yml
grep -qxF '    name: Accept the iPhone UI tests' .github/workflows/build.yml

# Run 7 of example/app. ATTEMPTS names a recorded answer for each attempt, one a line. EDIT
# changes those. JOBS lists every job of every Build, for the local pass, and SAID changes the statuses. If
# LATE is set, LISTED stands in for JOBS, and SAID counts, until the first wait only.
cat > "$work/gh" <<'FAKE'
#!/bin/bash
set -euo pipefail
if [[ -n "${LATE:-}" && -s "$SLEPT" ]]; then unset LISTED SAID; fi
JOBS="${LISTED:-${JOBS:-}}"
case "$*" in
    "api repos/example/app/actions/runs/7/attempts/"*"/jobs?per_page=100")
        attempt="${2#*attempts/}"
        answer="$(sed -n "${attempt%%/*}p" <<<"$ATTEMPTS")"
        export attempt="${attempt%%/*}"
        case "$answer" in
            outage) echo "HTTP 502" >&2; exit 1 ;;
            blank) ;;
            "not JSON") echo "<html>" ;;
            "an error") echo '{"message":"Not Found","status":"404"}' ;;
            # What gh prints when GitHub refuses a request.
            "not found") echo '{"message":"Not Found","status":"404"}'; exit 1 ;;
            *) jq -e --arg answer "$answer" "${EDIT:-.} | .[\$answer]" "$FIXTURES" ;;
        esac ;;
    "api repos/example/app/actions/workflows/build.yml/runs?${EVENT_IS:-}head_sha="*"&per_page=100")
        head="${2#*head_sha=}"
        jq -c --arg head "${head%%&*}" 'map(select(.head == $head) | .run_id) | unique
            | {total_count: (length + (env.UNLISTED // "0" | tonumber)), workflow_runs: map({id: .})}' <<<"$JOBS" ;;
    # One job a page.
    "api --paginate repos/example/app/actions/runs/"*"/jobs?filter=all&per_page=100")
        run="${3#*runs/}"
        jq -c --argjson run "${run%%/*}" 'map(select(.run_id == $run)) | length as $count
            | .[] | {total_count: ($count + (env.UNLISTED_JOBS // "0" | tonumber)), jobs: [.]}' <<<"$JOBS" ;;
    "api repos/example/app/actions/workflows/build.yml/runs?event=push&branch=main&head_sha=$MAIN&per_page=1 --jq .total_count")
        [[ "$COVERED" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        echo "$COVERED" ;;
    "api repos/example/app/compare/abc...$MAIN?per_page=1 --jq .status")
        [[ "$COMPARED" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        echo "$COMPARED" ;;
    "api repos/example/app/git/ref/heads/main --jq .object.sha")
        [[ "$MAIN" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        echo "$MAIN" ;;
    "api -X GET repos/example/app/actions/workflows/build.yml/runs "*"-f branch=${BRANCH:-} -f per_page=50")
        [[ "$RUNS" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        echo "$RUNS" ;;
    "api repos/example/app/actions/runs/7 --jq .run_attempt") if [[ "$RERUN" == busy ]]; then echo 2; else echo 1; fi ;;
    "run rerun 7 --failed -R example/app"|"run rerun --job "*" -R example/app")
        [[ -z "${RERUN:-}" ]] || { echo "It cannot be rerun" >&2; exit 1; }
        echo "$*" >> "$RERUNS" ;;
    # Commit abc merges base and topic. The trees and statuses are in TREES and STATUSES, by commit.
    "api repos/example/app/git/commits/"*)
        sha="${2##*/}"
        answer="$(jq -c --arg sha "$sha" '{tree: {sha: .[$sha]}, parents: (if $sha == "abc" then [{sha: "base"}, {sha: "topic"}] else [] end)}' <<<"$TREES")"
        [[ "$(jq -r .tree.sha <<<"$answer")" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        if [[ "${3:-}" == --jq ]]; then jq -r "$4" <<<"$answer"; else echo "$answer"; fi ;;
    # One status a page, to show that every page is read.
    "api --paginate repos/example/app/commits/"*"/statuses?per_page=100")
        sha="${3#*commits/}"
        jq -c --arg sha "${sha%%/*}" "(${SAID:-.}) | .[\$sha] // [] | if . == \"outage\" then error(\"HTTP 502\")
            elif . == \"blank\" then empty elif type == \"array\" and . != [] then .[] | [.] else . end" <<<"$STATUSES" ;;
    *) echo "unexpected: gh $*" >&2; exit 1 ;;
esac
FAKE
printf '#!/bin/bash\necho "$1" >> "$SLEPT"\n' > "$work/sleep"
chmod +x "$work/gh" "$work/sleep"
export STATUSES='{}' GITHUB_REPOSITORY_OWNER_ID=42 GITHUB_RUN_NUMBER=39
export GITHUB_REPOSITORY=example/app GITHUB_RUN_ID=7 GITHUB_SHA=abc MAIN=abc
export COVERED=1
export GITHUB_OUTPUT="$work/output" GITHUB_STEP_SUMMARY="$work/summary"

# upload <attempt> <expected: allowed, superseded or a reason to refuse>, after the attempts in ATTEMPTS
upload() {
    local actual
    : > "$GITHUB_OUTPUT"; : > "$GITHUB_STEP_SUMMARY"
    if GITHUB_RUN_ATTEMPT="$1" "$scripts/check-upload.sh" > "$work/log" 2>&1; then
        actual="$(cat "$GITHUB_OUTPUT" "$GITHUB_STEP_SUMMARY")"
        actual="${actual/current=true/allowed}"
        actual="${actual/Skipped a build superseded on main./superseded}"
    else
        [[ ! -s "$GITHUB_OUTPUT" ]] || { echo "A refused attempt must not go on." >&2; exit 1; }
        actual="$(cat "$work/log")"
    fi
    # Without the prefix that would show the refusal as an error of these checks.
    echo "Attempt $1, expected $2: ${actual//::error::/}"
    case "$2" in
        allowed|superseded) [[ "$actual" == "$2" ]] || exit 1 ;;
        *) [[ "$actual" == *"::error::"*"$2"* ]] || exit 1 ;;
    esac
}
export ATTEMPTS="no earlier attempt"
upload 1 allowed
for ATTEMPTS in "both Mac jobs never started" "archive never started" "upload never started" \
    "stopped before the upload step" "superseded before the upload step"; do
    upload 2 allowed
    MAIN=def upload 2 superseded
done
MAIN=def upload 1 superseded
ATTEMPTS="uploaded, notes failed" upload 2 "its upload may have started"
ATTEMPTS="uploaded, only the notes ran again" upload 2 "its upload may have started"
ATTEMPTS="upload step failed" upload 2 "its upload may have started"
# Main moving on is no way around a used number.
MAIN=def ATTEMPTS="uploaded, notes failed" upload 2 "its upload may have started"
# Every earlier attempt counts, not only the last.
ATTEMPTS=$'upload step failed\nstopped before the upload step' upload 3 "Attempt 1 may have used"
ATTEMPTS=$'archive never started\nboth Mac jobs never started' upload 3 allowed
ATTEMPTS=$'archive never started\nupload step failed\narchive never started' upload 4 "Attempt 2 may have used"
# Without an answer there is no upload.
ATTEMPTS="outage" upload 2 "could not say what attempt 1 did"
ATTEMPTS=$'archive never started\noutage' upload 3 "could not say what attempt 2 did"
ATTEMPTS="not JSON" upload 2 "could not be read"
ATTEMPTS="an error" upload 2 "its list of jobs is incomplete"
export ATTEMPTS="archive never started"
upload "" "Unknown attempt"
upload 0 "Unknown attempt"
if MAIN=outage GITHUB_RUN_ATTEMPT=2 "$scripts/check-upload.sh" > /dev/null 2>&1; then
    echo "An unknown main must stop the upload." >&2
    exit 1
fi
# Build 42 was uploaded from elsewhere, or may have been. The first attempt counts too.
local_upload() { jq -nc --arg text "$1" --arg state "${2:-pending}" --argjson owner "${3:-42}" --arg context "${4:-TestFlight upload (local)}" \
    '{abc: [{id: 2, state: "success", context: "Other", creator: {id: 42, type: "User"}},
            {id: 1, $state, $context, description: $text, creator: {id: $owner, type: "User"}}]}'; }
for state in pending success failure error; do STATUSES="$(local_upload "Build 42" "$state")" upload 1 "used by a local upload"; done
STATUSES="$(local_upload "Build 42")" upload 2 "used by a local upload"
STATUSES="$(local_upload "Build 42" pending 42 "testflight upload (LOCAL)")" upload 2 "used by a local upload"
STATUSES="$(local_upload "Something else")" upload 2 "used by a local upload"
STATUSES="$(local_upload "Build 41")" upload 2 allowed
STATUSES="$(local_upload "Build 42" pending 41)" upload 2 allowed
STATUSES="$(local_upload "Build 42" pending 42 Other)" upload 2 allowed
for STATUSES in '{"abc": "outage"}' '{"abc": "blank"}' '{"abc": {"message": "Not Found"}}'; do upload 2 "Could not check for a local upload"; done
STATUSES='{}'
GITHUB_RUN_NUMBER="" upload 2 "Could not check for a local upload"
# A record that leaves room for doubt: each edit is to a recorded answer.
doubt() { EDIT="$2" ATTEMPTS="$1" upload 2 "$3"; }
sign='.[].jobs[] | select(.name == "Sign and upload to TestFlight")'
send="$sign | .steps[] | select(.name == \"Sign and upload the verified archive\")"
doubt "upload step failed" "($send | .conclusion) = null" "may have started"
doubt "upload step failed" "($send | .conclusion) = \"cancelled\"" "may have started"
doubt "stopped before the upload step" "($send | .status) = \"in_progress\"" "may have started"
doubt "stopped before the upload step" "del($send)" "may have started"
doubt "upload never started" "($sign | .runner_name) = \"GitHub Actions 1\"" "may have started"
doubt "upload never started" "($sign | .conclusion) = \"failure\"" "may have started"
for job in "upload never started" "archive never started"; do
    doubt "$job" "del($sign | .runner_name)" "may have started"
    doubt "$job" "del($sign | .steps)" "may have started"
    doubt "$job" "($sign | .runner_name) = false" "may have started"
    doubt "$job" "($sign | .steps) = null" "may have started"
done
doubt "archive never started" "($sign | .status) = \"queued\"" "has not ended"
doubt "archive never started" "del($sign)" "list of jobs is incomplete"
doubt "archive never started" "del($sign) | .[].total_count -= 1" "it lists 0 upload jobs"
doubt "archive never started" ".[].total_count = 101" "list of jobs is incomplete"

# job <run> <attempt> <conclusion, or running> [runner] [head]: the job JOB, as GitHub lists it
job() { jq -nc --argjson run "$1" --argjson attempt "$2" --arg conclusion "$3" --arg runner "${4:-}" --arg head "${5:-${HEAD_SHA:-abc}}" \
    '{name: (if env.JOB == "iphone" then "iPhone UI tests" else env.JOB end), $head, run_id: $run, run_attempt: $attempt, runner_name: $runner,
      steps: (if $runner == "" then [] else [{}] end)}
     + if $conclusion == "running" then {status: "in_progress", conclusion: null} else {status: "completed", $conclusion} end'; }
# accept <attempt> <expected: here, local or a reason to refuse> [job…], with RESULT, for JOB
accept() {
    local actual
    : > "$GITHUB_STEP_SUMMARY"; : > "$SLEPT"
    if JOBS="$(printf '%s\n' "${@:3}" | jq -sc .)" GITHUB_RUN_ATTEMPT="$1" "$scripts/check-local-pass.sh" "$JOB" > "$work/log" 2>&1; then
        actual=here
        if [[ -s "$GITHUB_STEP_SUMMARY" ]]; then
            actual=local
            grep -qF "did not run on GitHub" "$GITHUB_STEP_SUMMARY"
            grep -qF "::warning" "$work/log"
        fi
    else
        [[ ! -s "$GITHUB_STEP_SUMMARY" ]] || { echo "A refusal must not say that a local run counts." >&2; exit 1; }
        actual="$(tail -1 "$work/log")"
    fi
    echo "$JOB $RESULT in attempt $1, expected $2: ${actual//::error::/}"
    case "$2" in
        here|local) [[ "$actual" == "$2" ]] || exit 1 ;;
        *) [[ "$actual" == *"::error::"*"$2"* ]] || exit 1 ;;
    esac
}
waited() { [[ "$(paste -sd ' ' "$SLEPT")" == "$1" ]] || { echo "It waited '$(paste -sd ' ' "$SLEPT")', not '$1'." >&2; exit 1; }; }
# status <state> [creator id] [creator type] [context]
status() { jq -nc --arg state "$1" --argjson id "${2:-42}" --arg type "${3:-User}" --arg context "${4:-$context}" \
    '{$context, $state, creator: {$id, $type, login: "someone"}, description: "All passed.", created_at: "2026-12-22T17:00:00Z"}'; }
# on <commit> <status>…, newest first. NEWEST is the id of the first.
on() { jq -sc --arg sha "$1" --argjson newest "${NEWEST:-100}" '{($sha): (to_entries | map(.value + {id: ($newest - .key)}))}' <<<"${*:2}"; }

# What both jobs need. HEAD_SHA is the commit whose Builds count: a pull request's head, or main's commit.
none="no local pass for this source" untold="could not say whether the tests passed locally"
same_rule() {
    local lost ended
    export STATUSES
    STATUSES="$(on abc "$(status success)")"
    lost="$(job 7 1 cancelled)"
    accept 1 local "$lost"
    grep -qF "All passed. Recorded 2026-12-22T17:00:00Z by @someone on abc." "$GITHUB_STEP_SUMMARY"
    # Passed here, nothing else is asked.
    RESULT=success STATUSES=outage accept 1 here
    # The pass comes too late: `test` fails, and only that runs again. GitHub lists the lost job once more.
    STATUSES='{}' accept 1 "$none" "$lost"
    accept 2 local "$lost" "$(job 7 2 cancelled)"
    accept 2 local "$(job 7 1 skipped)" "$(job 7 2 cancelled)"
    # A real result stands: in this attempt, an earlier one or an earlier Build, and stopped partway too.
    for ended in failure timed_out cancelled; do
        accept 1 "a Mac in Build 7 and did not pass" "$(job 7 1 "$ended" r)"
        accept 2 "a Mac in Build 7 and did not pass" "$(job 7 1 "$ended" r)" "$(job 7 2 cancelled)"
        accept 1 "a Mac in Build 6 and did not pass" "$lost" "$(job 6 1 "$ended" r)"
    done
    accept 1 "a Mac in Build 6 and did not pass" "$lost" "$(job 6 1 running r)" "$(job 6 2 failure r)"
    accept 1 local "$lost" "$(job 6 1 success r)" "$(job 5 1 cancelled)" "$(job 4 1 failure r elsewhere)"
    JOB=other accept 1 "Expected iphone, archive or recorded" "$lost"
    accept 1 local "$lost" "$(job 6 1 failure r | jq -c '.name = "checks"')"
    # Doubt, asked again.
    accept 1 "still running in Build 6" "$lost" "$(job 6 1 running r)"
    waited "5 10 15 30"
    accept 1 "could not list the Builds"
    UNLISTED=1 accept 1 "could not list the Builds" "$lost"
    UNLISTED_JOBS=1 accept 1 "could not list the jobs of Build 7" "$lost"
    accept 2 "does not show all that the job did" "$lost"
    accept 1 "does not show all that the job did" "$(job 6 1 success r)"
    for ended in runner_name steps; do accept 1 "does not show all that the job did" "$(jq -c "del(.$ended)" <<<"$lost")"; done
    LISTED="[$lost]" LATE=1 accept 2 local "$lost" "$(job 7 2 cancelled)"
    waited 5
    accept "" "Unknown attempt"
    accept 0 "Unknown attempt"
    GITHUB_REPOSITORY_OWNER_ID="" accept 1 "Unknown repository owner" "$lost"
    # Only a pass counts, only the newest, only the owner's own, and only for this job and commit.
    STATUSES="$(on abc "$(status failure)" "$(status success)")" accept 1 "$none" "$lost"
    STATUSES="$(on abc "$(status success)" "$(status failure)")" accept 1 local "$lost"
    STATUSES="$(on abc "$(status success 42 User other)")" accept 1 "$none" "$lost"
    STATUSES="$(on abc "$(status success 41)")" accept 1 "$none" "$lost"
    # A workflow in a pull request that was given leave to write statuses.
    STATUSES="$(on abc "$(status success 41898282 Bot)" "$(status success 42 Bot)")" accept 1 "$none" "$lost"
    STATUSES="$(on abc "$(status failure 41)" "$(status success)")" accept 1 local "$lost"
    STATUSES="$(on topic "$(status success)")" accept 1 "$none" "$lost"
    for ended in '"outage"' '{"message": "Not Found"}' '"blank"'; do STATUSES="{\"abc\": $ended}" accept 1 "$untold" "$lost"; done
    for ended in id creator.id context; do SAID="del(.abc[].$ended)" accept 1 "$untold" "$lost"; done
    LATE=1 SAID='.abc = "outage"' accept 1 local "$lost"
    waited 5
}
export GITHUB_REPOSITORY_OWNER_ID=42 RESULT=abandoned JOB TREES EVENT_IS HEAD_SHA

JOB=iphone context="iPhone UI tests (local)" TREES='{"abc": "tree", "base": "older", "topic": "other"}'
same_rule
# Tested before it was merged: the pull request's head counts only if merging changed nothing.
lost="$(job 7 1 cancelled)" same='{"abc": "tree", "base": "older", "topic": "tree"}'
STATUSES="$(on topic "$(status success)")"
TREES="$same" accept 1 local "$lost" "$(job 6 1 skipped "" topic)"
TREES="$same" accept 1 "a Mac in Build 6 and did not pass" "$lost" "$(job 6 1 failure r topic)"
# Withdrawn on one of the two commits after it was recorded on the other, and the reverse.
both() { TREES="$same" STATUSES="$(jq -sc add <<<"$1$2")" accept 1 "$3" "$lost" "$(job 6 1 skipped "" topic)"; }
both "$(NEWEST=90 on topic "$(status success)")" "$(on abc "$(status failure)")" "$none"
both "$(NEWEST=90 on topic "$(status success)")" "$(on abc "$(status failure 42 User "iphone ui tests (LOCAL)")")" "$none"
both "$(on topic "$(status failure)")" "$(NEWEST=90 on abc "$(status success)")" "$none"
both "$(NEWEST=90 on topic "$(status failure)")" "$(on abc "$(status success)")" local
both "$(on topic "$(status success)")" '{"abc": "blank"}' "$untold"
both '{"topic": "blank"}' "$(on abc "$(status success)")" "$untold"
TREES='{"abc": "tree", "base": "older", "topic": "outage"}' accept 1 "could not describe a parent" "$lost"
TREES='{"abc": "tree", "base": "older"}' accept 1 "could not describe a parent" "$lost"
TREES='{"abc": "outage"}' accept 1 "could not describe this commit" "$lost"

# For a pull request, abc is the proposed merge. Its parents say nothing: the work depends on the base as well.
JOB=archive context="Archive (local)" TREES="$same" HEAD_SHA=topic EVENT_IS="event=pull_request&"
export GITHUB_EVENT_NAME=pull_request HEAD_REPOSITORY=example/app PULL_REQUEST=5
same_rule
lost="$(job 7 1 cancelled)"
STATUSES='{}' accept 1 "Run Scripts/record-local-pass.sh --pull-request 5" "$lost"
# Main signs what it archived, and a merge group or a manual run is no pull request.
for GITHUB_EVENT_NAME in push merge_group workflow_dispatch workflow_run ""; do accept 1 "Only a pull request" "$lost"; done
GITHUB_EVENT_NAME=pull_request
for HEAD_REPOSITORY in other/app ""; do accept 1 "from a fork" "$lost"; done
HEAD_REPOSITORY=example/app
HEAD_SHA="" accept 1 "Unknown head" "$lost"
# Before GitHub is asked for a Mac: this attempt lists no archive job yet, and a no is neither an error nor
# worth waiting for.
early() {
    local actual=ask
    : > "$GITHUB_STEP_SUMMARY"; : > "$SLEPT"
    JOBS="$(printf '%s\n' "${@:2}" | jq -sc .)" GITHUB_RUN_ATTEMPT=1 RESULT="" "$scripts/check-local-pass.sh" recorded > "$work/log" 2>&1 && actual=recorded
    echo "Before a Mac is asked for, expected $1: $actual"
    [[ "$actual" == "$1" && ! -s "$GITHUB_STEP_SUMMARY" && ! -s "$SLEPT" ]] || { cat "$work/log"; exit 1; }
    if grep -F '::' "$work/log"; then echo "It must not annotate the Build." >&2; exit 1; fi
}
checked="$(job 7 1 running r | jq -c '.name = "checks"')" skipped="$(job 6 1 skipped)"
export STATUSES
STATUSES="$(on abc "$(status success)")"
early recorded "$checked" "$skipped"
early recorded "$checked"
early ask "$checked" "$(job 6 1 failure r)"
early ask "$checked" "$(job 6 1 running r)"
HEAD_REPOSITORY=other/app early ask "$checked" "$skipped"
GITHUB_EVENT_NAME=push early ask "$checked" "$skipped"
STATUSES='{}' early ask "$checked" "$skipped"
STATUSES='{"abc": "outage"}' early ask "$checked" "$skipped"
STATUSES="$(on abc "$(status success 41)")" early ask "$checked" "$skipped"
STATUSES="$(on abc "$(status failure)" "$(status success)")" early ask "$checked" "$skipped"
STATUSES="$(on topic "$(status success)")" early ask "$checked" "$skipped"
unset STATUSES
# The Mac is skipped only on that answer, which only a ready pull request asks for.
grep -qxF '      recorded: ${{ steps.local.outputs.recorded }}' .github/workflows/build.yml
grep -qxF '        id: local' .github/workflows/build.yml
grep -qF 'check-local-pass.sh recorded; then echo "recorded=true" >> "$GITHUB_OUTPUT"; fi' .github/workflows/build.yml
grep -qxF "      needs.checks.outputs.recorded != 'true' &&" .github/workflows/build.yml
grep -qF "if: github.event_name == 'pull_request' && !github.event.pull_request.draft && steps.changes" .github/workflows/build.yml
# What `test` makes of it, with a pass that counts. A draft skips the archive, and must fail all the same.
gate="$(sed -n '/- name: Verify the selected jobs passed/,/^  [^ ]/p' .github/workflows/build.yml | sed -n 's/^          //p' | sed -n '/^echo /,$p')"
gated() { DRAFT="${5-false}" CHECKS="$2" SCOPE="$3" ARCHIVE="$4" JOBS="[$lost]" STATUSES="${PASS:-$(on abc "$(status success)")}" GITHUB_RUN_ATTEMPT=1 bash -ec "$gate" > "$work/log" 2>&1 && actual=passes || actual=fails
    echo "Checks $2, scope $3, archive $4: test $actual"; [[ "$actual" == "$1" ]] || exit 1; }
gated passes success full abandoned
gated passes success app abandoned
gated passes success docs skipped
gated passes success full skipped
gated passes success app skipped
gated fails success full skipped true
gated fails success app skipped true
gated fails success full skipped ""
PASS='{}' gated fails success full skipped
gated fails failure full abandoned
gated fails success docs failure
unset EVENT_IS GITHUB_EVENT_NAME HEAD_REPOSITORY HEAD_SHA
JOB=iphone context="iPhone UI tests (local)" STATUSES='{}'

# superseded <expected: yes or no> <event> <ref>, with how main compares with the commit
superseded() {
    : > "$GITHUB_OUTPUT"
    GITHUB_EVENT_NAME="$2" GITHUB_REF="$3" "$scripts/superseded.sh" > "$work/log" 2>&1
    echo "Main is $COMPARED for a $2 of $3, expected superseded: $1"
    [[ "$(cat "$GITHUB_OUTPUT")" == "$([[ "$1" == yes ]] && echo superseded=true)" ]] || exit 1
}
export COMPARED=ahead MAIN=def
superseded yes push refs/heads/main
superseded no workflow_dispatch refs/heads/main
superseded no pull_request refs/pull/5/merge
superseded no merge_group refs/heads/gh-readonly-queue/main/pr-5
# The newest commit, also while GitHub still shows the main before it, and any doubt.
for COMPARED in identical behind diverged null outage; do superseded no push refs/heads/main; done
COMPARED=ahead
# Main's commit has no Build, as with [skip ci], or GitHub doesn't list it yet.
for COVERED in 0 null outage; do superseded no push refs/heads/main; done
COVERED=1 MAIN=outage superseded no push refs/heads/main
MAIN=abc
export ATTEMPTS="archive never started"

# restart <expected decision>, for the run and attempt in the environment
restart() {
    local ran=no
    rm -f "$RERUNS"; : > "$GITHUB_STEP_SUMMARY"
    "$scripts/restart-unstarted.sh" > "$work/log" 2> "$work/errors" || { cat "$work/errors" >&2; exit 1; }
    if [[ -e "$RERUNS" ]]; then ran=yes; fi
    echo "Restart of attempt $ATTEMPT ($EVENT, $BRANCH), expected $1: $(head -1 "$work/log")"
    [[ "$(head -1 "$work/log")" == *"$1"* ]] || exit 1
    [[ "$ran" == "$([[ "$1" == ": restart"* ]] && echo yes || echo no)" ]] || { echo "Restarted: $ran" >&2; exit 1; }
}
run() { jq -nc --argjson id "$1" --argjson attempt "$2" --arg event "$3" --arg repository "$4" --arg status "${5:-completed}" \
    '{id:$id, run_attempt:$attempt, event:$event, status:$status, head_repository:{full_name:$repository}}'; }
runs() { jq -sc '{workflow_runs:.}'; }
export RUN=7 ATTEMPT=1 EVENT=push BRANCH=main HEAD_REPOSITORY=example/app HEAD_SHA=abc RUNS
RUNS="$(run 7 1 push example/app | runs)"
restart ": restart"
ATTEMPTS="both Mac jobs never started" restart ": restart"
ATTEMPTS="upload never started" restart ": restart"
EVENT=workflow_dispatch restart ": restart"
# A fork may call its branch main; its pull request's runs are not main's.
RUNS="$({ run 9 1 pull_request other/app; run 7 1 push example/app; } | runs)" restart ": restart"
RUNS="$({ run 9 1 pull_request example/app; run 7 1 push example/app; } | runs)" restart ": restart"
RUNS="$({ run 8 1 workflow_dispatch example/app queued; run 7 1 push example/app; } | runs)" restart "superseded by 8 1 queued"
RUNS="$(run 7 2 push example/app in_progress | runs)" restart "superseded by 7 2 in_progress"
MAIN=def restart "main has moved on"
# A job that ran is a result, and a number that may be used is never tried again.
ATTEMPTS="superseded before the upload step" restart "no unstarted jobs"
ATTEMPTS="uploaded, notes failed" restart "may have used this build number"
ATTEMPTS="upload step failed" restart "may have used this build number"
ATTEMPTS="outage" restart "could not say"
EDIT='(.[].jobs[] | select(.name == "iPhone UI tests")) |= (.conclusion = "failure" | .runner_name = "r")' \
    restart "a job ran and failed"
# Only the iPhone tests were lost, so `test` failed for a reason of its own.
EDIT='(.[].jobs[] | select(.name == "archive")) |= (.conclusion = "success" | .runner_name = "r" | .steps = [{}])' \
    ATTEMPTS="both Mac jobs never started" restart "a job ran and failed"
# The job that accepts the iPhone tests only reports a lost one. Without a local pass that is started again.
# With one, only what else is missing is, or if it was recorded too late, the job that accepts it.
accepted() { echo ".[] |= (.total_count += 1 | .jobs += [{id: 72, name: \"Accept the iPhone UI tests\", status: \"completed\", conclusion: \"$1\", runner_name: \"r\", steps: [{}]}])"; }
lost() { echo "(.[].jobs[] | select(.name == \"$1\")) |= (.conclusion = \"cancelled\" | .runner_name = \"\" | .steps = [] | .id = $2)"; }
export ATTEMPTS="iPhone tests never started" JOBS
JOBS="[$(job 7 1 cancelled)]"
EDIT="$(accepted failure)" restart ": restart"
grep -qxF "run rerun 7 --failed -R example/app" "$RERUNS"
STATUSES="$(on abc "$(status success)")" EDIT="$(accepted failure)" restart ": restart only 72"
grep -qxF "run rerun --job 72 -R example/app" "$RERUNS"
# The archive is missing as well: both are started.
STATUSES="$(on abc "$(status success)")" EDIT="$(accepted failure) | $(lost archive 71)" restart ": restart"
grep -qxF "run rerun 7 --failed -R example/app" "$RERUNS"
EDIT="$(accepted success)" restart "no unstarted jobs"
EDIT="$(accepted success) | $(lost "Sign and upload to TestFlight" 70)" restart ": restart only 70"
grep -qxF "run rerun --job 70 -R example/app" "$RERUNS"
EDIT="$(accepted success) | $(lost archive 71) | (.[].jobs[] | select(.name == \"test\")).conclusion = \"failure\"" restart ": restart only 71"
EDIT="$(accepted failure) | (.[].jobs[] | select(.name == \"iPhone UI tests\")) |= (.conclusion = \"failure\" | .runner_name = \"r\")" restart "no unstarted jobs"
EDIT="$(accepted success) | $(lost "Sign and upload to TestFlight" 70) | (.[].jobs[] | select(.name == \"archive\")).conclusion = \"failure\"" restart "a job ran and failed"
later() { ATTEMPT="$1" RUNS="$(run 7 "$1" push example/app | runs)" restart "$2"; }
export ATTEMPTS=$'archive never started\nboth Mac jobs never started\narchive never started\nupload never started\narchive never started\narchive never started'
later 5 ": restart"
later 6 "restarted as often as allowed (5)"
ATTEMPTS=$'upload step failed\narchive never started' later 2 "Attempt 1 may have used this build number"
# Pull requests are restarted once, whatever main is, and other branches never.
export EVENT=pull_request BRANCH=topic RUNS ATTEMPTS="archive never started"
RUNS="$({ run 9 1 pull_request other/app; run 7 1 pull_request example/app; } | runs)"
MAIN=def restart ": restart"
RUNS="$(run 7 2 pull_request example/app | runs)" ATTEMPT=2 ATTEMPTS=$'archive never started\narchive never started' restart "restarted as often as allowed (1)"
EVENT=workflow_dispatch restart "Not a Build to restart"
EVENT=push BRANCH=main HEAD_REPOSITORY=other/app restart "Not a Build to restart"
# Someone else's restart is what was wanted; any other refusal is not.
RERUN=busy "$scripts/restart-unstarted.sh" > "$work/log"
grep -qF "Attempt 2 was already started." "$work/log"
if RERUN=refused "$scripts/restart-unstarted.sh" > /dev/null 2>&1; then
    echo "A refused restart must be reported." >&2
    exit 1
fi
# No decision when GitHub can't say which run is newest, or where main is.
export EVENT=push BRANCH=main
RUNS="$(run 7 1 push example/app | runs)"
restart ": restart"
for outage in RUNS MAIN; do
    if env "$outage=outage" "$scripts/restart-unstarted.sh" > /dev/null 2>&1; then
        echo "An unknown $outage must be reported." >&2
        exit 1
    fi
done
echo "Attempt checks passed."
