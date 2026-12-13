---
name: protocol-research
description: Investigate undocumented Apple Screen Sharing behaviour, reconcile conflicting evidence or document a protocol finding for Stagehand.
---

# Protocol research

Start with the relevant section and open questions in the
[protocol reference](../../../Docs/protocol/apple-screen-sharing.md). Distinguish an observation
from an inference or a third-party report. Use the least intrusive experiment that resolves the
question. Follow [live testing](../live-testing/SKILL.md) for real connections.

## Sources of evidence

- Reproduce behaviour with a fixture or `ScriptedMac`. For an authorised real session, use
  [stagehandctl](../../../Docs/testing.md#stagehandctl) and compare the result on the Mac.
  [Server logs](../../../Docs/testing.md#debugging-against-a-mac) can explain a refusal or fallback.
  Busy hosts may keep only a few minutes of logs.
- To compare with Apple's viewer, follow the proxy procedure in the protocol reference. Treat
  plaintext recordings as private. Keep the session lock, close your own viewer and stop your
  proxy after use. The second connection usually contains the exchange of interest.
- The local `tools/` directory contains helpers for studying pointer rates and system binaries.
  `host-input.swift` moves the real pointer and needs permission on a shared desktop. Synthetic
  input can behave differently from hardware input.
- Check the [test machine's limits](../../../Docs/test-machines.md). Keep the starting state
  constant and vary one input per comparison. Record relevant OS and hardware differences.
- Respect source licences and the [module boundaries](../../../Docs/architecture.md).
  Keep the Apple back end reusable under Apache 2.0. Credit permitted adaptations in the
  source and `NOTICE`. Use incompatible implementations as references only.

## Keep the evidence useful

Choose a parser test, scripted exchange or live test that demonstrates the finding. For a captured
fixture, [sanitise the contents](../../../CONTRIBUTING.md#sharing-changes) and verify that the
fixture still exercises the behaviour. Discard temporary traces and failed experiments.

Document what the Mac did and how it was established in the protocol reference. Put unresolved
questions and what has been ruled out under Open questions.
