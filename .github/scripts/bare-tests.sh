#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Lists `[[ … ]]` and `(( … ))` commands that stand alone as a check, in shell scripts and in the
# run blocks of workflows and actions, and fails if there are any. The Macs run steps with
# /bin/bash 3.2, which does not stop a `set -e` script when such a command fails, so a check
# written that way passes whatever it finds. Write `[[ … ]] || { echo "::error::…"; exit 1; }`.
#
#   .github/scripts/bare-tests.sh <file>…
set -euo pipefail

found=0
for file in "$@"; do
    # Each file becomes one logical line per command line: continuations joined, comments dropped.
    # In YAML, only the lines of run blocks count.
    while IFS=$'\t' read -r line text; do
        echo "$file:$line: $text"
        found=1
    done < <(awk -v yaml="$([[ "$file" == *.yml || "$file" == *.yaml ]] && echo 1 || echo 0)" '
        function indent(s) { match(s, /^ */); return RLENGTH }
        function check(n, s,    parts, i, p, rest) {
            # Split on ";" and on "then", "do", "else" so each command is seen alone.
            gsub(/(^|[;{]|[[:space:]])(then|do|else)[[:space:]]/, ";", s)
            split(s, parts, ";")
            for (i in parts) {
                p = parts[i]
                sub(/^[[:space:]]+/, "", p)
                if (p ~ /^\[\[ /) { rest = p; sub(/^.* \]\]/, "", rest) }
                else if (p ~ /^\(\( /) { rest = p; sub(/^.* \)\)/, "", rest) }
                else continue
                sub(/^[[:space:]]+/, "", rest)
                if (rest !~ /^(\|\||&&)/) print n "\t" p
            }
        }
        {
            raw = $0
            if (yaml) {
                if (inrun && raw !~ /^[[:space:]]*$/ && indent(raw) <= runindent) inrun = 0
                if (!inrun) {
                    if (raw ~ /^[[:space:]]*(- )?run: *[|>][-+]?[[:space:]]*$/) {
                        inrun = 1; runindent = indent(raw); sub(/- /, "  ", raw); runindent = indent(raw)
                    } else if (raw ~ /^[[:space:]]*(- )?run: *[^|>[:space:]]/) {
                        sub(/^[[:space:]]*(- )?run: */, "", raw); check(NR, raw)
                    }
                    next
                }
            }
            if (raw ~ /^[[:space:]]*#/) next
            if (pending != "") { raw = pending " " raw; start = pendingline } else start = NR
            # A command goes on after a backslash, after a trailing && || or |, and inside [[ ]].
            opens = gsub(/\[\[/, "[[", raw); closes = gsub(/\]\]/, "]]", raw)
            if (raw ~ /\\$/ || raw ~ /(&&|\|\||\|)[[:space:]]*$/ || opens > closes) {
                sub(/\\$/, "", raw); pending = raw; pendingline = start; next
            }
            pending = ""
            check(start, raw)
        }' "$file")
done
if [[ $found == 1 ]]; then
    echo "::error::A failed bare [[ ]] or (( )) does not stop /bin/bash 3.2. Add || { echo \"::error::…\"; exit 1; }." >&2
    exit 1
fi
