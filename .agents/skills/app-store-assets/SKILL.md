---
name: app-store-assets
description: Capture or render Stagehand’s App Store screenshots, promotional images, product page header and search result image. Use for store artwork or template changes.
---

# App Store assets

See [App Store assets](../../../Docs/app-store-assets.md) for sizes, commands and templates.
For a copy or template change, `Scripts/store-assets.sh render` can reuse existing captures
in `Artifacts/app-store/`. For new session captures, use [live testing](../live-testing/SKILL.md).

## Before capturing

- Use an assigned simulator and the host's device tools. Release it afterwards. Keep other
  sessions intact.
- Build the intended revision for testing into `DerivedData/` in an isolated checkout.
- Run every session capture through `one-session.sh` and `Scripts/with-test-host.sh`, one simulator
  booted at a time.
- `stage` changes the Mac. Run `unstage` when the captures are done, also after a failure, and
  check that the Mac's Dock and `~/Documents` are as they were.

## The iPhone Duo and DeviceHub

Use the host's supported fold controls. If a Mac requires manual interaction with DeviceHub,
get permission for the shared pointer and keyboard focus, and arrange exclusive use first.

- The Mac's screen locks when it has been idle, and then nothing can be clicked or captured. Start
  `caffeinate -d` before the first click and stop it afterwards. If the screen is already locked,
  ask the person to unlock it; do everything that needs no window meanwhile.
- DeviceHub offers no accessibility elements. Take a screen capture (`screencapture -x`), find the
  buttons under the device in it (rotate, then closed, half open, open), and click them with
  `scripts/pointer.swift`. Positions are in points, half the capture's pixels on a Retina display.
- Before each click, bring DeviceHub forward (`open -a`) and check that it is frontmost. A click
  meant for it could land in another app.
- A screen capture shows the person's other windows and the names of their devices in DeviceHub's
  list. Look at it, use it, and keep it and what it shows out of the repository and your replies.
- Select your own simulator in DeviceHub's list; when you finish, set it closed and the zoom back.

## Looking at the result

- Read every capture before rendering, and `sheet.png` and each finished picture afterwards. Look
  for a keyboard left up from the last session, the Mac's Dock back on screen, the document window
  greyed behind Finder, a line of text selected, a menu open on the Mac, and a `-chevron` picture
  whose toolbar is still expanded.
- No picture may show a real computer's name, an address or an account. The library is seeded for
  that reason; the session pictures show only the staged Mac's desktop.
- Check each finished picture's size and that it has no alpha channel (`sips -g pixelWidth -g
  pixelHeight -g hasAlpha`), and each proof for artwork outside Apple's art safe area.
- Keep generated artwork and captures in `Artifacts/` unless the user requests specific exports.
