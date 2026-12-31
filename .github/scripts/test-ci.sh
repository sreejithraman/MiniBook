#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

git init -q
mkdir -p Docs App Packages
touch Packages/source.swift
git add Packages
base="$(git write-tree)"
check_scope() {
    git add -A
    actual="$("$root/.github/scripts/pr-scope.sh" "$base" "$(git write-tree)")"
    echo "Expected $1, selected $actual"
    [[ "$actual" == "$1" ]]
}
touch Docs/guide.md README.md
check_scope docs
touch App/View.swift
check_scope app
mv Packages/source.swift Docs/example.swift
check_scope full
touch Packages/source.swift project.yml
check_scope full


# Scripts/test.sh runs every package test with no live host, and fails when swift test does.
mkdir Scripts
cp "$root/Scripts/test.sh" Scripts/
cat > Scripts/swift <<'FAKE'
#!/bin/bash
[[ "$*" == test && -z "${MINIBOOK_TEST_HOST:-}" ]] || exit 1
echo "$SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH"
FAKE
chmod +x Scripts/swift
export PATH="$work/Scripts:$PATH"
unset SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH
[[ "$(MINIBOOK_TEST_HOST=unused Scripts/test.sh)" == 10 ]]
[[ "$(SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=2 Scripts/test.sh)" == 2 ]]
printf '#!/bin/bash\nexit 1\n' > Scripts/swift
if Scripts/test.sh; then
    echo "A failed suite must fail the tests." >&2
    exit 1
fi

# Restart only jobs that GitHub cancelled before they ran anything.
job() { jq -nc --arg name "$1" --arg conclusion "$2" --arg runner "${3:-}" \
    '{name:$name, status:"completed", conclusion:$conclusion, runner_name:$runner,
      steps:(if $runner == "" then [] else [{name:"Set up job"}] end)}'; }
decide() { jq -s '{total_count:length, jobs:.}' | jq -r -f "$root/.github/scripts/unstarted.jq"; }
expect() { actual="$(decide)"; echo "Expected $1, decided $actual"; [[ "$actual" == "$1" ]]; }
{ job checks success runner; job archive cancelled; job test failure runner; job iphone skipped; } | expect restart
{ job checks success runner; job archive success runner; job test success runner; job iphone cancelled; } | expect restart
{ job checks cancelled; job archive skipped; job test failure runner; job iphone skipped; } | expect restart
# A pull request accepted `test` without the archive GitHub lost. Starting it again would undo that.
{ job checks success runner; job archive cancelled; job "test" success runner; job "iPhone UI tests" skipped; } \
    | expect "no unstarted jobs"
# A draft's archive is skipped, not lost.
{ job checks success runner; job archive skipped; job "test" failure runner; } | expect "no unstarted jobs"
# The checks of main were lost, so everything after them had nothing to go on.
{ job checks cancelled; job archive skipped; job "test" failure runner; job "iPhone UI tests" skipped
  job "Accept the iPhone UI tests" failure runner; } | expect restart
{ job checks failure runner; job archive skipped; job "test" failure runner; job "iPhone UI tests" skipped
  job "Accept the iPhone UI tests" failure runner; } | expect "no unstarted jobs"
grep -qxF '    needs: [checks, archive]' "$root/.github/workflows/build.yml"
# `test` waits for checks and the archive, not for iPhone, so here it failed for a reason of its own.
{ job checks success runner; job archive success runner; job test failure runner; job iphone cancelled; } \
    | expect "a job ran and failed"
{ job checks success runner; job archive cancelled; job packages failure runner
  job test failure runner; } | expect "a job ran and failed"
{ job checks failure runner; job archive cancelled; job test failure runner; } | expect "a job ran and failed"
# The one Mac job ran and its package tests failed: a result, not something to start again.
{ job checks success runner; job archive failure runner; job test failure runner; } | expect "no unstarted jobs"
# A job cancelled after it started, as by its time limit, is a result.
{ job checks success runner; job packages cancelled runner; job test failure runner; } \
    | expect "no unstarted jobs"
{ job checks success runner; job test success runner; } | expect "no unstarted jobs"
{ job checks success runner; job archive cancelled; job packages cancelled runner
  job test failure runner; } | expect "a job ran and failed"
{ job checks success runner; job archive cancelled; job packages timed_out runner
  job test failure runner; } | expect "a job ran and failed"
# GitHub names no runner as null or as nothing. A record without the runner or the steps says nothing.
{ job archive cancelled; job test failure runner; } | jq -c 'if .name == "archive" then .runner_name = null end' \
    | expect restart
for field in runner_name steps; do
    { job archive cancelled; job test failure runner; } | jq -c "del(.$field)" | expect "no unstarted jobs"
done
{ job archive cancelled; } | jq -s '{total_count:2, jobs:.}' | jq -r -f "$root/.github/scripts/unstarted.jq" \
    | grep -Fx "the list of jobs is incomplete"
{ job checks success runner; job packages cancelled; } \
    | jq -c 'if .name == "checks" then .status = "in_progress" end' | expect wait

# The Macs run steps with /bin/bash 3.2, where a failed bare [[ ]] or (( )) does not stop `set -e`.
# Everything a Mac may run must make each such check exit by itself: every script but these checks,
# which run on Ubuntu.
scripts=()
for script in "$root"/Scripts/*.sh "$root"/.github/scripts/*.sh; do
    case "${script##*/}" in test-ci.sh|test-delivery.sh) continue ;; esac
    scripts+=("$script")
done
"$root/.github/scripts/bare-tests.sh" "$root/.github/workflows/build.yml" \
    "$root/.github/actions/xcode/action.yml" "${scripts[@]}"
cat > guarded.yml <<'YAML'
on: push
jobs:
  mac:
    runs-on: xcode-27
    steps:
      - name: Not a script [[ "$x" == y ]]
        run: |
          [[ "$x" == y ]] || { echo "::error::x is $x"; exit 1; }
          if [[ "$x" == y ]]; then echo y; fi
          [[ -n "$x" ]] && echo set
          [[ "$x" == y &&
             "$z" == w ]] || exit 1
          [[ "$x" == y ]] \
            || exit 1
      - run: (( 1 + 1 == 2 )) || exit 1
YAML
"$root/.github/scripts/bare-tests.sh" guarded.yml
cat > bare.yml <<'YAML'
on: push
jobs:
  mac:
    steps:
      - run: |
          echo start
          [[ "$x" == y ]]
YAML
cat > bare-arithmetic.yml <<'YAML'
on: push
jobs:
  mac:
    steps:
      - run: (( count > 0 ))
YAML
cat > bare.sh <<'SHELL'
#!/bin/bash
set -e
for x in a; do [[ "$x" == b ]]; done
SHELL
for fixture in bare.yml bare-arithmetic.yml bare.sh; do
    # Quietly: its report would show as an error annotation on the run.
    if "$root/.github/scripts/bare-tests.sh" "$fixture" >/dev/null 2>&1; then
        echo "The bare check in $fixture must be reported." >&2
        exit 1
    fi
    echo "Reported the bare check in $fixture."
done
