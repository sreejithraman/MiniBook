# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads the jobs of each attempt of a Build, in order, and prints the id of every iPhone job GitHub
# gave up on. Fails with the reason if any of them did anything else, and with status 2 if GitHub
# doesn't say yet: it can take seconds to list the jobs of a new attempt. A job that wasn't repeated
# is listed again in the next attempt, under a new id but with the times it had.
def untold: halt_error(2);
map(
    if (.jobs | type) != "array" or .total_count != (.jobs | length) then "a list of jobs is incomplete" | untold else . end
    | [.jobs[] | select(.name == "iPhone UI tests")]
    | if length != 1 then "an attempt lists \(length) iPhone jobs" | untold else .[0] end
    | if .status != "completed" then "the job has not ended" | untold else . end
    | if .conclusion == "cancelled" and has("runner_name")
          and (.runner_name == null or .runner_name == "") and .steps == []
          and (.id | type) == "number" and (.started_at | type) == "string" and (.completed_at | type) == "string"
      then . else "GitHub's record of the job doesn't say it went without a Mac (it ended in \(.conclusion))" | halt_error(1) end
)
| reduce .[] as $job ([]; if any(.[]; .started_at == $job.started_at and .completed_at == $job.completed_at) then . else . + [$job] end)
| .[].id
