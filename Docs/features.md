<!-- Copyright © 2026 MiniBook contributors -->
<!-- SPDX-License-Identifier: GPL-3.0-or-later -->

# Features

## Mac

MiniBook uses the Screen Sharing server built into macOS. Sign in with your Mac account
using SRP, ask the signed-in user for permission or open your own session. Screen Sharing
encrypts the whole session.

- **High Performance** streams low-latency HEVC 4:4:4 video and the Mac’s sound. MiniBook uses
  H.264 if your device can’t decode HEVC. Use up to two Retina virtual displays, sized to your
  device or to match the Mac’s display.
- **Standard** offers Full or Adaptive quality, any of the Mac’s physical displays and curtain mode.

Enable Remote Login on the Mac and tap **Show Apps** on the Apps page to sign in over SSH.
Tap a Space to switch to it or an app icon to bring the app forward.

## Omarchy

On a Hyprland desktop shared by WayShare, the laptop keyboard has a row of workspaces in place
of the function keys. With SSH, the row also lists each workspace’s windows. Tap one to focus it.

The Workspaces page maps your windows, with their apps’ icons, on any iPhone or iPad. Drag a window to
another workspace. Touch and hold a workspace to list its windows, go to one or move it to any of the ten.
Tap **off screen** to find windows that aren’t visible on any display. When windows are minimized or
in the scratchpad, tap **hidden** to list them, and one of them to bring it to the workspace you’re on.
Each workspace shows whether it tiles, floats or scrolls its windows. **Layout** changes the one you’re on.

If the desktop doesn’t recognise your device’s SSH key, you can set it up from the session.
MiniBook shows you the command to add the key before running it in a terminal on the desktop.
If SSH is off at an Omarchy desktop, MiniBook can enter Omarchy’s own command to turn it on, for keys only.
You see the command first, press Return yourself and type your password there.

A locked desktop turns its display off, and WayShare can’t share it until the display is on. MiniBook
turns it on over SSH, if you connect through SSH or have used Show Windows. It doesn’t unlock anything.

With SSH, MiniBook also offers **Unlock** while the desktop is at its lock screen. It asks once for the
password you unlock that computer with, then types it. You press Return.

## Connections and files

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

## Input and displays

- Use touch or a Mac-style trackpad. MiniBook passes magnify, rotate, smart zoom, swipe and
  momentum scrolling through as trackpad gestures.
- Use a hardware keyboard, mouse, trackpad or Apple Pencil. The keyboard bar has modifiers and
  function keys. The Mac keyboard has an expandable trackpad. See [Controls and gestures](controls.md).
- Fit the remote display to your device or open a second display in its own window on iPad.
  With an external monitor, mirror your device, use only the monitor or use both displays.

## Installing alongside Marionette

MiniBook has its own app identifier (`world.sree.minibook`), storage and Keychain
service. Add your computers in MiniBook to get started. Your existing Marionette library,
passwords and SSH keys stay in that app.
