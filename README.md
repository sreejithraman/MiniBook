<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/images/readme/minibook-dark.webp">
    <img src="Docs/images/readme/minibook-light.webp" width="100%" alt="MiniBook on a folded iPhone Duo. The left half shows a Mac session and the right half shows an Omarchy session, with the keyboard and trackpad below the fold.">
  </picture>
</p>

<p align="center">
  <strong>Control your Mac or Omarchy desktop from an iPhone, iPhone Duo or iPad.</strong>
</p>
<p align="center">
  <a href="https://apps.apple.com/us/app/minibook-remote-desktop/id6848305694"><img src="Docs/images/readme/app-store.svg" alt="Get MiniBook free on the App Store" width="184"></a>
  <a href="https://sree.world/minibook"><img src="Docs/images/readme/website.svg" alt="Website" width="80"></a>
</p>

## Features

**Fold iPhone Duo like a laptop.** Your desktop sits above the hinge, with a keyboard and
trackpad below. On a Mac you get ⌘ and the Mac function row. On Omarchy you get Super and
a row of workspaces.

<p align="center">
  <a href="Docs/images/readme/lap-mac.webp"><img src="Docs/images/readme/lap-mac.webp" width="49%" alt="Mac desktop above the Duo keyboard with brightness, Mission Control and Spotlight keys"></a>
  <a href="Docs/images/readme/lap-omarchy.webp"><img src="Docs/images/readme/lap-omarchy.webp" width="49%" alt="Omarchy on Duo with Nvim and Btop tiled above the workspace keys and trackpad"></a>
</p>

**Turn your iPhone sideways** or open Duo flat. Choose **More → Fit & Hide Controls** to hide the
keyboard and shrink the toolbar. Tap its handle to bring it back.

<p align="center">
  <a href="Docs/images/readme/phone-mac-wide.webp"><img src="Docs/images/readme/phone-mac-wide.webp" width="49%" alt="Safari and Terminal on a Mac seen from an iPhone in landscape"></a>
  <a href="Docs/images/readme/phone-omarchy-wide.webp"><img src="Docs/images/readme/phone-omarchy-wide.webp" width="49%" alt="Omarchy tiles filling the iPhone display with the toolbar collapsed"></a>
</p>

**See your windows on a map.** With SSH, you can tap a Space on the Mac’s Apps page
or drag a window between workspaces on Omarchy. On iPad the map fits beside the desktop.

<p align="center">
  <a href="Docs/images/readme/pad-mac-map.webp"><img src="Docs/images/readme/pad-mac-map.webp" width="49%" alt="iPad showing seven Mac Spaces, their windows and a row of running apps"></a>
  <a href="Docs/images/readme/pad-omarchy-map.webp"><img src="Docs/images/readme/pad-omarchy-map.webp" width="49%" alt="iPad showing the Omarchy Workspaces page with windows grouped by workspace"></a>
</p>

**Omarchy themes.** Here’s the same desktop in Rosé Pine, Everforest and Gruvbox.

<p align="center">
  <a href="Docs/images/readme/lap-rose-pine.webp"><img src="Docs/images/readme/lap-rose-pine.webp" width="32%" alt="Omarchy desktop in Rosé Pine"></a>
  <a href="Docs/images/readme/lap-everforest.webp"><img src="Docs/images/readme/lap-everforest.webp" width="32%" alt="Omarchy desktop in Everforest"></a>
  <a href="Docs/images/readme/lap-gruvbox.webp"><img src="Docs/images/readme/lap-gruvbox.webp" width="32%" alt="Omarchy desktop in Gruvbox"></a>
</p>

MiniBook also supports High Performance screen sharing, VNC, SSH tunnels and file transfers.
See [controls and gestures](Docs/controls.md) for shortcuts and ways to use the trackpad.

<!-- Copyright © 2026 MiniBook contributors -->
<!-- SPDX-License-Identifier: GPL-3.0-or-later -->

<details>
<summary>More about connections, files and displays</summary>

**Mac**

MiniBook uses the Screen Sharing server built into macOS. Sign in with your Mac account
using SRP, ask the signed-in user for permission or open your own session. Screen Sharing
encrypts the whole session.

- **High Performance** streams low-latency HEVC 4:4:4 video and the Mac’s sound. MiniBook uses
  H.264 if your device can’t decode HEVC. Use up to two Retina virtual displays, sized to your
  device or to match the Mac’s display.
- **Standard** offers Full or Adaptive quality, any of the Mac’s physical displays and curtain mode.

**Omarchy**

Touch and hold a workspace to list or move windows. **off screen** finds windows
outside all displays. **hidden** finds minimised windows and the scratchpad. **Layout** changes
how the current workspace arranges its windows.

If the desktop doesn’t recognise your device’s SSH key, you can set it up from the session.
MiniBook shows you the command to add the key before running it in a terminal on the desktop.
If SSH is off at an Omarchy desktop, MiniBook can enter Omarchy’s own command to turn it on, for keys only.
You see the command first, press Return yourself and type your password there.

A locked desktop turns its display off, and WayShare can’t share it until the display is on. MiniBook
turns it on over SSH, if you connect through SSH or have used Show Windows. It doesn’t unlock anything.

With SSH, MiniBook also offers **Unlock** while the desktop is at its lock screen. It asks once for the
password you unlock that computer with, then types it and presses Return. It does the same for a Mac with
**Show Apps** on. You press Return without SSH, if the lock screen changes or answers slowly, or with a
fingerprint reader or without `omarchy-shell` on Omarchy.

**Connections and files**

- **VNC.** Connect to VNC servers through LibVNCClient. Use Full quality or choose Adaptive to
  reduce JPEG quality and then the number of colours as the network slows.
- **SSH and SFTP.** Tunnel a session over SSH or browse, upload and download files over SFTP.
  MiniBook supports known hosts and Ed25519, ECDSA, RSA and Secure Enclave keys.
- **Passwords and keys.** Keep them in the keychain, require Face ID or Touch ID to use them,
  or exclude them from backups. Keys can also go to iCloud Keychain.
- **File transfer and clipboard.** Send files to a Mac or drag them in and out with Apple’s
  native file transfer. Share the clipboard on request or automatically.
- **Discovery and reconnection.** Find nearby Macs and SSH servers with Bonjour. MiniBook
  falls back from High Performance to Standard on a poor network and reconnects after interruptions.

**Input and displays**

- Use touch or a Mac-style trackpad. MiniBook passes magnify, rotate, smart zoom, swipe and
  momentum scrolling through as trackpad gestures.
- Use a hardware keyboard, mouse, trackpad or Apple Pencil. The keyboard bar has modifiers and
  function keys. The Mac keyboard has an expandable trackpad.
- Fit the remote display to your device or open a second display in its own window on iPad.
  With an external monitor, mirror your device, use only the monitor or use both displays.

</details>

## Getting started

To try MiniBook without a computer, tap **Try Demo** in **Computers**. If you’ve already
saved a computer, look in **More**.

- **Mac** — Turn on **System Settings → General → Sharing → Screen Sharing** and allow your
  account to connect. Turn on **Remote Login** to list apps, tunnel over SSH or browse files.
- **Omarchy** — Share your Hyprland desktop with [WayShare](https://github.com/wesleygrimes/wayshare).

In MiniBook, choose a computer under **Nearby** or tap **+** to enter its name or IP address.
Macs use Screen Sharing by default. If MiniBook finds TailRemote, choose **TailRemote** under
**Connection Method** when adding or editing the Mac. TailRemote connects over Tailscale
without your Mac password. You can also add a computer by pasting the full HTTPS address
ending in `.ts.net:7443` from TailRemote.

For the window map, open **Apps → Show Apps** on a Mac or **Workspaces → Show Windows**
on Omarchy, then sign in over SSH.

## Installing alongside Marionette

MiniBook has its own app identifier (`world.sree.minibook`), storage and Keychain
service. Add your computers in MiniBook to get started. Your existing Marionette library,
passwords and SSH keys stay in that app.

## Building

MiniBook runs on iOS and iPadOS 26 or later. To build it, use an Apple silicon Mac with
Xcode 27.1 or later, the iOS platform and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`).

```
git clone https://github.com/sreejithraman/MiniBook.git
cd MiniBook
Scripts/bootstrap.sh
open MiniBook.xcodeproj
```

Run the MiniBook scheme on an iOS simulator. Repeat `Scripts/bootstrap.sh` after changes to
`project.yml` or the app’s file list.

The first build needs network access. Swift Package Manager downloads BigInt and the four
[native libraries](Docs/testing.md#native-libraries), checks the binary archives against their
pinned SHA-256 checksums and caches them. No submodule setup is needed.

The simulator and [local tests](Docs/testing.md#unit-tests) require no signing credentials.
Run `Scripts/test.sh` for all unit tests or `Scripts/test.sh --filter SwiftSRTPTests` for one suite.
Both work before generating the app project.

<details>
<summary>Signing for your own device</summary>

To run on your own device, choose your team under Signing & Capabilities for the app and its widget
extension, and give both the App Group `group.world.sree.minibook`. For command-line signing, pass
`MINIBOOK_PROVISIONING_PROFILE=<uuid>` and `MINIBOOK_WIDGETS_PROVISIONING_PROFILE=<uuid>` to
`xcodebuild` in place of `PROVISIONING_PROFILE`.

</details>

## Documentation

- [Controls and gestures](Docs/controls.md) · [Privacy policy](Docs/privacy-policy.md) · [Changelog](CHANGELOG.md)
- [Architecture](Docs/architecture.md) · [Apple Screen Sharing protocol](Docs/protocol/apple-screen-sharing.md)
- [Contributing](CONTRIBUTING.md) · [Testing](Docs/testing.md) · [Test machines](Docs/test-machines.md)
- [Releases and TestFlight](Docs/releases.md) · [App Review](Docs/app-review.md) · [App Store assets](Docs/app-store-assets.md)

## Thanks

MiniBook started as a fork of [Marionette](https://github.com/TuringSoftware/Marionette) by Turing Software.
Their work on Apple’s Screen Sharing protocol and the original app is what made MiniBook possible.
Thank you for making it open source.

## Licence

MiniBook is an independent fork of [Turing Software’s Marionette](https://github.com/TuringSoftware/Marionette).
It preserves the original history and licences. Changes since 12 December 2026 include the
laptop controls, Fit & Hide Controls and the MiniBook name and artwork.

Marionette copyright © 2026 Turing Software, LLC. MiniBook changes © 2026 MiniBook contributors.

MiniBook as a whole is licensed under the [GNU General Public License, version 3 or later](LICENSE),
because it links LibVNCClient (GPL-2.0-or-later). Source that contains no GPL code, which includes
the modules under `Packages/` outside `SwiftVNCClient`, is licensed under the
[Apache License 2.0](LICENSE-APACHE). Each source file states its licence in an SPDX header.
Third-party work is listed in [NOTICE](NOTICE).
