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

