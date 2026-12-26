// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The store's strips: one wide scene each, cut into frames that stand beside each other in the App
// Store. Sizes and places are in pixels of the whole strip. The Store puts a gap between frames, so
// the cut leaves GAP out: what crosses it then runs on in a straight line.

export const FRAME = [1320, 2868], GAP = 56;
const from = (frame) => (frame - 1) * (FRAME[0] + GAP), long = (frames) => frames * FRAME[0] + (frames - 1) * GAP;
/** The middle of the gap after a frame. */
const edge = (frame) => from(frame + 1) - GAP / 2;

const paper = { color: '#ffffff', roughness: 0.55 }, slab = { color: '#1a1b26', roughness: 0.3 };
const HALF = FRAME[1] / 2;

/** A shot `w` wide and `h` high whose middle is at `x`, `y`; `size` is how many pixels a centimetre has. */
const shot = (x, y, w, h, size, device, rest = {}) => ({ area: [x - w / 2, y - h / 2, w, h], tall: h / size, room: device.finish === 'night' ? (device.kind === 'duo' ? 'night' : 'night') : (device.kind === 'duo' ? 'desk' : 'day'), device, ...rest });
const top = (x, w, size, device, rest) => shot(x, HALF / 2, w, HALF, size, device, rest);
const low = (x, w, size, device, rest) => shot(x, HALF * 1.5, w, HALF, size, device, rest);

const mac = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -1, 2.6], open: 112, ...rest });
const omarchy = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -1, 2.6], open: 112, finish: 'night', ...rest });
const phone = (screen, rest) => ({ kind: 'phone', screen, ...rest });
const night = { finish: 'night' };

const say = (text, x, y, size, rest) => ({ text, x, y, size, ...rest });
const lime = { pixel: true };

const closed = { kind: 'duo', open: 0, turn: [76, -84, 0], tip: 20, focus: [0, -4.1, 0.4] };
const typing = { open: 122, focus: [0, -2.6, 0] };

export default {
  // A white band for the Mac over a night band for Omarchy, with the Duos staggered like tiles.
  'strip/bands': {
    full: [long(8), FRAME[1]],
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
  // One day that turns from the Mac's white to Omarchy's night.
  'strip/day': {
    full: [long(8), FRAME[1]],
    page: { lean: 0.5, stars: 0.5, sky: [[0, '#ffffff'], [0.2, '#f6f3fb'], [0.36, '#dccdf0'], [0.47, '#e8a7a6'], [0.57, '#93598f'], [0.68, '#3d3563'], [0.8, '#1f1f33'], [0.9, '#1a1b26'], [1, '#1a1b26']] },
    shots: [
      shot(edge(1) - 145, 1830, 3000, 2076, 150, mac('lap-mac', { turn: [20, -16, 0], at: [0, -0.3, 0] }), { floor: paper, fade: 140 }),
      shot(from(3) + 850, 1800, 1500, 2200, 100, phone('hm-phone-omarchy-map', { ...night, turn: [0, 0, -7], at: [0, 0.6, -2] })),
      shot(from(3) + 530, 1960, 1500, 2300, 108, phone('phone-mac-map', { turn: [0, 0, -7], at: [0, 0, 0] })),
      shot(edge(4) + 40, 1830, 3000, 2076, 150, omarchy('hm-lap-omarchy-map', { turn: [20, 16, 0], at: [0, -0.3, 0] })),
      shot(from(6) + 1290, 1760, 3000, 2676, 168, omarchy('hm-lap-omarchy', { open: 100, focus: [0, -1.4, 1.5], turn: [60, 14, 0], at: [0, -1.1, 0] })),
      shot(from(7) + 660, 1800, 1320, 2136, 132, phone('phone-home-dark', { ...night, at: [0, -1.6, 0] })),
      { area: [from(8), 0, ...FRAME], tall: 21, room: 'night', device: { ...closed, ...night, at: [0, -2.2, 0] } },
    ],
    words: [
      say('Control\nyour Mac.', from(1) + 84, 130, 196),
      say('And Omarchy.', from(1) + 84, 560, 178, { ...lime, ink: '#4c7a26' }),
      say('On iPhone Duo,\nit’s a laptop.', from(2) + 84, 130, 150),
      say('Tap a Space.\nDrag a tile.', from(3) + 84, 130, 176),
      say('Omarchy.\nTiles and all.', from(4) + 84, 130, 160, { ...lime, ink: '#1a1b26' }),
      say('Every workspace,\na key away.', from(5) + 84, 130, 140, { ink: '#ffffff' }),
      say('Super included.', from(6) + 84, 130, 150, lime),
      say('Home or away,\none tap.', from(7) + 84, 130, 150, { ink: '#ffffff' }),
      say('Omarchy too.', from(7) + 84, 480, 138, lime),
      say('From lap\nto pocket.', from(8) + 84, 130, 190, lime),
    ],
  },
};
