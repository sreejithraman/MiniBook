#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Shared by the scripts that do Build's work on this Mac. Source it from the root of the repository, after
# defining fail. It sets repository and api, and check_out sets work, xcode and version.
repository="${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')}"
api="repos/$repository"

require_owner() {
    owner="$(gh api "$api" --jq .owner.id)" || fail "GitHub does not show $repository"
    [[ "$(gh api user --jq .id)" == "$owner" ]] || fail "only the owner of $repository can do this"
}

# Without this shell's settings: some change what is built, or reach the tests.
clean() { (cd "$work/source" && env -i HOME="$HOME" USER="$USER" PATH="$PATH" TMPDIR="$work" ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} "$@"); }

# check_out <commit>: a clean checkout in a folder that goes away again, and an Xcode Build may use.
check_out() {
    local why
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    git clone --quiet --shared --template= --no-checkout . "$work/source"
    git -C "$work/source" checkout --quiet --detach "$1"

    # As strict as Build about Xcode, which must also stay the same one until the end.
    DEVELOPER_DIR="$(clean xcode-select -p)" || fail "no Xcode is selected"
    export DEVELOPER_DIR
    xcode="$(clean xcodebuild -version | tr '\n' ' ')" || fail "no Xcode is selected"
    [[ "$xcode" =~ ^"Xcode "([0-9.]+)" Build version "([0-9A-Za-z]+)" "$ ]] || fail "this is no Xcode to use: $xcode"
    version="${BASH_REMATCH[1]}" xcode="${BASH_REMATCH[2]}"
    why="$(.github/scripts/stable-xcode.sh "${DEVELOPER_DIR%/Contents/Developer}" "$version" "$xcode")" || fail "Build uses a stable Xcode 27.1 or later. $why"
}

# archive_and_test <build number> <app or full>: Build's archive job. Says in passed what it did.
# shellcheck disable=SC2034
archive_and_test() {
    local count
    echo "==> Archiving"
    clean .github/scripts/archive.sh "$1" || fail "the archive failed"
    clean Scripts/sync-string-catalogs.py --check || fail "the string catalogs don't match the source"
    passed="Archive and string catalogs passed"
    if [[ "$2" == full ]]; then
        echo "==> Testing the packages"
        clean Scripts/test.sh 2>&1 | tee "$work/tests.log" || fail "the package tests failed"
        count="$(sed -nE 's/^.*Test run with ([0-9]+) tests? .*passed after.*$/\1/p' "$work/tests.log" | awk '{ sum += $1 } END { print sum + 0 }')"
        (( count > 0 )) || fail "the package tests don't say how many passed"
        passed="Archive, string catalogs and $count package tests passed"
    fi
}

# unchanged <commit>: fails unless the checkout still holds just that.
unchanged() {
    local changes
    [[ "$(git -C "$work/source" rev-parse HEAD)" == "$1" ]] || fail "the checkout moved while it was tested"
    # By the repository's own .gitignore alone.
    changes="$(git -C "$work/source" -c core.excludesFile=/dev/null status --porcelain --untracked-files=all)" || fail "the checkout can't be compared with the commit"
    [[ -z "$changes" ]] || fail "the checkout changed while it was tested"
}
