# MiniBook

Take implementation work through verification. Choose the approach, experiment, refactor across
modules and update callers, tests and docs as needed. Make reversible decisions yourself. Respect
read-only requests and preserve other people's changes.

## Build and test

- Keep simulator builds and local tests usable from a clean checkout with the
  [documented tools](README.md#building). They need no maintainer account, signing key or real Mac
  to connect to.
- Edit `Package.swift` for module dependencies and `project.yml` for the app. Generate the Xcode
  project with `Scripts/bootstrap.sh`. Use the host's device tools and
  [simulated sessions](Docs/testing.md#launch-arguments). Never erase a device to clear app state.
- On a Mac, start with `Scripts/test.sh --filter <suite-or-test>`. Expand to the
  [checks affected by the change](CONTRIBUTING.md#choosing-checks). Report what passed and any gaps.
- For a pull request of the owner's that needs a Mac, record a
  [local pass](CONTRIBUTING.md#when-github-has-no-mac) while it is a draft, then mark it ready.
- If people using the app will notice a change, add it to [CHANGELOG.md](CHANGELOG.md), which becomes
  the TestFlight notes. Otherwise put `Changelog: none` on its own line in the pull request
  description. Check the [release branch and version](Docs/releases.md#work-on-two-versions)
  before choosing a PR base or changelog section.
- While two versions are active, target `main` for current-release fixes and shared tooling,
  skills and documentation, then merge them forward by PR into `next/X.Y.Z`. Target
  `next/X.Y.Z` directly for next-version features.
- For shared behaviour see [design decisions](Docs/architecture.md). For undocumented Mac
  behaviour follow the [protocol investigation guide](Docs/testing.md#protocol-investigations).
  Review changes against the [contributor checks](CONTRIBUTING.md#reviewing-a-change).

## Working safely

- Open pull requests only against `sreejithraman/MiniBook` unless the user explicitly requests
  another repository. Verify the target owner and repository before creating the PR. If a tool
  cannot confirm the destination, use one that lets you specify it explicitly.
- Keep public project URLs, credits and licences. Keep secrets, private machine details and raw
  captures out of Git, logs and replies. Local settings belong in the ignored `.env`.
- Use assigned resources. For real connections follow [live testing](.agents/skills/live-testing/SKILL.md).
- Leave local work in the worktree unless delivery was requested. A requested PR includes its
  commits and topic branch push. A push to `main` can trigger [TestFlight](.agents/skills/release/SKILL.md).
  Confirm unrequested publication, spending, access changes or destructive actions first.
