# Architecture

The SwiftUI app and `minibookctl` share one [Swift package](../Package.swift). Separate targets
keep the back ends and transports independent of the UI. [XcodeGen](../project.yml) generates the
app and UI test targets. SwiftPM resolves [native libraries](testing.md#native-libraries) for both
the app and the command-line tool.

## Layers

Each layer depends only on the ones below it.

| Layer | Where | What it holds |
|---|---|---|
| App | `App/MiniBook` | SwiftUI views and UIKit bridges. No logic of its own. App Intents for Siri, Shortcuts and Spotlight in `Intents`. |
| | `App/MiniBookWidgets` | The widget extension: a widget of recent computers and a Control Center control, which offer the app's intents. |
| Models | `Packages/MiniBookKit` | Observable models (`LibraryModel`, `SessionModel`, `ComputerEditorModel`), saved computers, connection prompts, the connection ladder, the simulated scenarios, and platform services behind protocols. |
| Directory | `Packages/MiniBookKit/Sources/MiniBookDirectory` | What the widget extension shares with the app: `ComputerKind`, the colors a computer can have, and the `ComputerDirectory` of saved computers' names. Depends on nothing, so the extension links it alone. |
| Interaction | `Packages/RemoteDesktopInteraction` | Pure Swift: viewport, gesture and pointer interpreters, modifier latching, key translation, the shortcut catalogue. |
| Rendering | `Packages/RemoteDesktopMedia` | Product `RemoteDesktopRender`: the Metal renderer and audio output every back end shares. |
| Contract | `Packages/RemoteDesktopCore` | `RemoteDesktopBackend`, `RemoteSession`, capabilities and the value types that cross the boundary. Also `RemoteDesktopSimulated` (the back end behind UI tests and the built-in demo) and `RemoteDesktopConformance` (the suite every back end passes). |
| Back ends | `Packages/AppleScreenSharing` | Apple's protocol. `ARDProtocol` holds messages and parsers with no I/O, `ARDCrypto` the logins, `AppleScreenSharing` the connection, the media engine and the back end. |
| | `Packages/SwiftVNCClient` | `SwiftVNCClient` wraps LibVNCClient; `VNCBackend` adapts it to the contract. |
| Decoding | `Packages/RemoteDesktopDecode` | VideoToolbox and AudioToolbox decoding for High Performance. |
| Transport | `Packages/RemoteDesktopTransport` | TCP and UDP, SSH tunnels, SOCKS5, SFTP, and the seeded network impairment layer used by tests. |
| Wrappers | `Packages/SwiftSSH2`, `Packages/SwiftSRTP` | libssh2 and libsrtp. SSH and VNC share the OpenSSL binary target. |

`Tools/minibookctl` drives the back ends from a terminal without the app.

## Decisions a reader would not guess

- **Widgets read a copy of the library's names, not the library.** The app writes a
  `ComputerDirectory` (identifier, name as the library shows it, kind, color, last connection; no account
  or password) to the App Group container whenever the library changes (`ComputerDirectoryPublisher`).
  The saved computers and the Keychain stay in the app's own container, which SwiftData has to be
  told: with an App Group it would copy the whole library there. Connecting from a widget or control
  runs the app's `ConnectComputerIntent` in the app, which opens it.
- **What a computer is shown as is not what it is.** `ComputerRecord.kind` is learned, from a session,
  from Bonjour or over an SSH connection the user already signed in to, and decides what a session
  offers. `ComputerConfiguration.chosenKind` is the user's pick of picture. Anything drawn or spoken
  uses `shownKind`, the pick over what was learned.
- **One session at a time.** Siri, a widget or a control can ask for another computer while a session
  is open. `SessionStore` ends that session first: nothing would show it any more, and both would
  share this device's clipboard. A view with unsaved work (`holdsUnsavedWork`) asks before it is lost.
  On iPad a window with none opens the session, and the others keep their work.
- **Apple's protocol is written here, not added to LibVNCClient.** It differs from RFB in the login,
  an encrypted record layer that starts mid-stream, about fifteen messages and a separate media path.
  LibVNCClient serves every other VNC server.
- **Connecting is a ladder of reconnections** (`ConnectionLadder`): High Performance, then Standard,
  then plain VNC. A server whose version line is not a Mac's (`RFB 003.889`) is recognised before any
  password is asked for and goes straight to VNC.
- **A Mac has one High Performance stream, and frees it slowly.** Reconnecting soon after a session can
  find the stream still held by that session, so the ladder waits and asks again before it falls back
  to Standard (`RecentStreams`). A stream another viewer holds gets no wait.
- **A Mac can throw out whoever comes straight back.** After this device ends a session, a new one with the
  same Mac waits until 2 seconds after that, or 5 after High Performance, and is tried once more if the Mac
  still closes it (`RecentDepartures`). A step down from High Performance gets the second try alone. [Why](protocol/apple-screen-sharing.md#opening-a-mac-again-straight-after-leaving-it).
  Neither happens after a session the Mac ended, a lost connection or a failure with another reason. A return
  to the app waits too, if it comes right after the time in the background ran out and the session was ended.
- **A fallback never weakens security.** A computer that has proved its identity is never handed to a
  plainer rung, a saved password is given to the VNC rung only for a computer first met as a VNC
  server, and a session without encryption is labelled Not Secure.
- **Only the saved address is trusted as typed.** A computer can also be reached at its away address,
  or where Bonjour finds its name (`RouteConnector`). Its password stays filed under the saved
  address, so whatever answers elsewhere must prove that it knows the password, over an encrypted
  connection, before it is given anything. Otherwise the next address is tried. Signing in to SSH for
  files dials the nearby address too, and expects the host key known for the saved one. If none is
  known yet, the user is asked to trust the key presented there, and it is remembered for the saved
  address.
- **High Performance needs a direct path.** Its media is SRTP over UDP on ports 5900–5902, the same
  numbers at both ends. A device can therefore hold one High Performance session at a time, and a
  session through an SSH tunnel is Standard, without sound.
- **Reading a secret never shows a prompt by itself.** Passwords and keys that require Face ID are read
  with the context of one `SecretAccess` per session, which asks the owner once, explicitly; the
  saved password, the tunnel's key and its passphrase then open without asking again. A Secure
  Enclave key signs through libssh2's signing callback, so its private half is never in memory.
- **Front ends read capabilities, not back-end identity.** A control exists because the session
  offers the capability, and shows the reason when it does not.
- **A frame's surface says what it is.** Frames are 8-bit BGRA, or 10-bit RGB (`l10r`) for an HDR
  display, tagged with their colour space; the renderer sets its layer up from each frame, passing
  PQ through to an EDR layer that Core Animation tone-maps to the screen. The front end only asks
  for HDR (`VirtualDisplayRequest.wantsHDR`, `SessionOptions.wantsHDR`) while High Dynamic Range is
  on and the screen showing a display can show it; the back end grants it where the device decodes
  it and the Mac makes it.
- **A session nobody can see is given up; one in Picture in Picture is not.** iOS suspends an app soon
  after it leaves the screen, and a Mac would go on holding the stream for it. So a dormant session
  (`SessionModel.isDormant`) is suspended at once, ended cleanly after a grace period and dialled
  again on return. Picture in Picture keeps the app running, which needs the audio background mode.
  Its picture comes from `PictureInPictureFeed`, a sample buffer layer, since iOS ends an app that
  uses the GPU in the background.
- **The simulated back end ships in the app.** It powers the demo computer, the UI tests and the
  screenshots through named scenarios (`ScenarioCatalog`).
- **C libraries keep to one thread each.** libssh2 runs non-blocking on a serial queue; LibVNCClient
  runs on its own thread and talks to Swift through a socket pair, because it wants a file
  descriptor. Every wait on that pair is bounded and then retried: reads after 100 ms, the bridge's
  reads and writes after 100 ms, the client's idle wait after a second. On macOS a blocked read can
  sleep through the end of the stream, and a session would then never end.
- **Plain VNC adapts in the client.** `SwiftVNCClient` measures the throughput of each update and
  picks the JPEG quality and colour depth; the shim in `CLibVNCClient` keeps one update request
  outstanding, so that a change of pixel format never meets an update already on its way, and
  converts 256-colour pixels back to the 32-bit framebuffer the rest of the app sees.
- **`ARDProtocol` and `ARDCrypto` are compiled optimised in every configuration.** Unoptimised
  big-number arithmetic made a debug login take about 3 s.
- **Two licences.** Anything that links LibVNCClient is GPL-3.0-or-later; everything else is
  Apache-2.0, so the Apple back end can be reused without the GPL.
