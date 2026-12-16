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
