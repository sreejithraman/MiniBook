# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads one attempt's jobs and prints "restart" when the only failures are jobs GitHub cancelled
# before any machine took them, and the `test` check if it failed for want of the archive. Anything
# else is a result.
def unstarted: .conclusion == "cancelled" and has("runner_name")
    and (.runner_name == null or .runner_name == "") and .steps == [];
.jobs as $jobs
| ($jobs | any(.name == "archive" and unstarted)) as $unarchived
| def settled: .conclusion == "success" or .conclusion == "skipped" or unstarted
    or (.name == "test" and .conclusion == "failure" and $unarchived);
  if .total_count != ($jobs | length) then "the list of jobs is incomplete"
  elif ($jobs | any(.status != "completed")) then "wait"
  elif ($jobs | any(unstarted) | not) then "no unstarted jobs"
  elif ($jobs | all(settled)) then "restart"
  else "a job ran and failed"
  end
