# App Store assets

Use Studio for the screenshots people see in the store. Use `render` for the separate
promotional images, product page header, search result and proofs. Both reuse captures
under the ignored `Artifacts/app-store/`. A wording or layout change rarely needs a new
session. [store-assets.sh](../Scripts/store-assets.sh) lists the commands and prerequisites.

## The studio

`Scripts/store-assets.sh studio` photographs iPhone, iPhone Duo and iPad with a path tracer, each
showing a real capture, and sets a few words beside them. The finished pictures are in
`Artifacts/app-store/studio/<device>/`, in the order they go in the store.

| Set | Size | Pictures |
|---|---|---|
| `iphone` (6.9-inch) | 1320 × 2868 | Mac and Omarchy, Spaces, sideways, keyboard |
| `duo` (inner display) | 2007 × 2853 | Mac and Omarchy, keyboard, Spaces, closed |
| `ipad` (13-inch) | 2752 × 2064 | Mac and Omarchy, Spaces |

- Every picture is two halves with a hard seam. The Mac's is white, with SF Pro Display (install
  [Apple's fonts](https://developer.apple.com/fonts/)) and the light finish of each device.
  Omarchy's is its night, `#1a1b26`, with Geist Pixel in lime and the dark finish.
- Each half has its own device with its own real screen. Never split one screen between two
  computers. The last Duo is closed, so the seam can run through it.
- The first picture of each set has to say "Mac and Omarchy" at the size of a search result.
- Scenes and words of these are in `Tools/store-assets/studio/pictures.mjs`. Try a change with
  `studio --draft <name>`, which takes about a minute and goes in `studio/drafts/`. The studio needs
  Node 22.12 or later and Google Chrome.
- The Spaces map, Omarchy's workspaces and the app switcher came with 1.2.0. Don't put these
  pictures on an earlier version.

### Strips

A strip is one wide scene, cut into frames that stand beside each other in the App Store, so a
device can cross from one screenshot to the next. Strips are in
`Tools/store-assets/studio/strips.mjs`. `studio strip/<name>` makes the whole scene in
`studio/strip/<name>.png` and its frames, at the size to upload, in `studio/strip/<name>/`.

| Strip | Frames | Size of a frame |
|---|---|---|
| `strip/iphone` | 8 | 1320 × 2868 |
| `strip/duo` | 10 | 2007 × 2853 |
| `strip/ipad` | 4 | 2752 × 2064 |

- Frames come in pairs: a Mac on a day card, then Omarchy on a night card, with the two devices
  meeting at the edge between them. A device shows one computer, never half of each.
- The Store shows a gap between screenshots. Each strip leaves its `gap` out between frames, so a
  crossing device runs on in a straight line. Upload a strip's frames in order and all together.
- A device and its one screen can cross a gap. Words, labels and logos can't. Each frame also has to
  make sense alone, and the first three have to work at the size of a search result.
- `SAMPLES` sets how long the tracer works on each pixel, 240 at full size and 60 in a draft.
  `SCALE` sets a draft's size, 0.4 at first. `SCALE=0.2 SAMPLES=6` is enough to judge a layout. At
  full size, an iPhone strip takes about an hour, an iPad strip a few minutes, and an iPhone Duo
  strip the longest.

### Captures for the studio

Use real sessions on dedicated test desktops. Before connecting, follow the
[live session precautions](../.agents/skills/live-testing/SKILL.md). Build for testing into
`DerivedData/` in an isolated checkout. Hold the lock and host wrapper around `direct` for
the whole session. [StoreDirector](../App/MiniBookUITests/StoreDirector.swift) takes cues
from a second shell, starting with `cue launch` and ending with `cue end`. Capture through
the host's supported tools. Save each image under `captures/studio/` using the name expected
by the scene. Fill the screen without black edges.

- Turn on Full Screen and fold the toolbar. A drag can move the toolbar, so launch with
  `-session.controlsEdge bottom -session.controlsFraction 0.5`.
- A Mac's desktop seldom has the screen's shape. Tap Actual Size in the Zoom menu or `slide` the Zoom
  control until it just covers the screen, then `drag` it into place. `pinch` doesn't zoom a session.
- Omarchy's desktop can take the exact shape. With permission, use a reduced-blanking modeline with the
  screen's pixels and a scale that divides both sides evenly, such as 1320 × 2868 at 2.4. An iPad's
  desktop beside the side panel has 1912 × 2064 pixels, at 2.
- The Duo in the laptop pose keeps a thin black strip clear at the fold. That is the app's layout.
- Look at each capture at full size for black edges, names, addresses and accounts.

## Promotional and creative assets

Sizes are Apple's, from the [screenshot](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/),
[app preview](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications)
and [creative asset](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)
specifications. Every finished picture is an opaque PNG; the App Store refuses an alpha channel.

| Picture | Size | Apple's art safe area |
|---|---|---|
| `product-page-header` | 3840 × 1646 | 1646 × 661 at (1097, 493) |
| `search-results` | 3840 × 2560 | 2168 × 1030 at (836, 765) |

- The promo images come at the app preview size and at the screenshot size. An app preview on the
  App Store is a video: the first is the frame one would be built from, the second can be uploaded
  as a screenshot.
- The focal device and the phrase of the two creative assets stay inside the art safe area; what
  is in the wings may be cut off on a narrow screen. `proofs/` holds both with the area drawn in.
- Apple's [asset guidance](https://developer.apple.com/app-store/asset-best-practices/) decides the
  rest: the real interface, one idea for each picture, a short phrase, text large enough to read,
  no prices, awards or other platforms, and one look across every asset.

### Capturing for templates

[StoreScreenshots](../App/MiniBookUITests/StoreScreenshots.swift) uses the simulated `showcase`
library. A JPEG in `thumbnails/` named for a seeded computer replaces its desktop picture.
Keep the originals private. The session sets open the saved “Mac VM” on a disposable simulator.
Use the [live test setup](testing.md#live-tests) and run each real session under the lock and
wrapper. Capture one device at a time. Keep other sessions intact.

**Staging changes the Mac.** Get permission and use a dedicated test account. Check that
`~/Documents/Monday planning.rtf` and the staging note in `~/Library/Caches/minibook-store-assets-dock`
are absent and that no other TextEdit work is open. Staging overwrites that document and
hides the Dock. Cleanup quits all TextEdit windows and deletes the file. Use the same host
profile for both steps, arrange `unstage` even after a failure and verify the Dock and Documents
folder afterwards.

- Inspect the foreground window and Dock before capture. A tap on the desktop sends TextEdit
  behind Finder and a pointer near the bottom edge brings back the Dock.
- Check the expanded and collapsed toolbar states. The keyboard set uses the accessory row
  and retains the `session-keyboard-chevron` filename expected by the template.
- On [Duo](testing.md#the-iphone-duo-simulator), use the open inner display sideways for
  the library and landscape session, upright for the keyboard, and half open for the laptop.
  The laptop cutout needs the device silhouette. Keep the full desktop capture private.

On hosts that explicitly permit manual DeviceHub control, the
[pointer helper](../.agents/skills/app-store-assets/scripts/pointer.swift) moves the real
pointer. It requires permission and exclusive keyboard and pointer access. Never use it to
bypass the host's device tools. Have the owner unlock the screen, verify the assigned simulator
and foreground window before every click, and restore the pose, zoom and display sleep settings
afterwards. Keep any captures of other windows and device names private.

### Checking the result

Check every finished image at full size, even if the overview looks right. Missing captures
can be skipped. Verify pixel dimensions and opacity, check the creative proofs against the safe
areas and exclude private names, addresses, accounts and unrelated windows. A draft or a
contact sheet is for review only.
