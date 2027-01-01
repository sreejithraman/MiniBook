# Contributing to MiniBook

Start with the [build instructions](README.md#building). A focused change can include the refactor,
tests, tooling and documentation needed to make it work. Check the [target branch](Docs/releases.md#work-on-two-versions)
and [design decisions](Docs/architecture.md) first. Explain changes to public contracts and how
existing data and clients will migrate. Use British English in project documentation.
For new controls, follow [Apple’s interface guidance](https://developer.apple.com/design/human-interface-guidelines)
and use Screen Sharing on macOS as a reference for remote input.

## Choosing checks

Start with a check that would fail if the change were wrong. For a bug, capture the failure in a
regression test when practical. Expand coverage to the callers and platforms that could regress.

| Change | Useful evidence |
|---|---|
| One module | Run the affected tests on a Mac, e.g. `Scripts/test.sh --filter SwiftSRTPTests`. Use a test name for a narrower check. |
| Shared API, session behaviour or build graph | Run `Scripts/test.sh` and build affected clients, including `swift build --product minibookctl` when it consumes the change. |
| UI or interaction | Exercise the affected flow with simulated data. Check the sizes, input modes and accessibility settings the change affects. Run [the UI tests of what changed](Docs/testing.md#ui-tests-and-screenshots) with `Scripts/ui-test.sh --changed main`, and the normal iPhone and iPad suites for broad changes. |
| Protocol or transport | Test against a scripted peer. Use an authorised live host when end-to-end behaviour depends on it. Follow the [protocol investigation guide](Docs/testing.md#protocol-investigations) to record evidence and open questions. |
| Native dependency | [Test the candidate archives](Docs/testing.md#native-libraries) and confirm a clean build resolves the published pins. |
| Documentation, scripts or CI | Check the links, exercise the changed command or use a safe fixture, and validate the affected workflow. |

[Testing](Docs/testing.md) covers the commands, fixtures and device requirements. When a check is
unavailable, run the closest useful alternative and identify what it leaves unverified.

## Reviewing a change

For a review, leave the checkout untouched. Include uncommitted work in a worktree review.
Trace changed behaviour through its callers. A change to `RemoteDesktopCore` can reach the app,
packages and `minibookctl`. Check for stale session events, unexpected downgrades, lost data
and exposed credentials. For CI changes, check which refs can sign or publish.
Report reachable failures in order of impact, with the location, trigger, consequence and
any gaps in verification. If no findings remain, say so. Recheck requested fixes against the
affected paths and preserve unrelated edits and commit history.

## When GitHub has no Mac

GitHub sometimes gives a Mac job no machine. Ask for as few as you can: keep a pull request in draft
while you iterate, mark at most two ready at a time, and run benchmarks locally. A draft starts no Mac
job and, unless it only changes documentation, can't merge until it is ready and its checks have passed.

The repository's owner can run the Mac checks locally and record the pass on GitHub:

```sh
Scripts/record-local-pass.sh --pull-request <number>
```

Do this while the pull request is a draft and its Build has ended, then mark it ready: GitHub is asked for
no Mac. A new commit, or a base branch that has moved on, needs a new pass. It also works for a ready pull
request that got no Mac.

Review the pull request first, because its code runs on your computer. A failure on GitHub's Macs still
needs a fix and a new commit.

## Sharing changes

Review the diff for unintended files, private data and compatibility breaks. Keep public upstream
links, copyright, modification and licence notices. Credit adaptations in the source and
`NOTICE`, and use the target's SPDX identifier. Use synthetic fixtures where possible. For real captures,
inspect compressed payloads, redact private identifiers and secrets, and test the sanitised fixture.

Add what people will notice to the [changelog](CHANGELOG.md), or put `Changelog: none` in the pull
request description. [What to Test](Docs/releases.md#what-to-test) has the details.

Explain what changed, why, and how you checked it. Flag migration steps and remaining risks.
The same expectations apply to human and AI-assisted contributions.
