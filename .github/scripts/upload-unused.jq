# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0

# Reads one attempt's jobs and prints "unused" only when they show that the attempt never started the
# step that sends its build number to Apple. Anything else, including a record that doesn't say, is a
# reason to refuse. The names are those in build.yml; test-attempts.sh checks that they match.
def untaken: has("runner_name") and (.runner_name == null or .runner_name == "") and .steps == [];
.jobs as $jobs
| [$jobs[]? | select(.name == "Sign and upload to TestFlight")] as $uploads
| [$uploads[0].steps[]? | select(.name == "Sign and upload the verified archive")] as $sends
| if ($jobs | type) != "array" or .total_count != ($jobs | length) then "its list of jobs is incomplete"
  elif ($uploads | length) != 1 then "it lists \($uploads | length) upload jobs"
  elif $uploads[0].status != "completed" then "its upload job has not ended"
  # Never reached, or given up on before a machine took it.
  elif ($uploads[0] | untaken and (.conclusion == "skipped" or .conclusion == "cancelled")) then "unused"
  # It ran, and stopped or was superseded before that step.
  elif ($sends | length) == 1 and $sends[0].status == "completed" and $sends[0].conclusion == "skipped" then "unused"
  else "its upload may have started"
  end
