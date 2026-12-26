// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The store's strips: one wide scene each, cut into frames that stand beside each other in the App
// Store. Sizes and places are in pixels of the whole strip. The Store puts a gap between frames, so
// the cut leaves `gap` out: what crosses it then runs on in a straight line. On the product page the
// gap is about 7% of an iPhone frame and 3.5% of an iPad's.

export const FRAME = [1320, 2868], GAP = 92;
const from = (frame) => (frame - 1) * (FRAME[0] + GAP), long = (frames) => frames * FRAME[0] + (frames - 1) * GAP;
/** The middle of the gap after a frame. */
const edge = (frame) => from(frame + 1) - GAP / 2;

const paper = { color: '#ffffff', roughness: 0.55 }, slab = { color: '#1a1b26', roughness: 0.3 };
const HALF = FRAME[1] / 2;

/** A shot `w` wide and `h` high whose middle is at `x`, `y`; `size` is how many pixels a centimetre has. */
const shot = (x, y, w, h, size, device, rest = {}) => ({ area: [x - w / 2, y - h / 2, w, h], tall: h / size, room: device.finish === 'night' ? 'night' : (device.kind === 'duo' ? 'desk' : 'day'), device, ...rest });
const top = (x, w, size, device, rest) => shot(x, HALF / 2, w, HALF, size, device, rest);
const low = (x, w, size, device, rest) => shot(x, HALF * 1.5, w, HALF, size, device, rest);

const mac = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -1, 2.6], open: 112, ...rest });
const omarchy = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -1, 2.6], open: 112, finish: 'night', ...rest });
const phone = (screen, rest) => ({ kind: 'phone', screen, ...rest });
const night = { finish: 'night' };

const say = (text, x, y, size, rest) => ({ text, x, y, size, ...rest });
const lime = { pixel: true }, white = { ink: '#ffffff' };
const dusk = [[0, '#ffffff'], [0.17, '#f4f4fd'], [0.27, '#d5d4f7'], [0.335, '#aaa3ec'], [0.39, '#5d55b8'], [0.46, '#443e99'], [0.6, '#302e6b'], [0.72, '#222341'], [0.84, '#1a1b26'], [1, '#1a1b26']];

const closed = { kind: 'duo', open: 0, turn: [76, -84, 0], tip: 20, focus: [0, -4.1, 0.4] };
const typing = { open: 122, focus: [0, -2.6, 0] };

export default {
  // A white band for the Mac over a night band for Omarchy, with the Duos staggered like tiles.
  'strip/bands': {
    frame: FRAME, gap: GAP, full: [long(8), FRAME[1]],
    frames: ['mac-and-omarchy', 'laptop', 'spaces', 'keys', 'super', 'sideways', 'widget', 'pocket'],
    page: { bands: true },
    shots: [
      top(edge(1) - 95, 2400, 108, mac('lap-mac', { turn: [20, -16, 0], at: [0, -0.4, 0] }), { floor: paper, fade: 160, fadeTop: false }),
      low(from(1) + 660, 1320, 128, phone('hm-phone-omarchy-tall', { ...night, at: [0, -6.0, 0] })),
      low(edge(2) + 30, 2400, 108, omarchy('hm-lap-omarchy-map', { turn: [20, 16, 0], at: [0, -0.4, 0] }), { floor: slab, fade: 160, fadeTop: false }),
      top(from(3) + 760, 1320, 128, phone('phone-mac-map', { at: [0, 4.8, 0] })),
      top(edge(4) + 330, 3000, 178, mac('lap-mac', { ...typing, turn: [50, -16, 0], at: [0, -0.5, 0] })),
      low(from(4) + 660, 1320, 76, phone('hm-phone-omarchy-wide', { ...night, landscape: true, at: [0, -2.4, 0] })),
      low(edge(5) + 470, 3000, 178, omarchy('hm-lap-omarchy', { ...typing, turn: [50, 16, 0], at: [0, -0.5, 0] })),
      top(from(6) + 690, 1320, 70, phone('phone-mac-wide', { landscape: true, at: [0, -2.4, 0] })),
      top(from(7) + 660, 1320, 138, phone('phone-home-light', { at: [0, -6.2, 0] })),
      low(from(7) + 660, 1320, 138, phone('phone-home-dark', { ...night, at: [0, -6.2, 0] })),
      { area: [from(8), 0, ...FRAME], clip: [from(8), 0, FRAME[0], HALF], tall: 24, room: 'day', device: { ...closed, at: [1.6, 0, 0] } },
      { area: [from(8), 0, ...FRAME], clip: [from(8), HALF, FRAME[0], HALF], tall: 24, room: 'night', device: { ...closed, ...night, at: [1.6, 0, 0] } },
    ],
    words: [
      say('Control\nyour Mac.', from(1) + 74, 110, 140),
      say('And your Omarchy.', from(1) + 74, HALF + 120, 132, lime),
      say('On iPhone Duo,\nit’s a laptop.', from(2) + 690, 110, 88),
      say('For Omarchy,\ntoo.', from(2) + 74, HALF + 110, 104, lime),
      say('Tap a Space.', from(3) + 74, 1180, 165),
      say('Drag\na tile.', from(3) + 790, HALF + 110, 124, lime),
      say('⌘ and all.', from(4) + 74, 90, 150),
      say('Fully tiled.', from(4) + 74, HALF + 120, 150, lime),
      say('Super\nincluded.', from(5) + 74, HALF + 110, 112, lime),
      say('Full screen.', from(6) + 480, 110, 140),
      say('Home or away,\none tap.', from(7) + 74, 110, 132),
      say('Omarchy too.', from(7) + 74, HALF + 120, 150, lime),
      say('From lap', from(8) + 74, 150, 165),
      say('to pocket.', from(8) + 74, 2560, 165, lime),
    ],
  },
  // One day that turns from the Mac's white, through a blue dusk, to Omarchy's night.
  'strip/day': {
    frame: FRAME, gap: GAP, full: [long(8), FRAME[1]],
    frames: ['mac-and-omarchy', 'laptop', 'spaces', 'omarchy', 'workspaces', 'super', 'widget', 'pocket'],
    page: { lean: 0.5, stars: 0.42, sky: dusk },
    shots: [
      shot(edge(1) - 145, 1830, 3000, 2076, 150, mac('lap-mac', { turn: [20, -16, 0], at: [0, -0.3, 0] }), { floor: paper, fade: 140 }),
      shot(from(3) + 420, 1750, 1500, 2236, 94, phone('phone-mac-map', { turn: [0, 0, -5], at: [0, 0, 0] })),
      shot(from(3) + 880, 2010, 1500, 2236, 100, phone('hm-phone-omarchy-map', { ...night, turn: [0, 0, -5], at: [0, 0, 0] })),
      shot(edge(4) + 40, 1830, 3000, 2076, 150, omarchy('hm-lap-omarchy-map', { turn: [20, 16, 0], at: [0, -0.3, 0] })),
      shot(from(6) + 1290, 1760, 3000, 2676, 168, omarchy('hm-lap-omarchy', { open: 100, focus: [0, -1.4, 1.5], turn: [60, 14, 0], at: [0, -1.1, 0] })),
      shot(from(7) + 660, 1800, 1320, 2136, 132, phone('phone-home-dark', { ...night, at: [0, -1.6, 0] })),
      { area: [from(8), 0, ...FRAME], tall: 22, room: 'night', device: { ...closed, ...night, at: [-0.35, -2.2, 0] } },
    ],
    words: [
      say('Control\nyour Mac.', from(1) + 84, 130, 196),
      say('And Omarchy.', from(1) + 84, 552, 198, { ...lime, ink: '#3f7a12', bold: 0.028 }),
      say('On iPhone Duo,\nit’s a laptop.', from(2) + 84, 130, 150),
      say('Tap a Space.', from(3) + 84, 130, 176),
      say('Drag a tile.', from(3) + 84, 340, 184, { ...lime, ink: '#2f5f0c', bold: 0.028 }),
      say('Omarchy.\nTiles and all.', from(4) + 84, 130, 160, lime),
      say('Your workspaces,\non one map.', from(5) + 84, 130, 140, white),
      say('Super included.', from(6) + 84, 130, 150, lime),
      say('Home or away,\none tap.', from(7) + 84, 130, 150, white),
      say('Omarchy too.', from(7) + 84, 480, 138, lime),
      say('From lap\nto pocket.', from(8) + 84, 130, 190, lime),
    ],
  },
  // The iPhone Duo's own: every way it folds, in the same day.
  'strip/duo': (() => {
    const F = [2007, 2853], G = 120, at = (frame) => (frame - 1) * (F[0] + G), seam = (frame) => at(frame + 1) - G / 2;
    return {
      frame: F, gap: G, full: [8 * F[0] + 7 * G, F[1]],
      frames: ['mac-and-omarchy', 'laptop', 'keys', 'trackpad', 'omarchy', 'workspaces', 'open', 'pocket'],
      page: { lean: 0.5, stars: 0.42, sky: dusk },
      shots: [
        shot(seam(1) - 172, 1723, 4100, 2460, 178, mac('lap-mac', { turn: [20, -16, 0], at: [0, -1.85, 0] }), { floor: paper, fade: 140 }),
        shot(seam(3), 1580, 4300, 2700, 186, mac('lap-mac', { open: 98, focus: [0, -2.6, 0.8], turn: [73, -10, 0], at: [0, -1.95, 0] })),
        shot(seam(5) + 60, 1850, 4100, 2126, 186, omarchy('hm-lap-omarchy-map', { turn: [20, 16, 0], at: [0, -0.2, 0] })),
        shot(at(7) + 1330, 1760, 3600, 2406, 158, { kind: 'duo', screen: 'hm-open-omarchy', finish: 'night', open: 180, tip: 90, turn: [-6, 14, -90], at: [0, 0, 0] }),
        shot(at(8) + 1060, 1860, 2000, 1986, 150, { ...closed, ...night, at: [0, -0.6, 3] }),
      ],
      words: [
        say('Control\nyour Mac.', at(1) + 120, 150, 236),
        say('And Omarchy.', at(1) + 120, 652, 238, { ...lime, ink: '#3f7a12', bold: 0.028 }),
        say('Half open,\nit’s a laptop.', at(2) + 120, 170, 216),
        say('⌘ and all.', at(3) + 120, 170, 240),
        say('Trackpad too.', at(4) + 120, 170, 240, white),
        say('Omarchy.\nTiles and all.', at(5) + 120, 170, 226, lime),
        say('Your workspaces,\non one map.', at(6) + 120, 170, 200, white),
        say('Or open it\nall the way.', at(7) + 120, 170, 230, white),
        say('From lap\nto pocket.', at(8) + 120, 170, 260, lime),
      ],
    };
  })(),
  'strip/ipad': (() => {
    const F = [2752, 2064], G = 98, at = (frame) => (frame - 1) * (F[0] + G), seam = (frame) => at(frame + 1) - G / 2;
    const pad = (screen, rest) => ({ kind: 'pad', screen, landscape: true, ...rest });
    return {
      frame: F, gap: G, full: [4 * F[0] + 3 * G, F[1]],
      frames: ['mac-and-omarchy', 'spaces', 'omarchy', 'workspaces'],
      page: { lean: 0.5, stars: 0.42, sky: dusk },
      shots: [
        shot(seam(1) + 60, 1130, 3400, 2064, 92, pad('pad-mac-map', { turn: [4, -14, 0], at: [0, -0.6, 0] })),
        shot(seam(3) + 60, 1130, 3400, 2064, 92, pad('hm-pad-omarchy-map', { ...night, turn: [4, 14, 0], at: [0, -0.6, 0] })),
      ],
      words: [
        say('Control\nyour Mac.', at(1) + 130, 380, 320),
        say('And\nOmarchy.', at(1) + 130, 1055, 316, { ...lime, ink: '#3f7a12', bold: 0.028 }),
        say('Every\nSpace, at\nthe side.', at(2) + 1430, 610, 270, white),
        say('Omarchy.\nTiles\nand all.', at(3) + 130, 550, 310, lime),
        say('Your\nworkspaces,\non one map.', at(4) + 1425, 670, 230, white),
      ],
    };
  })(),
};
