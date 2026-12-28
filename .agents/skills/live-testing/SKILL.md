---
name: live-testing
description: Before connecting MiniBook or minibookctl to a real Mac or VNC server, running live tests, or capturing a real desktop or protocol exchange. Excludes the demo, simulated scenarios and scripted peers.
---

# Verify a live session

Confirm the authorised host and allowed effects before connecting. A connection can wake a Mac.
[Live tests](../../../Docs/testing.md#live-tests) can replace both clipboards, write files and
interrupt a session. Prefer a scripted peer when it can answer the question.

## Protect the host

- Use an authorised profile through `Scripts/with-test-host.sh [--profile NAME]`.
  `Scripts/env.sh check MINIBOOK_TEST_HOST_PROFILE` checks for an override of `default`.
  Use the host's approved credential flow for missing secrets. Never read keychain values
  directly or search old logs for secrets.
- The wrapper filters configured values in output only. Keep addresses, accounts, device details,
  other credentials and clipboard contents out of logs, Git and replies. Inspect logs privately
  through the wrapper. Sanitise derived fixtures, including compressed payloads, before sharing.
- Keep other machines, privileged changes and the user's apps and windows outside the run unless
  explicitly authorised. Use an assigned disposable simulator for live UI checks. Check the
  script's effects before running it.

## Run one viewer at a time

Coordinate exclusive use of the target and the client's High Performance UDP ports. Wrap every
real viewer, including UI tests and proxy captures, in the session lock on the Mac. It covers
only processes sharing the lock file in the same temporary directory.

```sh
.agents/skills/live-testing/scripts/one-session.sh Scripts/with-test-host.sh Scripts/test.sh --live
```

Bound the run and monitor long tests. Swift Testing may buffer output. Check process activity
and host health before declaring a hang. The proxy needs separate supervision and cleanup.

On macOS 15 run `Scripts/with-test-host.sh .agents/skills/live-testing/scripts/watch-mac.sh <pid>`
alongside the test, using the same profile and only your test's PID. After experiments run
`Scripts/with-test-host.sh .agents/skills/live-testing/scripts/mac-health.sh` with that profile.
If the daemon hangs, stop and report the
[recovery procedure](../../../Docs/test-machines.md#macos-15).

Confirm the named test ran and passed, the negotiated mode and the result on the host. For
unexpected fallback check port ownership and load. For login, selection or drag failures check
the [machine setup](../../../Docs/test-machines.md). Close your viewer and proxy, restore settings,
remove only your test files and report side effects and any unverified result.
