# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads the jobs of each attempt of a Build, in order, and prints the id of every job named $job that
# GitHub gave up on. Fails with the reason if any of them did anything else, and with status 2 if GitHub
# doesn't say yet: it can take seconds to list the jobs of a new attempt. A lost job that wasn't repeated
# is listed again in the next attempt under a new id, without its notes and with a new start, but with the
# end it had, before that start. An attempt that skipped the job, as when its checks fail, says nothing
# about it.
def untold: halt_error(2);
map(
    if (.jobs | type) != "array" or .total_count != (.jobs | length) then "a list of jobs is incomplete" | untold else . end
    | [.jobs[] | select(.name == $job)]
    | if length != 1 then "an attempt lists \(length) jobs named \($job)" | untold else .[0] end
    | if .status != "completed" then "the job has not ended" | untold else . end
    | if .conclusion == "skipped" and has("runner_name") and (.runner_name == null or .runner_name == "") and .steps == [] then empty
      elif .conclusion == "cancelled" and has("runner_name")
          and (.runner_name == null or .runner_name == "") and .steps == []
          and (.id | type) == "number" and (.started_at | type) == "string" and (.completed_at | type) == "string"
      then . else "GitHub's record of the job doesn't say it went without a Mac (it ended in \(.conclusion))" | halt_error(1) end
)
| if . == [] then "every attempt skipped the job" | halt_error(1) else . end
| reduce .[] as $lost ([]; if any(.[]; .completed_at == $lost.completed_at) then . else . + [$lost] end)
| .[].id
