---
name: ui-review
description: Design or check MiniBook screens, gestures and user-facing flows across the devices and input modes affected by a change.
---

# Check a MiniBook interaction

Start from what the user should be able to do. Use the supplied reference, nearby screens and the
[coding guide](../../../Docs/coding-guide.md). Consult Apple's guidance for an unfamiliar control
and Screen Sharing on macOS for remote input conventions.

Exercise the changed path in the actual app using the [simulated scenarios](../../../Docs/testing.md#testing-by-hand).
For a regression, capture the failing state first when practical. Use the host's device tools and
an assigned simulator. On a shared Mac, give `Scripts/ui-test.sh` that simulator with `--device`.
Without it the script makes its own simulators, quits DeviceHub and changes clipboard sync.

Choose checks based on the failure mode.

- For layout, inspect the narrowest affected width and a larger text size. Check light and dark
  appearances when changing colours. Test overlays on bright and dark desktops.
- For gestures, try cancellation, crossing control boundaries and switching input modes. Include
  the relevant phone, tablet or Duo arrangement. A simulated fold cannot prove hardware behaviour.
- For controls, verify VoiceOver labels, state, hit targets and accessibility identifiers. Check
  translation and update string catalogues after changing localised strings.

Run the tests that cover the flow. For broad layout or input changes, expand to both phone and
tablet. Use [screenshots](../../../Docs/testing.md#ui-tests-and-screenshots) or `contact-sheet.swift`
for visual comparisons. Keep private content out of captures.

Report what worked, any remaining failure and which device states you actually exercised.
