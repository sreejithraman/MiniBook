# MiniBook: Remote Desktop

<p align="center">
  <img src="Docs/images/icon.png" width="128" alt="MiniBook app icon">
</p>

Control your Mac from an iPhone, iPhone Duo or iPad. Fold the Duo like a laptop to put a
keyboard and trackpad under the Mac display. Open it flat for a full-screen desktop.

MiniBook works with the Screen Sharing server built into macOS, including High Performance
mode, and with VNC servers.

<p align="center">
  <img src="Docs/images/laptop-controls.jpg" width="32%"
       alt="A folded iPhone Duo with the Mac above the hinge and the controls, keyboard and trackpad below it">
  <img src="Docs/images/desktop-only.jpg" width="65%"
       alt="The same session unfolded with the Mac desktop filling the available width and no controls on top">
</p>
<p align="center">
  <em>iPhone Duo simulator running the built-in demo session.</em>
</p>

## Getting started

Choose a Mac under **On This Network** or tap **+** to enter a host name or IP address. On the Mac,
turn on Screen Sharing in **System Settings → General → Sharing** and allow your account to connect.

To practise without a Mac, tap **Try Demo** in Computers. If you already have saved computers,
look in the **More** menu. The demo runs on your device. Try clicking, scrolling, sending a shortcut
and typing a few words. Tap **Done** to return to your computers. If the title bar is hidden,
choose **More → Disconnect**.

## Using the session controls

- **Switch between typing and pointing.** Tap the keyboard or trackpad on the toolbar. With the
  iOS keyboard open, swipe along the row above it for more keys. Tap **More** for session controls,
  the trackpad to go back to it, or the keyboard with a down arrow to hide the panel. You can also
  press and slide along these buttons, and lift on the one you want.
  In landscape the trackpad can sit beside the desktop.
  Hold iPhone Duo like a book to put the desktop on one side and the trackpad on the other.
- **Use the trackpad.** Tap to click, tap with two fingers to right-click, or slide two fingers
  to scroll. Press the magnifier on the toolbar and slide to zoom around the pointer. Tap it to
  switch between the whole desktop and your last zoom. Where the toolbar has no room for the
  magnifier, pinch the desktop or choose **More → View**. Tap ⌘C and ⌘V below the pad to copy and
  paste on the remote computer. To paste from your iPhone or iPad, tap
  the clipboard on the toolbar, then **Paste**. The same menu types the computer's **Login Password**
  or, with **Password…**, one from your password manager.
- **Review text before sending.** Tap the pencil below the trackpad or choose **More → Compose Text**.
  Type or dictate, then tap **Send** to type the draft at the remote cursor. MiniBook asks before
  sending line breaks, which can run commands or send messages. It adds no Return at the end.
  If the connection drops, MiniBook discards the draft so it cannot reach a new session.
- **Switch apps or workspaces.** On a Mac, press the apps button on the toolbar and slide: MiniBook
  holds ⌘Tab, and lifting switches to the app you're on. Tap it for the Mac's Apps page. On an
  Omarchy desktop the button shows the workspace you're on: slide to another, or tap to see them all.
- **Reach the keys you use most.** Escape, Tab, Return, Spotlight, Mission Control and Screenshot are
  on the toolbar where there's room, and behind the ⌘ button where there isn't. An Omarchy desktop
  has its launcher, terminal, full screen and close window there.
- **Choose your own keys.** Touch and hold one of those keys, or choose **More → Edit Toolbar**. Add,
  remove and reorder them, or tap **Record Shortcut** to make a button of any key combination. Macs,
  Omarchy desktops and other computers each keep their own set, on this device. At the largest text
  sizes holding a key shows its name large, so use More there.
- **Move the toolbar.** Drag the double chevron to another edge of the display. The toolbar turns to
  follow the edge and remembers its position. Tap the double chevron to collapse or reopen it. The
  keyboard stays one tap away when the toolbar is collapsed. Files, Mute Sound and Full Screen are
  in More. During a transfer, tap the progress ring to open Files. Disconnect is in More and in
  the computer's menu.
- **Fold like a laptop.** Type on the Mac keyboard and use the trackpad below the space bar.
  The switch at the end of the toolbar expands the trackpad or brings back the keys. While the
  keyboard shows, the toolbar leaves out the keys it has, and dims as you type. Tap the computer
  at the start to check the connection or disconnect. In **Settings → Mac Keyboard**, choose
  whether to preview characters, feel a tap or hear a click as you type.
- **Unfold for the desktop.** Choose **More → Desktop Only** to fit the whole Mac, hide the keyboard
  and collapse the controls. Tap the double chevron to reopen the toolbar.
  Folding and unfolding restores the last layout for each position.
- **Check a gesture.** Tap **?** by the computer name or choose **More → Controls and Gestures**.

## Features

- **Apple Screen Sharing.** Signs in with the Mac's account (SRP), encrypts the whole session, and
  supports both of the Mac's modes:
  - *High Performance*: low-latency HEVC 4:4:4 video (H.264 where the device cannot decode it), the
    Mac's sound, Retina virtual displays sized to this device or like the Mac's own, and up to two
    displays.
  - *Standard*: Full or Adaptive quality, any of the Mac's physical displays, and curtain mode.
  - Asking the signed-in user for permission, or opening a session of one's own.
- **Any VNC server**, through LibVNCClient, at Full quality or Adaptive, which lowers JPEG quality and
  then colours as the network slows.
- **SSH.** Tunnels a session over SSH, and browses, uploads and downloads the computer's files over SFTP,
  with Ed25519, ECDSA, RSA and Secure Enclave keys, and known hosts. Passwords and keys can require
  Face ID or Touch ID and be kept out of backups; keys can also go to iCloud Keychain.
- **Files and clipboard.** Sends files to a Mac and drags them in and out with Apple's native file
  transfer; shares the clipboard on request or automatically.
- **Input.** Touch or Mac-style trackpad, with magnify, rotate, smart zoom, swipe and momentum scrolling
  passed through as real trackpad gestures; a hardware keyboard, mouse, trackpad or Apple Pencil; a
  keyboard bar with modifiers and function keys, and a Mac keyboard with an expandable trackpad.
- **Omarchy.** On a Hyprland desktop shared by WayShare, the laptop layout swaps the function keys for
  the desktop's workspaces. With SSH it also lists each workspace's windows, and a tap focuses one.
  On every device the Workspaces page maps them all, to drag windows between, and finds those no
  screen shows. A desktop that does not know the iPhone's SSH key can be set up from the session:
  MiniBook runs the command that adds it in a terminal there, once the user has seen it.
- **Displays.** Fits the remote display to the device, shows a second display in its own window on
  iPad, and drives an external monitor (mirrored, external only, or both displays).
- **Discovery.** Finds Macs and SSH servers nearby with Bonjour; passwords and keys stay in the keychain.
- **Resilience.** Falls back from High Performance to Standard on a poor network and reconnects after
  interruptions.

## Installing alongside Marionette

MiniBook has its own app identifier (`world.sree.minibook`), storage and Keychain
service. Add your computers in MiniBook to get started. Your existing Marionette library,
passwords and SSH keys stay in that app.

## Building

Needs an Apple silicon Mac with Xcode 27.1 or later (with the iOS platform) and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). The app runs on iOS and iPadOS 26 or later.

```
git clone https://github.com/sreejithraman/MiniBook.git && cd MiniBook
Scripts/bootstrap.sh          # generates the Xcode project
open MiniBook.xcodeproj      # run the MiniBook scheme on an iOS simulator
```

The first build needs network access. Swift Package Manager downloads BigInt and the four
[native libraries](Docs/testing.md#native-libraries), checks the binary archives against their
pinned SHA-256 checksums and caches them. No submodule setup is needed.

The simulator and [local tests](Docs/testing.md#unit-tests) require no signing credentials.
Run `Scripts/test.sh` for all unit tests or `Scripts/test.sh --filter SwiftSRTPTests` for one suite.
Both work before generating the app project.

Run `Scripts/bootstrap.sh` again after changes to `project.yml` or the app's file list.
To run on your own device, choose your team under Signing & Capabilities for the app and its widget
extension, and give both the App Group `group.world.sree.minibook`. For command-line signing, pass
`MINIBOOK_PROVISIONING_PROFILE=<uuid>` and `MINIBOOK_WIDGETS_PROVISIONING_PROFILE=<uuid>` to
`xcodebuild` in place of `PROVISIONING_PROFILE`.

On the Mac you connect to, turn on **Screen Sharing** (System Settings › General › Sharing). Turn on
**Remote Login** as well to use SSH tunnels and file browsing.

## Documentation

- [Architecture](Docs/architecture.md): the layers, modules and decisions behind them.
- [Testing](Docs/testing.md): unit, UI, screenshot and live tests, `minibookctl`, continuous
  integration and releases.
- [TestFlight](Docs/testflight.md) covers automatic iOS betas, protected signing and build recovery.
- [App Review](Docs/app-review.md): what to tell reviewers about features they may ask about.
- [Test machines](Docs/test-machines.md): setting up the Macs and VNC servers the live tests use.
- [App Store assets](Docs/app-store-assets.md): making the screenshots, promo images, product page
  header and search result image.
- [Apple Screen Sharing protocol](Docs/protocol/apple-screen-sharing.md): what the app relies on, and
  how each part was verified.
- [Coding guide](Docs/coding-guide.md)
- [Contributing](CONTRIBUTING.md) covers choosing checks and sharing changes.

## Licence

MiniBook is an independent fork of [Turing Software’s Marionette](https://github.com/TuringSoftware/Marionette).
It preserves the original history and licences. Changes since 12 December 2026 include the
laptop controls, Desktop Only mode and the MiniBook name and artwork.

Marionette copyright © 2026 Turing Software, LLC. MiniBook changes © 2026 MiniBook contributors.

MiniBook as a whole is licensed under the [GNU General Public License, version 3 or later](LICENSE),
because it links LibVNCClient (GPL-2.0-or-later). Source that contains no GPL code, which includes
the modules under `Packages/` outside `SwiftVNCClient`, is licensed under the
[Apache License 2.0](LICENSE-APACHE). Each source file states its licence in an SPDX header.
Third-party work is listed in [NOTICE](NOTICE).
