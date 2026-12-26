# App Store assets

The screenshots, promo images, product page header and search result image for the App Store are
made by `Scripts/store-assets.sh` from pictures of the real app. Nothing it reads or writes is in
the repository except the templates: captures and finished pictures live in the git-ignored
`Artifacts/app-store/`.

The screenshots to upload are [the studio's](#the-studio). The other pictures below are plain
captures, the promo images, and the creative assets.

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

They are real sessions, brought to the picture with `direct`, `cue` (first `cue launch`) and `shot`, and go in
`captures/studio/` under the names `pictures.mjs` and `strips.mjs` use. The desktop fills the screen, with no black
around it:

- Turn on Full Screen and fold the toolbar. A drag can move the toolbar, so launch with
  `-session.controlsEdge bottom -session.controlsFraction 0.5`.
- A Mac's desktop seldom has the screen's shape. Tap Actual Size in the Zoom menu or `slide` the Zoom
  control until it just covers the screen, then `drag` it into place. `pinch` doesn't zoom a session.
- Omarchy's desktop can take the exact shape. Give Hyprland a reduced-blanking modeline with the
  screen's pixels and a scale that divides both sides evenly, such as 1320 × 2868 at 2.4. An iPad's
  desktop beside the side panel has 1912 × 2064 pixels, at 2.
- The Duo in the laptop pose keeps a thin black strip clear at the fold. That is the app's layout.
- Look at each capture at full size for black edges, names, addresses and accounts.

## What is made

Sizes are Apple's, from the [screenshot](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/),
[app preview](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications)
and [creative asset](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)
specifications. Every finished picture is an opaque PNG; the App Store refuses an alpha channel.

| Picture | iPhone 6.3-inch | iPad 13-inch | iPhone Duo, inner display |
|---|---|---|---|
| `01-library` | 1206 × 2622 | 2752 × 2064 | 2853 × 2007 |
| `02-session-toolbar`: full screen on its side, the control strip open | 2622 × 1206 | 2752 × 2064 | 2853 × 2007 |
| `03-session-keyboard`: upright, the system keyboard and its accessory row | 1206 × 2622 | 2064 × 2752 | 2007 × 2853 |
| `04-laptop-pose`: half open, the Mac keyboard below the fold | | | 2007 × 2853 |
| `features`: the feature list around a framed session | 886 × 1920, 1206 × 2622 | 1200 × 1600, 2064 × 2752 | 886 × 1920, 2007 × 2853 |
| `tiny-laptop`: the half-open device | | | 886 × 1920, 2007 × 2853 |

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

## Where things are

| Path | What |
|---|---|
| `Scripts/store-assets.sh` | Every step; run it without arguments for its commands |
| `App/MiniBookUITests/StoreScreenshots.swift` | Brings the app to each state; skips itself unless the script runs it |
| `App/MiniBookUITests/StoreDirector.swift` | Takes `cue`s, to bring the app to a picture by hand; skips itself unless `direct` runs it |
| `Tools/store-assets/studio/` | The studio: its pictures, the device models and the tracer |
| `Tools/store-assets/templates/` | One page for each composed picture, `style.css` for the look, `lib.js` for the device frames and the icon |
| `Tools/store-assets/picture.swift` | Removes the alpha channel; cuts a device out of a flat background |
| `Tools/store-assets/Monday planning.rtf` | The document open on the Mac in the session pictures |
| `Artifacts/app-store/captures/<device>/` | What the simulators showed |
| `Artifacts/app-store/thumbnails/` | Desktop pictures for the library's cards |
| `Artifacts/app-store/{screenshots,previews,creative,proofs,vectors}/`, `sheet.png` | The finished pictures |

## Capturing

The library is the simulated back end's `showcase` scenario: three Macs, and two more found on
the network. The sessions are real ones with a Mac, so [live testing](testing.md#live-tests)
applies: one session at a time, through `Scripts/with-test-host.sh`.

### Once

- Simulators: an iPhone 18 Pro and an iPad Pro 13-inch (M5) on iOS 27.0, and an iPhone Duo on
  iOS 27.2. Make new ones (`xcrun simctl create`) rather than use one whose library and settings
  someone depends on.
- Build for testing, and add the Mac to each simulator's library, as
  ["Testing by hand"](testing.md#testing-by-hand) describes. It is saved as "Mac VM", which is the
  name the session pictures open.
- Desktop pictures for the library's cards: a JPEG in `Artifacts/app-store/thumbnails/` named
  after a computer ("Studio Mac.jpg", "MacBook Pro.jpg", "Mac mini.jpg") becomes its thumbnail,
  cropped to the card's 16:10. Without one the card shows the simulated desktop. The pictures are
  Apple's and stay out of the repository. On a Mac running macOS 27,
  `/System/Library/Wallpapers/.default/DefaultAerial.heic` is the default desktop picture and
  `/System/Library/ExtensionKit/Extensions/NeptuneOneWallpaper.appex/Contents/Resources/TahoeLight.heic`
  is macOS 26's; macOS 15 draws its own and ships no still. Convert one with
  `sips -s format jpeg -Z 2048 <picture> --out "Artifacts/app-store/thumbnails/Studio Mac.jpg"`.

### An iPhone or an iPad

```
Scripts/with-test-host.sh Scripts/store-assets.sh stage
Scripts/store-assets.sh capture <simulator udid> iphone library
Scripts/with-test-host.sh Scripts/store-assets.sh capture <simulator udid> iphone session-landscape
Scripts/with-test-host.sh Scripts/store-assets.sh capture <simulator udid> iphone session-keyboard
Scripts/with-test-host.sh Scripts/store-assets.sh unstage
```

- `stage` hides the Mac's Dock, because the app's control strip sits exactly where the Dock is,
  and opens the document in TextEdit, so that the desktop has something on it. `unstage` closes
  TextEdit, removes the document and gives the Dock its setting back.
- Desktop captures show the toolbar open (`-toolbar`) and collapsed (`-chevron`).
  The system keyboard replaces the toolbar with its accessory row. That capture keeps the
  `session-keyboard-chevron` filename used by the store templates.
- A touch on the Mac's desktop sends the document window behind Finder, and a pointer left on the
  bottom edge brings the Dock back. Before each picture the test therefore touches the window's
  title bar and the script opens TextEdit again over SSH.
- The pictures are the simulator's framebuffer (`simctl io screenshot`), already upright when the
  device is on its side. The status bar is set to 9:41 with a full battery.

### An iPhone Duo

The simulator has to be opened and turned in DeviceHub by hand:
["The iPhone Duo simulator"](testing.md#the-iphone-duo-simulator). Turn it before each capture,
because it ignores the rotation the test asks for.

| Pose in DeviceHub | Capture |
|---|---|
| Open, on its side | `library`, `session-landscape` |
| Open, upright | `session-keyboard` |
| Half open, upright | `docked` |

The laptop pose needs a person:

1. `HOLD=600 Scripts/with-test-host.sh Scripts/store-assets.sh capture <simulator udid> duo docked`
   opens the session and waits.
2. In DeviceHub's picture of the device, click the strip's keyboard control until the Mac keyboard
   is below the fold.
3. `xcrun simctl io <simulator udid> screenshot --display=primary-1 Artifacts/app-store/captures/duo/docked-keyboard.png`
   is the fourth screenshot.
4. Take a screen capture of DeviceHub (`screencapture -x <file>`) with the pointer away from the
   device, and cut the device out of it: `Scripts/store-assets.sh cutout <file> <X,Y,W,H>`, the
   region being a rectangle of DeviceHub's flat background around the device, in the capture's
   pixels. Zoom the device in first: this picture is enlarged for the largest promo image.
5. `touch Artifacts/app-store/captures/duo/hold.done` ends the session.

## Rendering

```
Scripts/store-assets.sh render            # everything but the studio's pictures
Scripts/store-assets.sh render creative   # or iphone, ipad, duo, creative, sheet, vectors
```

Rendering reads only the captures, so it can be repeated at any time. It needs Google Chrome, which
draws the pages, and nothing else beyond Xcode. A capture that is missing is skipped and named.

- The colours and the typeface are the tokens at the top of `style.css`. The feature list is in
  `promo.html`; `search.html` and `laptop.html` take `?phrase=`.
- Every length in a template is a fraction of the page's width, so a page renders at any size.
- The app icon in the pictures is composed from the layers of `AppIcon.icon` as the page loads,
  and follows the app's.
- With an iPhone Duo captured, the Duo takes the right wing of the header and the search result
  in place of a second iPhone.
- `vectors/` holds the device frames and the flat icon as SVG, for work in a drawing app. A frame's
  viewBox is the device in screen pixels, and its screen is the element `#screen`.
- `sheet.png` is an overview of what `render` makes. Look at it, and at each picture at full
  size, before uploading anything.
