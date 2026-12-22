# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads one attempt's jobs and prints "restart" when the only failures are jobs GitHub cancelled
# before any machine took them. Anything else is a result. The `test` check does no work of its own:
# if a job it needs, as listed in build.yml, was never started, its failure only says so.
def unstarted: .conclusion == "cancelled" and has("runner_name")
    and (.runner_name == null or .runner_name == "") and .steps == [];
.jobs as $all
| ($all | any((.name == "checks" or .name == "archive") and unstarted)) as $reported
| ($all | map(select((.name == "test" and .conclusion == "failure" and $reported) | not))) as $jobs
| if .total_count != ($all | length) then "the list of jobs is incomplete"
  elif ($all | any(.status != "completed")) then "wait"
  elif ($jobs | any(unstarted) | not) then "no unstarted jobs"
  elif ($jobs | all(.conclusion == "success" or .conclusion == "skipped" or unstarted)) then "restart"
  else "a job ran and failed"
  end
