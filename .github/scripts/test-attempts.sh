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

# Run 7 of example/app. ATTEMPTS names a recorded answer for each attempt, one a line. EDIT, NOTES
# and SAID change those answers: until the first wait only, if LATE is set.
cat > "$work/gh" <<'FAKE'
#!/bin/bash
set -euo pipefail
if [[ -n "${LATE:-}" && -s "$SLEPT" ]]; then unset EDIT NOTES SAID; fi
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
    # The Builds of commit topic, the parent with the same tree.
    "api repos/example/app/actions/workflows/build.yml/runs?head_sha=topic&per_page=100")
        jq -nc --arg run "$PARENT_RUN" '{total_count: 1, workflow_runs: [{id: ($run | tonumber)}]}' ;;
    # Every Build of a head and all jobs of each, in BUILDS by run. One job a page.
    "api repos/example/app/actions/workflows/build.yml/runs?$HISTORY&per_page=100")
        [[ "$BUILDS" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        jq -c 'del(.[env.PARENT_RUN | select(. != "7")]) | {total_count: (length + (env.UNLISTED // "0" | tonumber)), workflow_runs: [keys[] | {id: tonumber}]}' <<<"$BUILDS" ;;
    "api --paginate repos/example/app/actions/runs/"*"/jobs?filter=all&per_page=100")
        run="${3#*runs/}"
        jq -c --arg run "${run%%/*}" '.[$run] | if . == "outage" then error("HTTP 502") else . end
            | length as $count | if $count == 0 then {total_count: 0, jobs: []}
              else .[] | {total_count: ($count + (env.UNLISTED_JOBS // "0" | tonumber)), jobs: [.]} end' <<<"$BUILDS" ;;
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
    "api repos/example/app/check-runs/"*"/annotations")
        id="${2%/annotations}"
        # Job 61 is another Build's.
        if [[ "${id##*/}" == 61 ]]; then
            [[ "$OTHER" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
            echo "$OTHER"; exit
        fi
        [[ "${NOTES:-}" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        [[ -z "${BEFORE:-}" ]] || echo "$BEFORE"
        jq -e --arg id "${id##*/}" "[.[] | .notes // {} | .[\$id] // empty][0] // [] | ${NOTES:-.}" "$FIXTURES" ;;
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
export GITHUB_REPOSITORY=example/app GITHUB_RUN_ID=7 GITHUB_SHA=abc MAIN=abc
export HISTORY="head_sha=abc" BUILDS='{"7": []}' COVERED=1 PARENT_RUN=7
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

# accept <attempt> <expected: here, local or a reason to refuse>, with RESULT, for the job JOB, and ATTEMPTS
accept() {
    local actual
    : > "$GITHUB_STEP_SUMMARY"; : > "$SLEPT"
    if GITHUB_RUN_ATTEMPT="$1" "$scripts/check-local-pass.sh" "$JOB" > "$work/log" 2>&1; then
        actual=here
        if [[ -s "$GITHUB_STEP_SUMMARY" ]]; then
            actual=local
            grep -qF "did not run on GitHub" "$GITHUB_STEP_SUMMARY"
            grep -qF "::warning" "$work/log"
        fi
    else
        [[ ! -s "$GITHUB_STEP_SUMMARY" ]] || { echo "A refusal must not say that a local run counts." >&2; exit 1; }
        actual="$(cat "$work/log")"
    fi
    echo "$JOB $RESULT in attempt $1, expected $2: ${actual//::error::/}"
    case "$2" in
        here|local) [[ "$actual" == "$2" ]] || exit 1 ;;
        *) [[ "$actual" == *"::error::"*"$2"* ]] || exit 1 ;;
    esac
}
waited() { [[ "$(paste -sd ' ' "$SLEPT")" == "$1" ]] || { echo "It waited '$(paste -sd ' ' "$SLEPT")', not '$1'." >&2; exit 1; }; }
# status <state> [creator id] [creator type] [context]
status() { jq -nc --arg state "$1" --argjson id "${2:-42}" --arg type "${3:-User}" --arg context "${4:-iPhone UI tests (local)}" \
    '{$context, $state, creator: {$id, $type, login: "someone"}, description: "4 passed on iPhone 17, iOS 27.0, with Xcode 27.3.", created_at: "2026-12-22T17:00:00Z"}'; }
# on <commit> <status>…, newest first. NEWEST is the id of the first.
on() { jq -sc --arg sha "$1" --argjson newest "${NEWEST:-100}" '{($sha): (to_entries | map(.value + {id: ($newest - .key)}))}' <<<"${*:2}"; }
export GITHUB_REPOSITORY_OWNER_ID=42 JOB=iphone RESULT=abandoned TREES='{"abc": "tree", "base": "older", "topic": "other"}' STATUSES
STATUSES="$(on abc "$(status success)")"
export ATTEMPTS="iPhone tests never started"
accept 1 local
# GitHub's record decides, not the word the workflow has for it.
for RESULT in cancelled ""; do accept 1 local; done
RESULT=abandoned
grep -qF "4 passed on iPhone 17, iOS 27.0, with Xcode 27.3. Recorded 2026-12-22T17:00:00Z by @someone on abc." "$GITHUB_STEP_SUMMARY"
ATTEMPTS=$'iPhone tests never started\niPhone tests never started again' accept 2 local
# Not repeated in attempt 2, the job is listed there under another id, which has no notes.
phone='.[].jobs[] | select(.name == "iPhone UI tests")'
# As GitHub lists it: with no runner at all, a start in the new attempt, and an end before that.
relisted() { echo "if env.attempt == \"$1\" then ($2) |= (.id = $1 | .runner_name = null | .started_at = \"2099-01-01T00:0$1:00Z\") else . end"; }
EDIT="$(relisted 2 "$phone")" ATTEMPTS=$'iPhone tests never started\niPhone tests never started' accept 2 local
# Passed here, nothing else is asked.
RESULT=success STATUSES=outage ATTEMPTS=outage accept 1 here
# It ran, or was skipped.
EDIT="($phone) |= (.runner_name = \"r\" | .steps = [{}])" accept 1 "say it went without a Mac"
for ended in failure timed_out abandoned; do EDIT="($phone | .conclusion) = \"$ended\"" accept 1 "ended in $ended"; done
EDIT="($phone) |= (.conclusion = \"skipped\" | .runner_name = \"r\")" accept 1 "ended in skipped"
# Skipped, because the checks failed: that attempt says nothing, but one must have lost the job.
skip() { echo "if env.attempt == \"$1\" then ($2) |= (.conclusion = \"skipped\" | .runner_name = null) else . end"; }
twice=$'iPhone tests never started\niPhone tests never started again'
EDIT="$(skip 1 "$phone")" ATTEMPTS="$twice" accept 2 local
EDIT="$(skip 2 "$phone")" ATTEMPTS="$twice" accept 2 local
EDIT="$(skip 1 "$phone")" accept 1 "every attempt skipped the job"
EDIT="$(skip 1 "$phone") | $(skip 2 "$phone")" ATTEMPTS="$twice" accept 2 "every attempt skipped the job"
# Failed once, then lost: the failure stands.
EDIT="if env.attempt == \"1\" then ($phone) |= (.runner_name = \"r\" | .conclusion = \"failure\") else . end" \
    ATTEMPTS=$'iPhone tests never started\niPhone tests never started again' accept 2 "ended in failure"
# Cancelled by hand before any Mac took it, now or in an earlier attempt.
ATTEMPTS="cancelled by hand" accept 1 "does not say that no Mac took the job"
waited ""
ATTEMPTS=$'cancelled by hand\niPhone tests never started' accept 2 "does not say that no Mac took the job"
NOTES='. + [{"message": "The run was canceled by @owner."}]' accept 1 "does not say that no Mac took the job"
NOTES='[]' accept 1 "does not say why the job ended"
waited "5 10 15 30"
NOTES='{"message": "Not Found"}' accept 1 "could not say why the job ended"
BEFORE='[{"message": "The run was canceled by @owner."}]' accept 1 "could not say why the job ended"
NOTES=outage accept 1 "could not say why the job ended"
# GitHub can take a while to list a new attempt's jobs, and to say why one ended.
LATE=1 NOTES='[]' accept 1 local
waited 5
LATE=1 EDIT="if env.attempt == \"2\" then del($phone) | .[].total_count -= 1 else . end" \
    ATTEMPTS=$'iPhone tests never started\niPhone tests never started again' accept 2 local
waited 5
# A record that can't be read, or leaves room for doubt.
ATTEMPTS=outage accept 1 "could not say what attempt 1 did"
ATTEMPTS=$'iPhone tests never started\noutage' accept 2 "could not say what attempt 2 did"
ATTEMPTS=$'blank\niPhone tests never started' accept 2 "could not say what attempt 1 did"
ATTEMPTS="not JSON" accept 1 "could not say what attempt 1 did"
ATTEMPTS="an error" accept 1 "a list of jobs is incomplete"
ATTEMPTS="not found" accept 1 "UI tests: GitHub could not say what attempt 1 did"
EDIT="del($phone)" accept 1 "a list of jobs is incomplete"
EDIT="del($phone) | .[].total_count -= 1" accept 1 "lists 0 jobs named iPhone UI tests"
EDIT="($phone | .status) = \"queued\"" accept 1 "the job has not ended"
for key in runner_name steps id started_at completed_at; do EDIT="del($phone | .$key)" accept 1 "say it went without a Mac"; done
accept "" "Unknown attempt"
accept 0 "Unknown attempt"
# Only a pass counts, only the newest, and only the owner's own.
none="no local pass for this source"
STATUSES='{}' accept 1 "$none"
STATUSES="$(on abc "$(status failure)" "$(status success)")" accept 1 "$none"
STATUSES="$(on abc "$(status success)" "$(status failure)")" accept 1 local
STATUSES="$(on abc "$(status success 42 User "iPhone UI tests")")" accept 1 "$none"
STATUSES="$(on abc "$(status success 41)")" accept 1 "$none"
# A workflow in a pull request that was given leave to write statuses.
STATUSES="$(on abc "$(status success 41898282 Bot)" "$(status success 42 Bot)")" accept 1 "$none"
STATUSES="$(on abc "$(status failure 41)" "$(status success)")" accept 1 local
STATUSES='{"abc": "outage"}' accept 1 "could not say whether the tests passed locally"
STATUSES='{"abc": {"message": "Not Found"}}' accept 1 "could not say whether the tests passed locally"
STATUSES='{"abc": "blank"}' accept 1 "could not say whether the tests passed locally"
for part in id creator.id context; do SAID="del(.abc[].$part)" accept 1 "could not say whether the tests passed locally"; done
LATE=1 SAID='.abc = "outage"' accept 1 local
waited 5
GITHUB_REPOSITORY_OWNER_ID="" accept 1 "Unknown repository owner"
# Tested before it was merged: the pull request's head counts only if merging changed nothing.
STATUSES="$(on topic "$(status success)")"
accept 1 "$none"
TREES='{"abc": "tree", "base": "older", "topic": "tree"}' accept 1 local
# Withdrawn on one of the two commits after it was recorded on the other, and the reverse.
both() { TREES='{"abc": "tree", "base": "older", "topic": "tree"}' STATUSES="$(jq -sc add <<<"$1$2")" accept 1 "$3"; }
both "$(NEWEST=90 on topic "$(status success)")" "$(on abc "$(status failure)")" "$none"
both "$(NEWEST=90 on topic "$(status success)")" "$(on abc "$(status failure 42 User "iphone ui tests (LOCAL)")")" "$none"
both "$(on topic "$(status failure)")" "$(NEWEST=90 on abc "$(status success)")" "$none"
both "$(NEWEST=90 on topic "$(status failure)")" "$(on abc "$(status success)")" local
both "$(on topic "$(status success)")" '{"abc": "blank"}' "could not say whether the tests passed locally"
both '{"topic": "blank"}' "$(on abc "$(status success)")" "could not say whether the tests passed locally"
TREES='{"abc": "tree", "base": "older", "topic": "outage"}' accept 1 "could not describe a parent"
TREES='{"abc": "tree", "base": "older"}' accept 1 "a parent of this commit could not be read"
TREES='{"abc": "outage"}' accept 1 "could not describe this commit"
TREES='{"abc": null}' accept 1 "could not be read"

# What the job did in another Build of the same head. other <job> <conclusion> [runner] [edit]: such a Build
other() { jq -nc --arg name "$1" --arg conclusion "$2" --arg runner "${3-r}" \
    "{\"7\": [], \"6\": [{id: 157806922028, name: \"checks\", status: \"completed\", conclusion: \"failure\", runner_name: \"r\"},
      {id: 157806922028, \$name, status: \"completed\", \$conclusion, runner_name: \$runner, started_at: \"1\", completed_at: \"2\", steps: [{conclusion: \"success\"}]}]} | ${4:-.}"; }
newer='[{"message": "Canceling since a higher priority waiting request for Build-refs/pull/5/merge exists"}, {"message": "The operation was canceled."}]'
# earlier <job>: the rule, asked with $check
earlier() {
    local ended
    for ended in failure timed_out; do BUILDS="$(other "$1" "$ended")" "$check" 1 "the job ran and failed in Build 6"; done
    BUILDS="$(other "$1" success)" "$check" 1 local
    BUILDS="$(other "$1" cancelled "")" "$check" 1 local
    BUILDS="$(other "$1" skipped "")" "$check" 1 local
    BUILDS="$(other "$1" cancelled r '.["6"][1].steps[0].conclusion = "failure"')" "$check" 1 "the job ran and failed in Build 6"
    BUILDS="$(other "$1" cancelled r '.["6"][1].id = 61')" OTHER="$newer" "$check" 1 local
    # Listed again in a later attempt, without its notes.
    BUILDS="$(other "$1" cancelled r '.["6"] |= [.[1] + {id: 62}, .[1] + {id: 61}]')" OTHER="$newer" "$check" 1 local
    BUILDS="$(other "$1" cancelled r '.["6"][1].id = 61')" OTHER='[{"message": "The run was canceled by @owner."}]' "$check" 1 "was stopped"
    BUILDS="$(other "$1" cancelled r '.["6"][1].id = 61')" OTHER='[{"message": "The job has exceeded the maximum execution time of 1h30m0s"}]' "$check" 1 "was stopped"
    BUILDS="$(other "$1" cancelled r '.["6"][1].id = 61')" OTHER=outage "$check" 1 "could not say why the job ended in Build 6"
    BUILDS="$(other "$1" "" r '.["6"][1].status = "in_progress"')" "$check" 1 "still running in Build 6"
    BUILDS="$(other "$1" failure r 'del(.["6"][1].runner_name)')" "$check" 1 "could not list the jobs of Build 6"
    BUILDS="$(other "$1" success)" UNLISTED_JOBS=1 "$check" 1 "could not list the jobs of Build"
    BUILDS='{"7": [], "6": "outage"}' "$check" 1 "could not list the jobs of Build 6"
    UNLISTED=1 "$check" 1 "could not list the Builds"
    BUILDS='{}' "$check" 1 "could not list the Builds"
    BUILDS=outage "$check" 1 "could not list the Builds"
}
check=accept STATUSES="$(on abc "$(status success)")"
earlier "iPhone UI tests"
# Another job's failure is not this one's.
BUILDS="$(other archive failure)" accept 1 local

# The pass is on the parent with the same tree. Build 6 is that commit's own.
parent() { PARENT_RUN=6 BUILDS="$(other "iPhone UI tests" "$1")" STATUSES="$(on topic "$(status success)")" \
    TREES='{"abc": "tree", "base": "older", "topic": "tree"}' accept 1 "$2"; }
parent failure "the job ran and failed in Build 6"
parent success local

# The archive of a pull request. abc is its proposed merge. The recorded iPhone job, renamed, is the lost one.
trees="$TREES"
JOB=archive TREES=outage
pull_request() { GITHUB_EVENT_NAME="${event-pull_request}" HEAD_REPOSITORY="${from-example/app}" PULL_REQUEST=5 HEAD_SHA="${head-topic}" HISTORY="event=pull_request&head_sha=topic" \
    EDIT="(.[].jobs[] | select(.name == \"archive\")).name = \"other\" | (.[].jobs[] | select(.name == \"iPhone UI tests\")).name = \"archive\" | ${CHANGE:-.}" accept "$@"; }
archive='.[].jobs[] | select(.name == "archive")'
pass="$(status success 42 User "Archive (local)")"
STATUSES="$(on abc "$pass")"
pull_request 1 local
ATTEMPTS=$'iPhone tests never started\niPhone tests never started again' pull_request 2 local
RESULT=success STATUSES=outage ATTEMPTS=outage pull_request 1 here
# Main signs what it archived, and a merge group or a manual run is no pull request.
for event in push merge_group workflow_dispatch workflow_run ""; do pull_request 1 "Only a pull request"; done
unset event
for from in other/app ""; do pull_request 1 "from a fork"; done
unset from
STATUSES='{}' pull_request 1 "Run Scripts/record-local-pass.sh --pull-request 5"
STATUSES="$(on abc "$(status success 41 User "Archive (local)")")" pull_request 1 "$none"
STATUSES="$(on abc "$(status success 42 Bot "Archive (local)")")" pull_request 1 "$none"
STATUSES="$(on abc "$(status failure 42 User "Archive (local)")" "$pass")" pull_request 1 "$none"
# Each job needs a pass of its own.
STATUSES="$(on abc "$(status success)")" pull_request 1 "$none"
JOB=iphone TREES='{"abc": "tree", "base": "older", "topic": "other"}' accept 1 "$none"
# Another commit's pass, even with the same tree: what the archive job does depends on the base as well.
for other in topic def; do
    STATUSES="$(on "$other" "$pass")" TREES='{"abc": "tree", "base": "older", "topic": "tree"}' pull_request 1 "$none"
done
check=pull_request
earlier archive
# What happens when the pass comes too late: the archive is lost, `test` fails, the pass is recorded, and
# only `test` runs again. That attempt lists the lost archive once more. So does another after it.
STATUSES='{}' pull_request 1 "$none"
again=$'iPhone tests never started\niPhone tests never started'
CHANGE="$(relisted 2 "$archive")" ATTEMPTS="$again" pull_request 2 local
grep -qF "GitHub gave this job no Mac in 1 attempt(s)" "$GITHUB_STEP_SUMMARY"
CHANGE="$(relisted 2 "$archive") | $(relisted 3 "$archive")" ATTEMPTS="$again"$'\niPhone tests never started' pull_request 3 local
CHANGE="$(relisted 2 "$archive")" ATTEMPTS="$again"$'\niPhone tests never started again' pull_request 3 local
grep -qF "GitHub gave this job no Mac in 2 attempt(s)" "$GITHUB_STEP_SUMMARY"
CHANGE="$(relisted 2 "$archive")" ATTEMPTS=$'cancelled by hand\ncancelled by hand' pull_request 2 "does not say that no Mac took the job"
head="" pull_request 1 "Unknown head"
unset head
CHANGE="$(skip 1 "$archive")" ATTEMPTS="$twice" pull_request 2 local
CHANGE="$(skip 1 "$archive")" pull_request 1 "every attempt skipped the job"
for ended in failure timed_out skipped; do
    CHANGE="($archive) |= (.conclusion = \"$ended\" | .runner_name = \"r\" | .steps = [{}])" pull_request 1 "ended in $ended"
done
CHANGE="if env.attempt == \"1\" then ($archive) |= (.runner_name = \"r\" | .conclusion = \"failure\") else . end" \
    ATTEMPTS=$'iPhone tests never started\niPhone tests never started again' pull_request 2 "ended in failure"
# Cancelled after a Mac took it, then by hand or by a newer commit before one did.
CHANGE="($archive) |= (.runner_name = \"r\" | .steps = [{}])" pull_request 1 "say it went without a Mac"
ATTEMPTS="cancelled by hand" pull_request 1 "does not say that no Mac took the job"
NOTES='[{"message": "Canceling since a higher priority waiting request for Build-refs/pull/5/merge exists"}]' pull_request 1 "does not say that no Mac took the job"
NOTES=outage pull_request 1 "could not say why the job ended"
ATTEMPTS=outage pull_request 1 "could not say what attempt 1 did"
STATUSES='{"abc": "outage"}' pull_request 1 "could not say whether the tests passed locally"
JOB=other accept 1 "Expected iphone or archive"
JOB=iphone TREES="$trees"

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
export ATTEMPTS="iPhone tests never started"
EDIT="$(accepted failure)" restart ": restart"
grep -qxF "run rerun 7 --failed -R example/app" "$RERUNS"
STATUSES="$(on abc "$(status success)")" EDIT="$(accepted failure)" restart ": restart only 72"
grep -qxF "run rerun --job 72 -R example/app" "$RERUNS"
STATUSES="$(on abc "$(status success)")" NOTES='[{"message": "The run was canceled by @owner."}]' EDIT="$(accepted failure)" restart ": restart"
grep -qxF "run rerun 7 --failed -R example/app" "$RERUNS"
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
