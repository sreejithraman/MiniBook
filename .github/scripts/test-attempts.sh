#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks when a later attempt of a Build may upload and when a Build is restarted, against what GitHub
# answered for real runs (fixtures/attempts.json: each run and attempt, without the other jobs' steps).
set -euo pipefail
cd "$(dirname "$0")/../.."
scripts="$PWD/.github/scripts"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export PATH="$work:$PATH" FIXTURES="$scripts/fixtures/attempts.json" RERUNS="$work/reruns"

# The rules go by these names.
grep -qxF '    name: Sign and upload to TestFlight' .github/workflows/build.yml
grep -qxF '      - name: Sign and upload the verified archive' .github/workflows/build.yml

# Run 7 of example/app. ATTEMPTS names a recorded answer for each attempt, one a line.
cat > "$work/gh" <<'FAKE'
#!/bin/bash
set -euo pipefail
case "$*" in
    "api repos/example/app/actions/runs/7/attempts/"*"/jobs?per_page=100")
        attempt="${2#*attempts/}"
        answer="$(sed -n "${attempt%%/*}p" <<<"$ATTEMPTS")"
        case "$answer" in
            outage) echo "HTTP 502" >&2; exit 1 ;;
            "not JSON") echo "<html>" ;;
            "an error") echo '{"message":"Not Found","status":"404"}' ;;
            *) jq -e --arg answer "$answer" "${EDIT:-.} | .[\$answer]" "$FIXTURES" ;;
        esac ;;
    "api repos/example/app/git/ref/heads/main --jq .object.sha")
        [[ "$MAIN" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        echo "$MAIN" ;;
    "api -X GET repos/example/app/actions/workflows/build.yml/runs "*"-f branch=$BRANCH -f per_page=50")
        [[ "$RUNS" != outage ]] || { echo "HTTP 502" >&2; exit 1; }
        echo "$RUNS" ;;
    "run rerun 7 --failed -R example/app")
        [[ "${RERUN:-}" != busy ]] || { echo "This workflow is already running" >&2; exit 1; }
        [[ "${RERUN:-}" != refused ]] || { echo "HTTP 403" >&2; exit 1; }
        echo rerun >> "$RERUNS" ;;
    *) echo "unexpected: gh $*" >&2; exit 1 ;;
esac
FAKE
chmod +x "$work/gh"
export GITHUB_REPOSITORY=example/app GITHUB_RUN_ID=7 GITHUB_SHA=abc MAIN=abc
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

# restart <expected decision>, for the run and attempt in the environment
restart() {
    local ran=no
    rm -f "$RERUNS"; : > "$GITHUB_STEP_SUMMARY"
    "$scripts/restart-unstarted.sh" > "$work/log" 2> "$work/errors" || { cat "$work/errors" >&2; exit 1; }
    if [[ -e "$RERUNS" ]]; then ran=yes; fi
    echo "Restart of attempt $ATTEMPT ($EVENT, $BRANCH), expected $1: $(head -1 "$work/log")"
    [[ "$(head -1 "$work/log")" == *"$1"* ]] || exit 1
    [[ "$ran" == "$([[ "$1" == ": restart" ]] && echo yes || echo no)" ]] || { echo "Restarted: $ran" >&2; exit 1; }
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
