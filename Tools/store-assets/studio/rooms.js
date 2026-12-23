// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The light in the studio, fixed to the camera, for polished metal to reflect: softboxes at their
// places in centimetres from the device. A dark one is a flag: a black board, which draws the dark
// line that gives a bright edge its shape.
import { Color } from 'three';

const grey = (power) => new Color().setScalar(power);

export const rooms = {
  day: {
    wall: grey(0.62),
    boxes: [
      { at: [0, 20, 0], size: [30, 22], power: 1.9 },
      { at: [-20, 5, 6], size: [9, 24], power: 2.1 },
      { at: [20, 6, 2], size: [7, 24], power: 1.8 },
      { at: [0, 8, 28], size: [44, 12], power: 1.35, soft: 0.3 },
      { at: [0, -8, 21], size: [50, 3.4], power: 0.03 },
      { at: [-12, 0.5, -20], size: [30, 3], power: 0.05 },
      { at: [-15, 2, 14], size: [5, 16], power: 0.03 },
      { at: [15, 3, 15], size: [4, 14], power: 0.03 },
      { at: [21, 0.5, -6], size: [22, 3], power: 0.04 },
      { at: [0, -12, 6], size: [40, 20], power: 0.7 },
    ],
  },
  // For the polished iPhone Duo on a white page: its sides reflect dimmer boxes and darker boards, so
  // that they stand off the page.
  desk: {
    wall: grey(0.42),
    boxes: [
      { at: [0, 20, 0], size: [30, 22], power: 1.9 },
      { at: [-20, 7, 6], size: [9, 20], power: 1.3 },
      { at: [20, 6, 2], size: [7, 24], power: 0.8 },
      { at: [0, 8, 28], size: [44, 12], power: 1.25, soft: 0.5 },
      { at: [0, -3, 22], size: [50, 6], power: 0.75, soft: 0.6 },
      { at: [0, -11, 21], size: [50, 5], power: 0.08, soft: 0.5 },
      { at: [-15, 2, 14], size: [5, 16], power: 0.03 },
      { at: [15, 3, 15], size: [4, 14], power: 0.03 },
      { at: [21, 0.5, -6], size: [22, 3], power: 0.04 },
      { at: [0, -14, 6], size: [40, 16], power: 0.5 },
    ],
  },
  // The same room after dark, with bright strips that draw a dark device's edges on a dark page.
  night: {
    wall: grey(0.16),
    boxes: [
      { at: [0, 20, 0], size: [28, 18], power: 3 },
      { at: [-20, 5, 6], size: [8, 24], power: 5.5 },
      { at: [20, 6, 2], size: [6, 24], power: 6.5 },
      { at: [0, 9, 28], size: [40, 11], power: 0.9, soft: 0.4 },
      { at: [0, -5, 24], size: [50, 2.4], power: 5, soft: 0.4 },
      { at: [0, -10, 20], size: [50, 3], power: 0.08 },
    ],
  },
};
