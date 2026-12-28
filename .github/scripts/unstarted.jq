# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads one attempt's jobs and prints "restart" when the only failures are jobs GitHub cancelled
# before any machine took them. Anything else is a result. Two jobs do no work of their own: `test`,
# and the one that accepts the iPhone tests. If a job they need, as listed in build.yml, was never
# started, their failure only says so. Starting the iPhone job again costs another wait, so once the
# iPhone tests are accepted without it, this prints "restart only <id>" for the job that is missing. If
# nothing else is, it prints "accept <id>" for the job to start instead should there be a local pass by now.
# For a pull request, `test` itself accepts a lost archive, and starting that again would undo it.
def unstarted: .conclusion == "cancelled" and has("runner_name")
    and (.runner_name == null or .runner_name == "") and .steps == [];
def accepts: .name == "Accept the iPhone UI tests";
.jobs as $all
| ($all | any((.name == "checks" or .name == "archive") and unstarted)) as $reported
| ($all | any(.name == "iPhone UI tests" and unstarted)) as $lost
| ($lost and ($all | any(accepts and .conclusion == "success"))) as $accepted
| ($all | any(.name == "iPhone UI tests" and .conclusion == "skipped")) as $skipped
# Only a pull request skips the iPhone job and still passes.
| ($skipped and ($all | any(.name == "test" and .conclusion == "success"))) as $tested
# Without the checks main skips the iPhone job too, and that is no result either.
| ($skipped and ($all | any(.name == "checks" and unstarted))) as $held
| ($all | map(select(
    (.name == "test" and .conclusion == "failure" and $reported)
    or (accepts and .conclusion == "failure" and ($lost or $held))
    or (.name == "archive" and unstarted and $tested)
    or (.name == "iPhone UI tests" and $accepted) | not))) as $jobs
| ($jobs | map(select(unstarted))) as $missing
| if .total_count != ($all | length) then "the list of jobs is incomplete"
  elif ($all | any(.status != "completed")) then "wait"
  elif $missing == [] then "no unstarted jobs"
  elif ($jobs | all(.conclusion == "success" or .conclusion == "skipped" or unstarted) | not) then "a job ran and failed"
  elif $accepted and ($missing | length) == 1 then "restart only \($missing[0].id)"
  elif ($missing | map(.name)) == ["iPhone UI tests"] and ($all | any(accepts and .conclusion == "failure"))
  then "accept \($all[] | select(accepts) | .id)"
  else "restart"
  end
