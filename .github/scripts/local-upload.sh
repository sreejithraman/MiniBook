#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   local-upload.sh <commit> <run number>
#
# Prints "used <id>" if Scripts/local-testflight.sh recorded an upload of this run's build number,
# "delivered <id>" once its notes reached testers, or nothing. The id is the first record's. A later state
# never frees a number. Fails if GitHub can't say.
set -euo pipefail
owner="${GITHUB_REPOSITORY_OWNER_ID:-$(gh api "repos/$GITHUB_REPOSITORY" --jq .owner.id)}"
[[ "$owner" =~ ^[1-9][0-9]*$ && "$2" =~ ^[1-9][0-9]*$ ]] || { echo "Unknown owner or run." >&2; exit 1; }
# Only the owner's records count. One whose text is unclear counts against every build of the commit.
gh api --paginate "repos/$GITHUB_REPOSITORY/commits/$1/statuses?per_page=100" | jq -rs --argjson owner "$owner" --arg build "Build $(($2 + 3))" '
    if length == 0 or any(type != "array") then error("unreadable statuses") else add end
    | map(if (.context | type) != "string" then error("unreadable status") else . end
        | select(.context | ascii_downcase == "testflight upload (local)")
        | if (.id | type) != "number" or (.creator.id | type) != "number" then error("unreadable status") else . end
        | select(.creator.type == "User" and .creator.id == $owner)
        | select(.description == $build or ((.description // "") | test("^Build [1-9][0-9]*$") | not)))
    | if . == [] then empty
      else "\(if any(.state == "success" and .description == $build) then "delivered" else "used" end) \(min_by(.id).id)" end'
