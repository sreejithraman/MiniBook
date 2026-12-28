---
name: app-store-assets
description: Create or review MiniBook App Store screenshots, Studio strips, promotional artwork, product page headers, search images or their templates. Excludes UI regression screenshots and store uploads.
---

# Produce MiniBook store artwork

Identify the target device, asset and revision in the [artwork guide](../../../Docs/app-store-assets.md).
Use Studio for store screenshots and strips, and `render` for the other templates. Reuse suitable
captures for copy and layout changes. Start with a draft for Studio work.

## Only when a new capture is needed

- Build the intended revision for testing into `DerivedData/` in an isolated checkout.
  Use an assigned simulator and the host's supported capture and fold controls. Keep other
  sessions intact. If a pose needs unsupported desktop interaction, report the gap.
- Follow [live testing](../live-testing/SKILL.md) for real sessions. Run one capture session
  at a time under the lock and host wrapper. Get permission before changing a desktop.
  Use `stage` only on a dedicated test account with no existing staging document or unrelated
  TextEdit work. Once staging starts, arrange cleanup even on failure. Verify the Dock and
  Documents folder afterwards. Release borrowed devices.
- Inspect every capture at full size for private names, addresses, accounts, black edges,
  stray selections, menus, wrong keyboard or toolbar states and desktop focus. Keep raw
  captures private.

## Check the deliverable

Inspect every finished picture and the relevant proofs. Check strip order, seams and search
legibility for Studio, and the overview and art safe areas for creative assets. Verify pixel
dimensions and opacity with `sips -g pixelWidth -g pixelHeight -g hasAlpha`.
Report the output paths, any missing captures and which checks passed. Keep generated files
under `Artifacts/` unless a specific export was requested. Publishing is separate.
