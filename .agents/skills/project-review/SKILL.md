---
name: project-review
description: Review a Stagehand diff, branch or proposed pull request for regressions, missing coverage and release risks.
---

# Review a Stagehand change

Identify the requested diff and base. Include uncommitted work when reviewing the current worktree.
If the scope is unclear, check the branch history and working tree before asking.

Trace each changed behaviour to the app, package or tool that depends on it. Prioritise reachable
failures, especially connection downgrades, stale session events, data loss and leaked credentials.
For a change to CI, check what can run with signing secrets and what can publish a build.

Use an independent reviewer when requested. Verify findings against the actual code and the
[relevant checks](../../../CONTRIBUTING.md). A reviewer or tool being unavailable limits the
evidence you can claim. Continue with the checks you can run and report that gap.

For a review, leave the checkout untouched. When asked to fix findings, make the fixes and
recheck the affected paths. Preserve unrelated edits and commit history.

Finish with concrete findings ordered by impact, each with a location, trigger and consequence.
If none remain, say so. Include what you tested and any material gap.
