# Contributing to MiniBook

Start with the [build instructions](README.md#building). A focused change can include the refactor,
tests, tooling and documentation needed to make it work. Follow the [coding guide](Docs/coding-guide.md)
where it helps, and explain any decision that changes a public contract or a user's data.

## Choosing checks

Start with a check that would fail if the change were wrong. For a bug, capture the failure in a
regression test when practical. Expand coverage to the callers and platforms that could regress.

| Change | Useful evidence |
|---|---|
| One module | Run the affected tests on a Mac, e.g. `Scripts/test.sh --filter SwiftSRTPTests`. Use a test name for a narrower check. |
| Shared API, session behaviour or build graph | Run `Scripts/test.sh` and build affected clients, including `swift build --product minibookctl` when it consumes the change. |
| UI or interaction | Exercise the affected flow with simulated data. Check the sizes, input modes and accessibility settings the change affects. Use the full iPhone and iPad suites for broad changes. |
| Protocol or transport | Test against a scripted peer. Use an authorised live host when end-to-end behaviour depends on it. Record new observations and their evidence in the [protocol reference](Docs/protocol/apple-screen-sharing.md). |
| Native dependency | [Test the candidate archives](Docs/testing.md#native-libraries) and confirm a clean build resolves the published pins. |
| Documentation, scripts or CI | Check the links, exercise the changed command or use a safe fixture, and validate the affected workflow. |

[Testing](Docs/testing.md) covers the commands, fixtures and device requirements. When a check is
unavailable, run the closest useful alternative and identify what it leaves unverified.

## Pull requests and GitHub's Macs

GitHub often has no Mac to give, so each pull request asks for as few as it can.

- Keep a pull request in draft while you iterate, and test on your own Mac. A draft starts no Mac job, and
  its `test` check fails until you mark it ready.
- Keep at most two pull requests ready for review at a time.
- Run benchmarks on a local Mac, not in Build.
- If GitHub gives a ready pull request no Mac, the repository's owner can do the archive job's work with
  `Scripts/record-local-pass.sh --pull-request <number>`. [Testing](Docs/testing.md#when-github-has-no-mac-for-a-pull-request)
  says when that counts. It runs the pull request's code as you, so read it first.

## Sharing changes

Review the diff for unintended files, private data and compatibility breaks. Keep public upstream
links, copyright and licence notices. Use synthetic fixtures where possible. For real captures,
inspect compressed payloads, redact private identifiers and secrets, and test the sanitised fixture.

Add what people will notice to the [changelog](CHANGELOG.md), or put `Changelog: none` in the pull
request description. [What to Test](Docs/testflight.md#what-to-test) has the details.

Explain what changed, why, and how you checked it. Flag migration steps and remaining risks.
The same expectations apply to human and AI-assisted contributions. The
[project review skill](.agents/skills/project-review/SKILL.md) is available for a deeper review.
