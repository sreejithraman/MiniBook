# MiniBook

Take implementation work through verification. Choose the approach, experiment, refactor across
modules and update callers, tests and docs as needed. Make reversible decisions yourself. Respect
read-only requests and preserve other people's changes.

## Build and test

- Keep simulator builds and local tests usable from a clean checkout with the
  [documented tools](README.md#building). They need no maintainer account, signing key or real Mac
  to connect to.
- Edit `Package.swift` for module dependencies and `project.yml` for the app. Generate the Xcode
  project with `Scripts/bootstrap.sh`. Use the host's device tooling and simulated sessions.
- On a Mac, start with `Scripts/test.sh --filter <suite-or-test>`. Expand to the
  [checks affected by the change](CONTRIBUTING.md#choosing-checks). Report what passed and any gaps.
- If people using the app will notice a change, add it to [CHANGELOG.md](CHANGELOG.md), which becomes
  the TestFlight notes. Otherwise put `Changelog: none` on its own line in the pull request
  description. [CI checks this](Docs/testflight.md#what-to-test).
- Consult the [architecture](Docs/architecture.md), [coding guide](Docs/coding-guide.md),
  [test guide](Docs/testing.md) and [skills](.agents/skills) as needed. A change to
  `RemoteDesktopCore` can affect `Packages/`, `App/` and `Tools/`.

## Working safely

- Open pull requests only against `sreejithraman/MiniBook` unless the user explicitly requests
  another repository. Verify the target owner and repository before creating the PR. If a tool
  cannot confirm the destination, use one that lets you specify it explicitly.
- Keep public project URLs, credits and licences. Keep secrets, private machine details and raw
  captures out of Git, logs and replies. Local settings belong in the ignored `.env`.
- Use assigned resources. For real connections follow [live testing](.agents/skills/live-testing/SKILL.md).
- Leave local work in the worktree unless delivery was requested. A requested PR includes its
  commits and topic branch push. A push to `main` can trigger [TestFlight](Docs/testflight.md).
  Confirm unrequested publication, spending, access changes or destructive actions first.
