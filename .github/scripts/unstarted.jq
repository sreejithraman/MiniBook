# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads one attempt's jobs and prints "restart" when the only failures are jobs GitHub cancelled
# before any machine took them, and the `test` check that reported them. Anything else is a result.
def unstarted: .conclusion == "cancelled" and (.runner_name // "") == "" and (.steps | length) == 0;
def settled: .conclusion == "success" or .conclusion == "skipped" or unstarted
    or (.name == "test" and .conclusion == "failure");
.jobs as $jobs
| if ($jobs | any(.status != "completed")) then "wait"
  elif ($jobs | any(unstarted) | not) then "no unstarted jobs"
  elif ($jobs | all(settled)) then "restart"
  else "a job ran and failed"
  end
