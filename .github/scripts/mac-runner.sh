#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Prints the runner labels for the Mac jobs: mac=<label> and archive=<label>.
# MINIBOOK_MAC_RUNNER (a repository variable) moves them off GitHub's xcode-27 Macs, except:
# - a pull request from a fork, by default only: a fork's pull request runs its own copy of this
#   script, so only fork approval and the runner's own settings can keep it off that runner;
# - the archive of a build that may be signed, whose Xcode must match the hosted signing Mac.
set -euo pipefail
hosted=xcode-27
mac="${MINIBOOK_MAC_RUNNER:-$hosted}"
if [[ "$GITHUB_EVENT_NAME" == pull_request && "$HEAD_REPOSITORY" != "$GITHUB_REPOSITORY" ]]; then
    mac=$hosted
fi
archive=$hosted
if [[ "$GITHUB_EVENT_NAME" == pull_request || "$GITHUB_EVENT_NAME" == merge_group ]]; then
    archive=$mac
fi
printf 'mac=%s\narchive=%s\n' "$mac" "$archive"
