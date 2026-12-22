#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
#   upload-unused.sh <run id> <attempts>
#
# Succeeds only if GitHub's record shows that none of the run's first <attempts> attempts started an
# upload. All attempts of a run share one build number, which Apple accepts once. Says why otherwise.
set -euo pipefail
run="$1" attempts="$2"
[[ "$run" =~ ^[1-9][0-9]*$ && "$attempts" =~ ^[0-9]+$ ]] || { echo "Expected a run and a number of attempts."; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
for (( attempt = 1; attempt <= attempts; attempt++ )); do
    jobs="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run/attempts/$attempt/jobs?per_page=100")" \
        || { echo "GitHub could not say what attempt $attempt did."; exit 1; }
    answer="$(jq -r -f "$here/upload-unused.jq" <<<"$jobs")" \
        || { echo "GitHub's record of attempt $attempt could not be read."; exit 1; }
    [[ "$answer" == unused ]] || { echo "Attempt $attempt may have used this build number: ${answer:-no answer}."; exit 1; }
done
