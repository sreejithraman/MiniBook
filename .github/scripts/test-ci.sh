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
[[ "$*" == test && -z "${MINIBOOK_TEST_HOST:-}" ]] && echo "all tests"
FAKE
chmod +x Scripts/swift
export PATH="$work/Scripts:$PATH" SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1
[[ "$(MINIBOOK_TEST_HOST=unused Scripts/test.sh)" == "all tests" ]]
printf '#!/bin/bash\nexit 1\n' > Scripts/swift
if Scripts/test.sh; then
    echo "A failed suite must fail the tests." >&2
    exit 1
fi

# With --cache, xcodebuild tests the package, not the app project, against the given cache.
cat > Scripts/xcodebuild <<'FAKE'
#!/bin/bash
[[ -z "${MINIBOOK_TEST_HOST:-}" && "$TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH" == 1 ]] || exit 1
[[ " $* " == *" test -scheme MiniBookLibraries-Package "* && " $* " == *" COMPILATION_CACHE_CAS_PATH=/cas -quiet "* ]] && echo "package tests"
FAKE
chmod +x Scripts/xcodebuild
[[ "$(MINIBOOK_TEST_HOST=unused Scripts/test.sh --cache /cas -quiet)" == "package tests" ]]
if Scripts/test.sh --cache cas 2>/dev/null; then
    echo "The cache must be an absolute path." >&2
    exit 1
fi
mkdir MiniBook.xcodeproj
if Scripts/test.sh --cache /cas 2>/dev/null; then
    echo "xcodebuild must not test the app project in place of the package." >&2
    exit 1
fi
rmdir MiniBook.xcodeproj

# Restart only jobs that GitHub cancelled before they ran anything.
job() { jq -nc --arg name "$1" --arg conclusion "$2" --arg runner "${3:-}" \
    '{name:$name, status:"completed", conclusion:$conclusion, runner_name:$runner,
      steps:(if $runner == "" then [] else [{name:"Set up job"}] end)}'; }
decide() { jq -s '{jobs:.}' | jq -r -f "$root/.github/scripts/unstarted.jq"; }
expect() { actual="$(decide)"; echo "Expected $1, decided $actual"; [[ "$actual" == "$1" ]]; }
{ job checks success runner; job archive success runner; job packages cancelled
  job test failure runner; job iphone skipped; } | expect restart
{ job checks success runner; job archive cancelled; job packages failure runner
  job test failure runner; } | expect "a job ran and failed"
{ job checks failure runner; job archive cancelled; job test failure runner; } | expect "a job ran and failed"
# A job cancelled after it started, as by its time limit, is a result.
{ job checks success runner; job packages cancelled runner; job test failure runner; } \
    | expect "no unstarted jobs"
{ job checks success runner; job test success runner; } | expect "no unstarted jobs"
{ job checks success runner; job archive cancelled; job packages cancelled runner
  job test failure runner; } | expect "a job ran and failed"
{ job checks success runner; job archive cancelled; job packages timed_out runner
  job test failure runner; } | expect "a job ran and failed"
jq -n '{jobs:[{name:"archive", status:"completed", conclusion:"cancelled", runner_name:null, steps:null},
    {name:"test", status:"completed", conclusion:"failure", runner_name:"r", steps:[{}]}]}' \
    | jq -r -f "$root/.github/scripts/unstarted.jq" | grep -Fx restart
{ job checks success runner; job packages cancelled; } \
    | jq -c 'if .name == "checks" then .status = "in_progress" end' | expect wait
