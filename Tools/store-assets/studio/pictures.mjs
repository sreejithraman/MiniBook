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
const half = (words, scene) => ({ words, scene });

const laptop = (screen, rest) => ({ kind: 'duo', screen, focus: [0, -1, 2.6], ...rest });
const night = { finish: 'night' };
const upright = (kind, screen, rest) => ({ kind, screen, landscape: kind === 'pad', ...rest });
const alone = (tall, device) => ({ tall, device });

// The words' places: above a device, or beside one that comes in from the right.
const over = (text, size, y = 0.052) => ({ text, x: 0.056, y, size });
const beside = (text, size) => ({ text, x: 0.05, y: 0.25, size, middle: true });

const under = (text, size, y = 0.416) => ({ text, x: 0.056, y, size });

const onFloor = (device, tall) => ({ room: device.finish ?? 'desk', tall, floor: device.finish === 'night' ? slab : paper, device });
const keys = (screen, rest) => ({ room: rest?.finish ?? 'desk', tall: 10, device: laptop(screen, { open: 122, at: [5.3, -0.9, 0], turn: [48, -13, 0], focus: [0, -2.4, 0], ...rest }) });
const map = (screen, rest) => ({ room: rest?.finish ?? 'desk', tall: 12.4, device: laptop(screen, { open: 124, at: [5, -0.6, 0], turn: [46, -14, 0], focus: [0, -2.4, 0.6], ...rest }) });
const tablet = (screen, rest) => alone(24.4, upright('pad', screen, { at: [16.2, 0, 0], ...rest }));

const closed = { kind: 'duo', open: 0, turn: [76, -84, 0], tip: 20, focus: [0, -4.1, 0.4], at: [0, -1.5, 0] };

export default {
  'duo/1-mac-and-omarchy': stacked(duo,
    half(over('Control your Mac', 0.096), onFloor(laptop('lap-mac', { at: [0.2, -1.85, 0], turn: [10, -18, 0] }), 15.8)),
    half(over('or Omarchy from Duo.', 0.096), onFloor(laptop('lap-omarchy', { ...night, at: [-0.2, -1.85, 0], turn: [10, 18, 0] }), 15.8))),
  'duo/2-keys': stacked(duo,
    half(beside('The Mac\nkeyboard.\n⌘ and all.', 0.072), keys('lap-mac')),
    half(beside('Super\nincluded.', 0.072), keys('lap-omarchy', night))),
  'duo/3-spaces': stacked(duo,
    half(beside('Tap into\nany Space.', 0.07), map('lap-mac-apps')),
    half(beside('Drag tiles\nbetween\nworkspaces.', 0.07), map('lap-omarchy-map', night))),
  // One closed iPhone Duo with the seam through it. No screen shows.
  'duo/4-pocket': {
    size: duo,
    halves: [
      { area: [0, 0, 0.5, 1], scene: { room: 'day', over: true, tall: 19.5, device: closed }, words: { text: 'From lap', x: 0.488, y: 0.09, size: 0.1007, align: 'right' } },
      { omarchy: true, area: [0.5, 0, 0.5, 1], scene: { room: 'night', over: true, tall: 19.5, device: { ...closed, ...night } }, words: { text: 'to pocket.', x: 0.512, y: 0.092, size: 0.1007 } },
    ],
  },

  'iphone/1-mac-and-omarchy': stacked(iphone,
    half(over('Control your Mac\nfrom your iPhone.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-mac', { at: [0, -6.2, 0] }))),
    half(over('Or your Omarchy.\nTiles and all.', 0.1, 0.046), alone(10.4, upright('phone', 'hm-phone-omarchy-tall', { ...night, at: [0, -6.2, 0] })))),
  // What these show is at the foot of the phone, so the phone hangs from the top, over the words.
  'iphone/2-spaces': stacked(iphone,
    half(under('Tap a Space.', 0.125, 0.421), alone(10.6, upright('phone', 'phone-mac-map', { at: [0, 4.95, 0] }))),
    half(under('Drag a tile.', 0.125, 0.421), alone(10.6, upright('phone', 'hm-phone-omarchy-map', { ...night, at: [0, 4.95, 0] })))),
  'iphone/3-widget': stacked(iphone,
    half(over('Your Mac,\none tap away.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-home-light', { at: [0, -6.2, 0] }))),
    half(over('Same tap,\nyour Omarchy.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-home-dark', { ...night, at: [0, -6.2, 0] })))),
  'iphone/4-unlock': stacked(iphone,
    half(over('Unlock\nyour Mac.', 0.1, 0.046), alone(13.4, upright('phone', 'phone-mac-lock', { at: [0, -5.65, 0] }))),
    half(over('And your\nOmarchy.', 0.1, 0.046), alone(13.4, upright('phone', 'hm-phone-omarchy-lock', { ...night, at: [0, -5.65, 0] })))),
  'iphone/5-keys': stacked(iphone,
    half(under('Thumbs, meet ⌘.', 0.112, 0.405), alone(12, upright('phone', 'phone-mac-keys', { at: [0, 5.4, 0] }))),
    half(under('And Super.', 0.112, 0.405), alone(12, upright('phone', 'hm-phone-omarchy-keys', { ...night, at: [0, 5.4, 0] })))),
  'iphone/6-sideways': stacked(iphone,
    half(over('Full screen.', 0.125), alone(18.8, upright('phone', 'phone-mac-wide', { landscape: true, at: [0, -2.2, 0] }))),
    half(over('Fully tiled.', 0.125), alone(18.8, upright('phone', 'hm-phone-omarchy-wide', { landscape: true, ...night, at: [0, -2.2, 0] })))),
  'iphone/7-setup': stacked(iphone,
    half(over('Nothing to install\non your Mac.', 0.1, 0.046), alone(12.8, upright('phone', 'phone-mac-found-first', { at: [0, -5.75, 0] }))),
    half(under('SSH and Tailscale,\nwelcome.', 0.1, 0.384), alone(11.4, upright('phone', 'hm-phone-omarchy-setup', { ...night, at: [0, 5.6, 0] })))),
  // Drafts beside those: other words, and Omarchy in Tokyo Night.
  'alt/3-widget-away': stacked(iphone,
    half(over('Home or away,\none tap.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-home-light', { at: [0, -6.2, 0] }))),
    half(over('Omarchy too.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-home-dark', { ...night, at: [0, -6.2, 0] })))),
  'alt/7-setup-library': stacked(iphone,
    half(under('Nothing to install\non your Mac.', 0.1, 0.384), alone(11.4, upright('phone', 'phone-mac-found', { at: [0, 5.2, 0] }))),
    half(under('SSH and Tailscale,\nwelcome.', 0.1, 0.384), alone(11.4, upright('phone', 'hm-phone-omarchy-setup', { ...night, at: [0, 5.6, 0] })))),
  'alt/4-unlock-close': stacked(iphone,
    half(over('Unlock\nyour Mac.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-mac-lock', { at: [0, -6.2, 0] }))),
    half(over('And your\nOmarchy.', 0.1, 0.046), alone(10.4, upright('phone', 'hm-phone-omarchy-lock', { ...night, at: [0, -6.2, 0] })))),
  'alt/1-tokyo': stacked(iphone,
    half(over('Control your Mac\nfrom your iPhone.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-mac', { at: [0, -6.2, 0] }))),
    half(over('Or your Omarchy.\nTiles and all.', 0.1, 0.046), alone(10.4, upright('phone', 'phone-omarchy-tall', { ...night, at: [0, -6.2, 0] })))),
  'alt/2-tokyo': stacked(iphone,
    half(under('Tap a Space.', 0.125), alone(11.4, upright('phone', 'phone-mac-map', { at: [0, 5, 0] }))),
    half(under('Drag a tile.', 0.125), alone(11.4, upright('phone', 'phone-omarchy-map', { ...night, at: [0, 5, 0] })))),
  'alt/4-tokyo': stacked(iphone,
    half(over('Unlock\nyour Mac.', 0.1, 0.046), alone(13.4, upright('phone', 'phone-mac-lock', { at: [0, -5.65, 0] }))),
    half(over('And your\nOmarchy.', 0.1, 0.046), alone(13.4, upright('phone', 'phone-omarchy-lock', { ...night, at: [0, -5.65, 0] })))),
  'alt/5-tokyo': stacked(iphone,
    half(under('Thumbs, meet ⌘.', 0.112, 0.405), alone(12, upright('phone', 'phone-mac-keys', { at: [0, 5.4, 0] }))),
    half(under('And Super.', 0.112, 0.405), alone(12, upright('phone', 'phone-omarchy-keys', { ...night, at: [0, 5.4, 0] })))),
  'alt/6-tokyo': stacked(iphone,
    half(over('Full screen.', 0.125), alone(18.8, upright('phone', 'phone-mac-wide', { landscape: true, at: [0, -2.2, 0] }))),
    half(over('Fully tiled.', 0.125), alone(18.8, upright('phone', 'phone-omarchy-wide', { landscape: true, ...night, at: [0, -2.2, 0] })))),

  'ipad/1-mac-and-omarchy': stacked(ipad,
    half(beside('Your iPad\ncontrols\nyour Mac.', 0.066), tablet('pad-mac')),
    half(beside('And Omarchy.\nTiles and all.', 0.066), tablet('pad-omarchy', night))),
  'ipad/2-spaces': stacked(ipad,
    half(beside('Your Spaces,\na tap away.', 0.062), tablet('pad-mac-map')),
    half(beside('Drag windows\nbetween\nworkspaces.', 0.062), tablet('pad-omarchy-map', night))),
};
