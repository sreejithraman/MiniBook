# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads one attempt's jobs and prints "restart" when the only failures are jobs GitHub cancelled
# before any machine took them, and the `test` check if a job it waits for was one of them. Anything
# else is a result.
def unstarted: .conclusion == "cancelled" and has("runner_name")
    and (.runner_name == null or .runner_name == "") and .steps == [];
.jobs as $jobs
| ($jobs | any((.name == "checks" or .name == "archive") and unstarted)) as $untestable
| def settled: .conclusion == "success" or .conclusion == "skipped" or unstarted
    or (.name == "test" and .conclusion == "failure" and $untestable);
  if .total_count != ($jobs | length) then "the list of jobs is incomplete"
  elif ($jobs | any(.status != "completed")) then "wait"
  elif ($jobs | any(unstarted) | not) then "no unstarted jobs"
  elif ($jobs | all(settled)) then "restart"
  else "a job ran and failed"
  end
