# MiniBook coding guide

These are defaults for working in an existing codebase. Prefer the simplest design that makes
the behaviour clear and testable. Change a convention when the task warrants it, and keep related
callers, tests and documentation consistent.

## Modules and Swift

Use the [architecture](architecture.md) to find the owner of a behaviour. Keep views focused on
presentation and user intent. A session, protocol parser or gesture interpreter should be testable
without launching the app.

- Use Swift 6 concurrency checking. Value types suit messages and snapshots. Give mutable resources
  a clear owner, such as an actor, a serial queue or a lock. Explain the synchronisation invariant
  where the compiler cannot verify `@unchecked Sendable`.
- An asynchronous result belongs to the session or connection attempt that started it. Check that
  identity after suspension before applying the result. Test reconnection and cancellation.
- Keep wire formats separate from I/O. Bound lengths before allocating or waiting for data, parse
  within the containing message and return errors for malformed input. Keep units explicit,
  particularly remote pixels, view points and display scale.
- Express availability through capabilities so the UI can explain disabled actions. When evolving
  a shared type, update exhaustive switches and test the affected back ends. Prefer additive changes
  for published interfaces. Provide a migration when stored data or existing clients need one.
- Translate errors at the boundary that can explain them. Log private data as private. Keep
  credentials out of diagnostics. Preserve host verification and authenticated session guarantees
  across retries and fallbacks.
- Follow nearby conventions for typed errors, imports, observation and dependency injection.
  Put clocks, randomness and platform services behind seams where a deterministic test needs them.

## Design and wording

Use native controls and familiar platform behaviour. Follow the user's references and MiniBook's
existing patterns. For a new component, consult the relevant [Apple interface guidance](https://developer.apple.com/design/human-interface-guidelines).
Screen Sharing on macOS is a useful reference for input, shortcuts and display controls.

- Keep the remote desktop usable at the smallest affected width. Remote pixels can be any colour,
  so check overlay contrast on both dark and bright content. Use shared colour tokens. Keep the
  input deck opaque and reserve glass for floating controls.
- Keep `MiniBookCommands` on iPad in sync with the actions in the toolbar and the session strip.
  Confirm discarding unsaved changes before dismissing an editor.
- Preserve the active session and view identity across Duo folds. `FoldContext` and
  `SessionArrangement` isolate the division APIs and provide a fallback for earlier systems.
- Use concise control names and put instructions where someone can act on them. Explain irreversible
  actions and security consequences. Avoid repeating what the control already conveys.
- Localise whole phrases in the owning target. Keep diagnostics separate. Format interpolated
  errors explicitly so people see a useful explanation. Use `Scripts/sync-string-catalogs.py`
  after a build when changing localised strings and review its diff. The archive job runs it with
  `--check` and fails where a catalog is out of sync.

### Accessibility

Give interactive elements stable accessibility identifiers, meaningful labels and accurate values.
Supply an action or announcement when an important change would otherwise be invisible to VoiceOver.
Allow for Dynamic Type, Reduce Motion, keyboard access and contrast. Test identifiers should survive
localisation.

### SwiftUI and UIKit

Calling `becomeFirstResponder` or `reloadInputViews` from `updateUIView` can re-enter layout and
freeze a session. Record state there and defer layout-triggering work. Remove hidden hit targets.
On iPad, anchor a popover or confirmation dialog to the control that invoked it.

## Dependencies

Choose maintained libraries that fit the product and its licensing. Pin a version and keep upstream
source and generated binaries out of Git. For native libraries, pin the release tag and commit in
`Scripts/native/sources` and the XCFramework release and checksums in `Package.swift`. Follow the
[native library checks](testing.md#native-libraries) when changing those inputs.

Keep the Swift interface, tests and any C shim together. A narrow shim can expose macros, callbacks
and variadic APIs safely. Keep each non-thread-safe library on its owning thread or queue. Configuration
headers used to build the native archives live under `Scripts/native/`.

## Files and documentation

Preserve existing copyright, modification and licence notices. Credit adapted work in the file and
`NOTICE`. Use the SPDX identifier appropriate to the target. The app and SwiftVNCClient use
`GPL-3.0-or-later`. The reusable modules outside that boundary generally use `Apache-2.0`.

Write comments for constraints, ownership, units and surprising decisions. Document the contract of
public APIs. Keep durable guidance close to its subject and temporary investigations out of the diff.
Use British English in project documentation. Record protocol facts and how they were established
in the [protocol reference](protocol/apple-screen-sharing.md).

## Testing

Use Swift Testing for modules and XCTest for UI flows. Prefer an assertion about observable behaviour
over an implementation detail. Use seeded inputs, scripted peers or a controlled clock for repeatable
results. Await a condition with a timeout instead of relying on fixed sleeps.

Use the shared conformance suite for back ends. Exercise parsers with truncated and malformed data.
Reserve real connections for behaviour a scripted peer cannot establish. [Contributing](../CONTRIBUTING.md)
covers test selection and [testing](testing.md) covers the available tools.
