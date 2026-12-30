# Design decisions

The [package manifest](../Package.swift) and [app project](../project.yml) show the dependency
graph. Keep session policy, wire formats and gesture interpretation testable without a UI.
The app, demo and `minibookctl` share the same session contract.

## Computers and trust

- Widgets need a directory of names, kinds, colours and recent connections. Publish that copy
  alone. Explicitly keep SwiftData in the app container because adding an App Group can otherwise
  move the whole library there. Widget connections run in the app.
- The picture someone chooses for a computer can differ from its detected kind. Use `shownKind`
  for presentation. Gate actions on session capabilities and explain unavailable actions.
- A saved address anchors trust even when Bonjour or an away address provides a route. Require
  encrypted proof before disclosing credentials on another route. SSH checks the key for the
  saved address and asks before first trust. Never weaken verification on retry or fallback.
- Only reuse a saved VNC password for a computer first met as VNC. Label unencrypted sessions
  **Not Secure**. Keep credentials out of diagnostics. Reuse a session's explicit `SecretAccess`
  authorisation so that reading a second protected secret doesn't prompt again.

## Session lifetime

- Two sessions would share the clipboard. End the old session before opening another, including
  requests from Siri, widgets and controls. Preserve unsaved work across iPad windows and ask
  before discarding it. After suspension check that a result still belongs to the current attempt.
- A Mac releases its High Performance stream slowly. Wait for our own recent stream before
  falling back. Another viewer's stream gets no such wait. A separate
  [reconnection delay](protocol/apple-screen-sharing.md#opening-a-mac-again-straight-after-leaving-it)
  applies after this device ends a session, including after background expiry.
- A dormant app would leave the Mac holding a stream. Suspend immediately, end after a grace
  period and reconnect on return. Picture in Picture keeps the session alive using background
  audio and a sample buffer layer because iOS can terminate background GPU work.

## Interaction and displays

- Preserve session and view identity across Duo folds. Keep remote pixels, view points and
  display scale distinct. Request HDR only when the user enables it and the presenting display
  supports it. The frame's format and colour space determine how to render it.
- Remote pixels can be any colour. Keep the input deck opaque and reserve glass for floating
  controls. Keep iPad commands in sync with toolbar and session actions.
- [SessionLayout](../Packages/MiniBookKit/Sources/MiniBookKit/SessionLayout.swift) places the toolbar, the
  open panel and the desktop in one pass. Views follow it and never size each other. Read what the
  system reports as covered, and don't hard-code a camera area.
- A synchronous focus or keyboard reload from `updateUIView` can re-enter layout and freeze
  a session. Record state and defer layout-triggering work.

## Back ends and native libraries

Apple's login, record layer and independent media path justify a separate back end. Keep it
reusable under Apache-2.0. Code linking LibVNCClient uses GPL-3.0-or-later. See the
[licence boundary](../README.md#licence) before adapting another implementation.

- High Performance needs a direct UDP path and exclusive ports. An SSH tunnel uses Standard
  without sound. Keep parsers independent of I/O and bound lengths to their enclosing message.
- Keep each native library on its owning thread or queue. Bound socket waits and retry because
  a blocked macOS read can miss the end of a stream. VNC keeps one update outstanding so a
  pixel format change cannot race an incoming update.
- Keep `ARDProtocol` and `ARDCrypto` optimised in debug builds too. Unoptimised big-number
  arithmetic made a login take about three seconds.
