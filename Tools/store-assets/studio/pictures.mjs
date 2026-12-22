// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The store's pictures. Each is two halves with a hard seam: a Mac on white, and Omarchy on its
// night. A half has a whole device with its own real screen, named after a capture in
// Artifacts/app-store/captures/studio/. Never split one screen between two computers.
//
// `tall` is how many centimetres the half shows from top to bottom. `turn` is [pitch, yaw, roll] in
// degrees, `focus` the point of the device that goes to `at`, in centimetres from the middle.

const duo = [2007, 2853], iphone = [1320, 2868], ipad = [2752, 2064];

const paper = { color: '#ffffff', roughness: 0.55 }, slab = { color: '#1a1b26', roughness: 0.3 };

/** The Mac above the seam and Omarchy below it. */
const stacked = (size, mac, omarchy) => ({
  size,
  halves: [
    { area: [0, 0, 1, 0.5], scene: { room: 'day', ...mac.scene }, words: mac.words },
    { omarchy: true, area: [0, 0.5, 1, 0.5], scene: { room: 'night', ...omarchy.scene }, words: { ...omarchy.words, y: omarchy.words.y + 0.5 } },
  ],
});
/** The Mac to the left of the seam and Omarchy to the right. */
const paired = (size, mac, omarchy) => ({
  size,
  halves: [
    { area: [0, 0, 0.5, 1], scene: { room: 'day', ...mac.scene }, words: mac.words },
    { omarchy: true, area: [0.5, 0, 0.5, 1], scene: { room: 'night', ...omarchy.scene }, words: { ...omarchy.words, x: omarchy.words.x + 0.5 } },
  ],
});
const half = (words, scene) => ({ words, scene });

const laptop = (screen, rest) => ({ kind: 'duo', screen, turn: [11, 0, 0], focus: [0, -1, 2.6], ...rest });
const night = { finish: 'night' };
const upright = (kind, screen, rest) => ({ kind, screen, landscape: kind === 'pad', ...rest });
const alone = (tall, device) => ({ tall, device });

// The words' places: above a device, or beside one that comes in from the right.
const over = (text, size) => ({ text, x: 0.056, y: 0.052, size });
const beside = (text, size) => ({ text, x: 0.05, y: 0.25, size, middle: true });

const under = (text, size, y = 0.416) => ({ text, x: 0.056, y, size });

const onFloor = (device, tall) => ({ room: device.finish ?? 'desk', tall, floor: device.finish === 'night' ? slab : paper, device });
const keys = (screen, rest) => ({ room: rest?.finish ?? 'desk', tall: 10, device: laptop(screen, { open: 122, at: [5.3, -0.9, 0], turn: [48, -13, 0], focus: [0, -2.4, 0], ...rest }) });
const map = (screen, rest) => ({ room: rest?.finish ?? 'desk', tall: 12.4, device: laptop(screen, { open: 124, at: [5, -0.6, 0], turn: [46, -14, 0], focus: [0, -2.4, 0.6], ...rest }) });
const tablet = (screen, rest) => alone(24.4, upright('pad', screen, { at: [16.2, 0, 0], ...rest }));

const closed = { kind: 'duo', open: 0, turn: [76, -84, 0], tip: 20, focus: [0, -4.1, 0.4], at: [0, -1.5, 0] };

export default {
  'duo/1-mac-and-omarchy': stacked(duo,
    half(over('Mac on this side.', 0.1), onFloor(laptop('lap-mac', { at: [0.2, -1.85, 0], turn: [10, -18, 0] }), 15.8)),
    half(over('Omarchy on this one.', 0.1), onFloor(laptop('lap-omarchy', { ...night, at: [-0.2, -1.85, 0], turn: [10, 18, 0] }), 15.8))),
  'duo/2-keys': stacked(duo,
    half(beside('⌘ where\nyou left it.', 0.076), keys('lap-mac')),
    half(beside('Super\nwhere you\nleft it.', 0.076), keys('lap-omarchy', night))),
  'duo/3-spaces': stacked(duo,
    half(beside('Spaces.', 0.072), map('lap-mac-apps')),
    half(beside('Workspaces.', 0.072), map('lap-omarchy-map', night))),
  // One closed iPhone Duo with the seam through it. No screen shows.
  'duo/4-pocket': {
    size: duo,
    halves: [
      { area: [0, 0, 0.5, 1], scene: { room: 'day', over: true, tall: 19.5, device: closed }, words: { text: 'Close it.', x: 0.488, y: 0.09, size: 0.1007, align: 'right' } },
      { omarchy: true, area: [0.5, 0, 0.5, 1], scene: { room: 'night', over: true, tall: 19.5, device: { ...closed, ...night } }, words: { text: 'Pocket it.', x: 0.512, y: 0.092, size: 0.1007 } },
    ],
  },

  'iphone/1-mac-and-omarchy': stacked(iphone,
    half(over('Your Mac.', 0.107), alone(10.4, upright('phone', 'phone-mac', { at: [0, -6.2, 0] }))),
    half(over('Your Omarchy.', 0.107), alone(10.4, upright('phone', 'phone-omarchy-tall', { ...night, at: [0, -6.2, 0] })))),
  // What these show is at the foot of the phone, so the phone hangs from the top, over the words.
  'iphone/2-spaces': stacked(iphone,
    half(under('Spaces.', 0.125), alone(11.4, upright('phone', 'phone-mac-map', { at: [0, 5, 0] }))),
    half(under('Workspaces.', 0.125), alone(11.4, upright('phone', 'phone-omarchy-map', { ...night, at: [0, 5, 0] })))),
  'iphone/3-sideways': stacked(iphone,
    half(over('Turn it.', 0.125), alone(18.8, upright('phone', 'phone-mac-wide', { landscape: true, at: [0, -2.2, 0] }))),
    half(over('Tile it.', 0.125), alone(18.8, upright('phone', 'phone-omarchy-wide', { landscape: true, ...night, at: [0, -2.2, 0] })))),
  'iphone/4-keys': stacked(iphone,
    half(under('⌘ where\nyou left it.', 0.1, 0.385), alone(12, upright('phone', 'phone-mac-keys', { at: [0, 5.4, 0] }))),
    half(under('Super where\nyou left it.', 0.1, 0.385), alone(12, upright('phone', 'phone-omarchy-keys', { ...night, at: [0, 5.4, 0] })))),

  'ipad/1-mac-and-omarchy': stacked(ipad,
    half(beside('Your\nMac.', 0.076), tablet('pad-mac')),
    half(beside('Your\nOmarchy.', 0.076), tablet('pad-omarchy', night))),
  'ipad/2-spaces': stacked(ipad,
    half(beside('Spaces.', 0.07), tablet('pad-mac-map')),
    half(beside('Workspaces.', 0.07), tablet('pad-omarchy-map', night))),
};
