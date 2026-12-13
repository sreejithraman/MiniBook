#!/bin/bash
# Copyright © 2026 Stagehand contributors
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

# Apply the same filters to a sample test ID from every module without needing Xcode.
mkdir Scripts
cp "$root/Scripts/test.sh" Scripts/
printf '%s\n' "$root"/Packages/*/Tests/*Tests | sed 's|.*/||;s/$/.sample()/' > modules
echo 'NewTests.sample()' >> modules
cat > Scripts/swift <<'FAKE'
#!/bin/bash
set -eu
[[ "$1" == test && -z "${STAGEHAND_TEST_HOST:-}" ]]
case "$2" in
    --filter) grep -E "$3" modules ;;
    --skip)   grep -Ev "$3" modules ;;
    *) exit 1 ;;
esac
FAKE
chmod +x Scripts/swift
export PATH="$work/Scripts:$PATH" SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1
export STAGEHAND_TEST_HOST=unused
for group in apple app network; do
    Scripts/test.sh --group "$group" > "$group.tests"
done
grep -Fx 'ARDProtocolTests.sample()' apple.tests
grep -Fx 'StagehandKitTests.sample()' app.tests
grep -Fx 'NewTests.sample()' network.tests
sort modules > expected
sort apple.tests app.tests network.tests | diff -u expected -
if Scripts/test.sh --group unknown; then
    echo "An unknown group must fail." >&2
    exit 1
fi
printf '#!/bin/bash\nexit 1\n' > Scripts/swift
if Scripts/test.sh --group app; then
    echo "A failed suite must fail its group." >&2
    exit 1
fi
