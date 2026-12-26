// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The store's strips: one wide scene each, cut into frames that stand beside each other in the App
// Store. Frames come in pairs with one idea: a Mac on a day card, then Omarchy on a night card, and
// the two devices meet at the edge between them. A device's own screen is never shared.
//
// Sizes and places are in pixels of the whole strip. The Store puts a gap between frames, so the cut
// leaves `gap` out: what crosses it then runs on in a straight line. On the product page the gap is
// about 7% of an iPhone frame and 3.5% of an iPad's.

/** The cards of a strip: their sky, and where they are. */
function cards(frame, gap, count) {
  const [width, height] = frame, at = (card) => (card - 1) * (width + gap), full = [at(count) + width, height];
  // Colours change at once in the gap after a card, where nobody sees it.
  const sky = [], nights = [];
  for (let card = 1; card <= count; card++) {
    const place = (part) => Math.min(Math.max((at(card) + part * width) / full[0], 0), 1), out = gap / width / 2;
    for (const [part, colour] of card % 2 ? [[-out, '#fdfdff'], [0.35, '#fafaff'], [1 + out, '#d5d4f7']] : [[-out, '#3d3789'], [0.4, '#282855'], [1 + out, '#1a1b26']]) sky.push([place(part), colour]);
    if (card % 2 === 0) nights.push([place(0), place(1)]);
  }
  return { at, pair: (first) => [at(first), 0, 2 * width + gap, height], strip: { frame, gap, full, sky, nights } };
}

/** A shot whose middle is at `x`, `y`; `size` is how many pixels a centimetre has. */
const shot = (x, y, size, device, rest) => ({ area: [x - 2000, y - 1400, 4000, 2800], tall: 2800 / size, room: device.finish === 'night' ? 'night' : device.kind === 'duo' ? 'desk' : 'day', device, ...rest });

const night = { finish: 'night' };
/** A half-open iPhone Duo as a laptop, then from closer and closer above. */
const laptop = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -1, 2.6], open: 112, ...rest });
const leaning = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -2.6, 0], open: 122, ...rest });
const typing = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -1.4, 1.5], open: 100, ...rest });
const flat = (screen, rest) => ({ kind: 'duo', screen, open: 180, tip: 90, ...rest });
const closed = { kind: 'duo', open: 0, turn: [76, -84, 0], tip: 20, focus: [0, -4.1, 0.4], lean: -16 };
const phone = (screen, rest) => ({ kind: 'phone', screen, turn: [0, 0, -5], ...rest });
const pad = (screen, rest) => ({ kind: 'pad', screen, landscape: true, ...rest });

const say = (text, x, y, size, rest) => ({ text, x, y, size, ...rest });
const white = { ink: '#ffffff' }, lime = { pixel: true }, green = { pixel: true, ink: '#3f7a12', bold: 0.028 };

export default {
  'strip/iphone': (() => {
    const { at, pair, strip } = cards([1320, 2868], 92, 8), x = (card) => at(card) + 84;
    return {
      ...strip,
      frames: ['mac-and-omarchy', 'laptop', 'spaces', 'workspaces', 'command', 'super', 'widget', 'pocket'],
      shots: [
        shot(at(1) + 975, 1540, 120, laptop('lap-mac', { turn: [20, -16, 0], at: [0, -0.3, 0] }), { clip: pair(1) }),
        shot(at(2) + 355, 1860, 120, laptop('hm-lap-omarchy', { ...night, turn: [20, 16, 0], at: [0, -0.3, 0] }), { clip: pair(1) }),
        shot(at(3) + 840, 1860, 132, phone('phone-mac-map'), { clip: pair(3) }),
        shot(at(4) + 555, 2160, 132, phone('hm-phone-omarchy-map', night), { clip: pair(3) }),
        shot(at(5) + 1130, 1600, 168, typing('lap-mac', { turn: [60, 14, 0], at: [0, -0.4, 0] }), { clip: pair(5) }),
        shot(at(6) + 960, 1860, 168, typing('hm-lap-omarchy', { ...night, turn: [60, 14, 0], at: [0, -1.1, 0] }), { clip: pair(5) }),
        shot(at(7) + 800, 1860, 132, phone('phone-home-light'), { clip: pair(7) }),
        shot(at(8) + 590, 1920, 134, { ...closed, ...night }, { clip: pair(7) }),
      ],
      words: [
        say('Control\nyour Mac.', x(1), 130, 196),
        say('And Omarchy.', x(1), 552, 198, green),
        say('On iPhone Duo,\nit’s a laptop.', x(2), 130, 150, white),
        say('Tap a Space.', x(3), 130, 176),
        say('Drag a tile.', x(4), 130, 184, lime),
        say('⌘ and all.', x(5), 130, 196),
        say('Super included.', x(6), 130, 150, lime),
        say('Home or away,\none tap.', x(7), 130, 150),
        say('From lap\nto pocket.', x(8), 130, 190, lime),
      ],
    };
  })(),
  'strip/duo': (() => {
    const { at, pair, strip } = cards([2007, 2853], 120, 10), x = (card) => at(card) + 120;
    return {
      ...strip,
      frames: ['mac-and-omarchy', 'laptop', 'spaces', 'workspaces', 'command', 'super', 'open', 'tiles', 'lap', 'pocket'],
      shots: [
        shot(at(1) + 1400, 1760, 132, laptop('lap-mac', { turn: [20, -16, 0], at: [0, -0.3, 0] }), { clip: pair(1) }),
        shot(at(2) + 560, 1940, 132, laptop('hm-lap-omarchy', { ...night, turn: [20, 16, 0], at: [0, -0.3, 0] }), { clip: pair(1) }),
        shot(at(3) + 1340, 1640, 130, leaning('lap-mac-map', { turn: [50, -16, 0], at: [0, -2.2, 0] }), { clip: pair(3) }),
        shot(at(4) + 810, 1860, 130, leaning('hm-lap-omarchy-map', { ...night, turn: [50, 16, 0], at: [0, -2.2, 0] }), { clip: pair(3) }),
        shot(at(5) + 1330, 1620, 165, typing('lap-mac', { turn: [68, 12, 0], at: [0, -1.2, 0] }), { clip: pair(5) }),
        shot(at(6) + 860, 1840, 165, typing('hm-lap-omarchy', { ...night, turn: [68, 12, 0], at: [0, -1.2, 0] }), { clip: pair(5) }),
        shot(at(7) + 1150, 1560, 128, flat('open-mac', { turn: [-6, -14, -90] }), { clip: pair(7) }),
        shot(at(8) + 800, 1780, 128, flat('hm-open-omarchy', { ...night, turn: [-6, 14, -90] }), { clip: pair(7) }),
        shot(at(9) + 1430, 1700, 145, closed, { clip: pair(9) }),
        shot(at(10) + 640, 1900, 145, { ...closed, ...night }, { clip: pair(9) }),
      ],
      words: [
        say('Control\nyour Mac.', x(1), 150, 236),
        say('And Omarchy.', x(1), 652, 238, green),
        say('Half open,\nit’s a laptop.', x(2), 150, 216, white),
        say('Tap a Space.', x(3), 150, 240),
        say('Drag a tile.', x(4), 150, 250, lime),
        say('⌘ and all.\nTrackpad too.', x(5), 150, 236),
        say('Super\nincluded.', x(6), 150, 250, lime),
        say('Open it\nall the way.', x(7), 150, 236),
        say('Tiles and all.', x(8), 150, 236, lime),
        say('From lap', x(9), 150, 260),
        say('to pocket.', x(10), 150, 260, lime),
      ],
    };
  })(),
  'strip/ipad': (() => {
    const { at, pair, strip } = cards([2752, 2064], 98, 4), x = (card) => at(card) + 130;
    return {
      ...strip,
      frames: ['mac-and-omarchy', 'tiles', 'spaces', 'workspaces'],
      shots: [
        shot(at(1) + 1785, 1400, 68, pad('pad-mac-map', { turn: [4, -12, 0] }), { clip: pair(1) }),
        shot(at(2) + 780, 1470, 68, pad('hm-pad-omarchy-map', { ...night, turn: [4, 12, 0] }), { clip: pair(1) }),
        // Close to the side panels, which are at the right of both: here the Mac is the one in front.
        shot(at(4) + 1376, 1032, 255, pad('hm-pad-omarchy-map', { ...night, turn: [0, 0, -3], focus: [9.07, 9.72, 0] }), { clip: [at(4) - 98, 0, 2850, 2064] }),
        shot(at(3) + 1376, 1032, 280, pad('pad-mac-map', { turn: [0, 0, -3], focus: [8.39, 8.87, 0] }), { clip: pair(3) }),
      ],
      words: [
        say('Control your Mac.', x(1), 105, 244),
        say('And Omarchy.', x(1), 361, 244, green),
        say('Omarchy.\nTiles and all.', x(2), 105, 244, lime),
        say('Tap a Space.', x(3), 110, 290),
        say('Drag a tile.', x(4), 110, 300, lime),
      ],
    };
  })(),
};
