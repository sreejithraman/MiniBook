// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// iPhone, iPhone Duo and iPad as meshes, in centimetres, drawn from scratch to Apple's published
// dimensions. Corners are concentric: a body's corner is its display's plus the border.
import * as THREE from 'three';

const { lerp, clamp } = THREE.MathUtils;

const metal = (color, roughness) => new THREE.MeshPhysicalMaterial({ color, metalness: 1, roughness, side: THREE.DoubleSide });
// No clear coat: the tracer draws it black.
const solid = (color, roughness, more = {}) => new THREE.MeshPhysicalMaterial({ color, roughness, side: THREE.DoubleSide, ...more });

/** A lit display under glass: the capture gives off its own light, and the glass adds a faint sheen. */
function display(texture) {
  if (!texture) return solid(0x020203, 0.12);
  texture.colorSpace = THREE.SRGBColorSpace;
  return new THREE.MeshPhysicalMaterial({ color: 0, emissive: 0xffffff, emissiveMap: texture, roughness: 0.3, specularIntensity: 0.08 });
}

/** A rounded rectangle from y = near to y = far. A power above 2 softens the corners as Apple does. */
function outline(side, near, far, corner, nearCorner, power = 2.6) {
  const points = [];
  const turn = (cx, cy, sx, sy, r, backwards) => {
    const reach = power === 2 ? r : r * 1.25, steps = 40;
    for (let i = 0; i <= steps; i++) {
      const a = ((backwards ? steps - i : i) / steps) * (Math.PI / 2);
      points.push([cx + sx * (reach * Math.cos(a) ** (2 / power) - reach), cy + sy * (reach * Math.sin(a) ** (2 / power) - reach)]);
    }
  };
  turn(side, near, 1, -1, nearCorner, true);
  turn(side, far, 1, 1, corner, false);
  turn(-side, far, -1, 1, corner, true);
  turn(-side, near, -1, -1, nearCorner, false);
  return points;
}

/** Skins a stack of outlines, `{ z, inset }` from front to back, which gives an edge any profile. */
function loft(levels, ring) {
  const rings = levels.map(ring), count = rings[0].length, position = [], index = [];
  rings.forEach((points, level) => {
    for (const [x, y] of points) position.push(x, y, levels[level].z);
    if (level === rings.length - 1) return;
    for (let i = 0; i < count; i++) {
      const a = level * count + i, b = level * count + ((i + 1) % count);
      index.push(a, a + count, b, b, a + count, b + count);
    }
  });
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(position, 3));
  geometry.setIndex(index);
  geometry.computeVertexNormals();
  return geometry;
}

function plate(points, z, back = false) {
  const geometry = new THREE.ShapeGeometry(new THREE.Shape(points.map(([x, y]) => new THREE.Vector2(x, y))));
  geometry.translate(0, 0, z);
  if (back) {
    const index = geometry.index.array;
    for (let i = 0; i < index.length; i += 3) [index[i + 1], index[i + 2]] = [index[i + 2], index[i + 1]];
    geometry.computeVertexNormals();
  }
  return geometry;
}

/** A button or an opening: a stadium that stands `height` out of what it is on. */
function pill(length, width, height) {
  const r = width / 2, straight = length / 2 - r, shape = new THREE.Shape(), bevel = Math.min(height * 0.6, 0.025);
  shape.absarc(straight, 0, r, -Math.PI / 2, Math.PI / 2, false);
  shape.absarc(-straight, 0, r, Math.PI / 2, Math.PI * 1.5, false);
  return new THREE.ExtrudeGeometry(shape, { depth: Math.max(height - bevel, 0.001), bevelEnabled: true, bevelThickness: bevel, bevelSize: bevel, bevelOffset: -bevel, bevelSegments: 6, curveSegments: 32 });
}

// MARK: iPhone and iPad

const slates = {
  // iPhone 18 Pro Max and the 13-inch iPad Pro. `rim` is the metal seen from the front, `roll` how
  // far it rolls away.
  phone: { width: 7.8, height: 16.34, depth: 0.875, screen: [7.289, 15.836], corner: 1.03, rim: 0.115, roll: 0.26, roughness: 0.3, white: 0xc2c4c8, night: 0x46566d },
  pad: { width: 21.55, height: 28.16, depth: 0.51, screen: [19.858, 26.477], corner: 0.577, rim: 0.1, roll: 0.1, roughness: 0.34, white: 0xc6c7ca, night: 0x4a4b50 },
};

/** Upright, facing +z, centred on the origin. An iPad on its side keeps its camera at the top. */
export function slate(kind, { texture, finish = 'white', landscape = false }) {
  const spec = slates[kind], group = new THREE.Group(), frame = metal(spec[finish], spec.roughness), black = solid(0x000000, 0.25, { specularIntensity: 0.1 });
  const add = (geometry, material) => { const mesh = new THREE.Mesh(geometry, material); group.add(mesh); return mesh; };
  const wide = landscape && kind === 'pad';
  const [w, h] = wide ? [spec.height, spec.width] : [spec.width, spec.height], [sw, sh] = wide ? [spec.screen[1], spec.screen[0]] : spec.screen;
  const border = (w - sw) / 2, body = spec.corner + border;
  const ring = (inset) => outline(w / 2 - inset, -h / 2 + inset, h / 2 - inset, body - inset, body - inset);
  // Each edge is a quarter turn, so the metal catches one long highlight.
  const levels = [];
  for (let i = 0; i <= 14; i++) {
    const a = (i / 14) * (Math.PI / 2), away = 1 - Math.sin(a), roll = spec.roll * (1 - Math.cos(a));
    levels.push({ z: -roll, inset: spec.rim * away }, { z: -spec.depth + roll, inset: spec.rim * 1.5 * away });
  }
  levels.sort((a, b) => b.z - a.z);
  add(loft(levels, (level) => ring(level.inset)), frame);
  add(plate(ring(spec.rim * 1.5), -spec.depth, true), frame);
  // A dark gasket between the metal and the glass, and the glass with its black border.
  add(plate(ring(spec.rim), 0.001), solid(0x050505, 0.6));
  add(plate(ring(spec.rim + 0.018), 0.004), black);
  const picture = plate(outline(sw / 2, -sh / 2, sh / 2, spec.corner, spec.corner), 0.009), at = picture.attributes.position, uv = picture.attributes.uv;
  for (let i = 0; i < at.count; i++) {
    const across = at.getX(i) / sw, up = at.getY(i) / sh;
    // A phone on its side is turned as a whole, so its picture is turned back.
    if (landscape && !wide) uv.setXY(i, 0.5 - up, 0.5 + across);
    else uv.setXY(i, across + 0.5, up + 0.5);
  }
  add(picture, display(texture));
  const lens = (x, y, radius, z) => {
    add(new THREE.CircleGeometry(radius, 48), solid(0x07080c, 0.12, { specularIntensity: 0.6 })).position.set(x, y, z);
    add(new THREE.CircleGeometry(radius * 0.45, 32), solid(0x0b1638, 0.08)).position.set(x, y, z + 0.002);
  };
  if (kind === 'pad') {
    lens(wide ? 0 : w / 2 - border / 2, wide ? h / 2 - border / 2 : 0, 0.11, 0.007);
    return group;
  }
  // The Dynamic Island: 126 by 37 points, 14 from the top.
  const point = sw / 440, y = sh / 2 - 32.5 * point;
  add(pill(126 * point, 37 * point, 0.001), black).position.set(0, y, 0.0105);
  lens(44.5 * point, y, 0.16, 0.0135);
  // Each button stands in a dark gap.
  const gap = metal(spec[finish], 0.6);
  gap.color.multiplyScalar(0.16);
  const button = (side, middle, length, height = 0.04) => {
    for (const [geometry, material] of [[pill(length, 0.3, height), frame], [pill(length + 0.05, 0.35, 0.003), gap]]) {
      const key = add(geometry, material);
      key.rotation.set(0, (side * Math.PI) / 2, Math.PI / 2, 'YXZ');
      key.position.set(side * (w / 2 - 0.001), middle, -spec.depth / 2);
    }
  };
  button(1, 2.35, 1.85);
  button(1, -2.55, 1.6, 0.004);
  button(-1, 4.75, 0.72);
  button(-1, 3.25, 1.12);
  button(-1, 1.85, 1.12);
  // Antenna lines, all the way round the metal.
  const band = solid(spec[finish], 0.6);
  band.color.multiplyScalar(0.5);
  for (const side of [-1, 1]) for (const end of [-1, 1]) add(new THREE.BoxGeometry(0.004, 0.06, spec.depth - 2 * spec.roll), band).position.set(side * (w / 2), end * (h / 2 - body * 1.25 - 0.1), -spec.depth / 2);
  if (landscape) group.rotation.z = Math.PI / 2;
  return group;
}

// MARK: iPhone Duo

const finishes = {
  white: { frame: 0xe4e0d8, back: 0xf1efea, band: 0xc9c5bd, spine: 0xdcd8d0, polish: 0.1 },
  night: { frame: 0x5a6b84, back: 0x15233b, sheen: 0.35, band: 0x323e4e, spine: 0x3d4c61, polish: 0.42 },
};
const SIDE = 5.885, LENGTH = 8.2215, TOP = -0.047, BACK = -0.537, SCREEN = [11.08, 15.753];
/** Half the air between the two halves of the display when shut. */
const GAP = 0.045;
export const DUO_FLOOR = BACK - 0.02;

/** A point of the display `along` centimetres from the fold, with the lid folded up by `turn`. */
function bend(along, turn) {
  const soft = lerp(0.62, 0.1, turn / Math.PI), sin = Math.sin(turn), cos = Math.cos(turn);
  if (along <= -soft) return { y: along, z: 0, tilt: 0 };
  if (along >= soft) return { y: GAP * sin + along * cos, z: GAP * (1 - cos) + along * sin, tilt: turn };
  const u = (along + soft) / (2 * soft), v = 1 - u, k = soft * 0.6, endY = GAP * sin + soft * cos, endZ = GAP * (1 - cos) + soft * sin;
  const a = v ** 3, b = 3 * v * v * u, c = 3 * v * u * u, d = u ** 3;
  return { y: a * -soft + b * (-soft + k) + c * (endY - k * cos) + d * endY, z: c * (endZ - k * sin) + d * endZ, tilt: turn * u * u * (3 - 2 * u) };
}

/** A thin rounded sheet over both halves, bent at the fold. */
function sheet(side, reach, corner, lift, turn) {
  const soft = corner * 1.25, ys = [];
  for (let i = 0; i <= 60; i++) ys.push(-reach + (2 * reach * i) / 60);
  for (let i = 0; i <= 48; i++) {
    const e = soft * (1 - Math.cos((i / 48) * (Math.PI / 2)));
    ys.push(-reach + e, reach - e, -0.65 + (1.3 * i) / 48);
  }
  ys.sort((a, b) => a - b);
  const position = [], normal = [], uv = [], index = [];
  ys.forEach((y, i) => {
    const into = clamp((soft - (reach - Math.abs(y))) / soft, 0, 1), half = side - soft * (1 - (1 - into ** 2.6) ** (1 / 2.6));
    const at = bend(y, turn), ny = -Math.sin(at.tilt), nz = Math.cos(at.tilt);
    for (const x of [-half, half]) {
      position.push(x, at.y + ny * lift, at.z + nz * lift);
      normal.push(0, ny, nz);
      uv.push(0.5 + x / (2 * side), (y + reach) / (2 * reach));
    }
    if (i < ys.length - 1) index.push(i * 2, i * 2 + 1, i * 2 + 2, i * 2 + 2, i * 2 + 1, i * 2 + 3);
  });
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(position, 3));
  geometry.setAttribute('normal', new THREE.Float32BufferAttribute(normal, 3));
  geometry.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
  geometry.setIndex(index);
  return geometry;
}

/**
 * On its back: the fold runs along x, the base is towards -y, and the lid, with the cameras behind
 * it, folds up from +y. `open` is the angle between the halves: 180 is flat and 0 is shut.
 */
export function duo({ texture, finish = 'white', open = 106 }) {
  const turn = THREE.MathUtils.degToRad(180 - open), tone = finishes[finish], group = new THREE.Group(), lid = new THREE.Group();
  const frame = metal(tone.frame, tone.polish), band = solid(tone.band, 0.5, { metalness: 0.6 });
  const back = solid(tone.back, 0.42, { specularIntensity: tone.sheen ?? 1 });
  const rubber = solid(0x050506, 0.5, { specularIntensity: 0.15 }), black = solid(0x000000, 0.3, { specularIntensity: 0.1 }), glass = solid(0x030304, 0.05);
  const put = (parent, geometry, material) => { const mesh = new THREE.Mesh(geometry, material); parent.add(mesh); return mesh; };
  const ring = ({ inset, fold = 0 }) => outline(SIDE - inset, fold, LENGTH - inset, 1.21 - inset, 0.03);

  // Each half: polished sides, a touch convex, rolling into the back and, at the fold, away from the spine.
  const tray = [
    [TOP + 0.018, 0.085], [TOP + 0.006, 0.05], [TOP - 0.012, 0.022], [TOP - 0.05, 0.008], [TOP - 0.13, 0.001], [(TOP + BACK) / 2, 0],
    [BACK + 0.13, 0.001, 0.005], [BACK + 0.07, 0.01, 0.03], [BACK + 0.03, 0.03, 0.07], [BACK + 0.008, 0.062, 0.11], [BACK, 0.095, 0.15],
  ].map(([z, inset, fold]) => ({ z, inset, fold }));
  const skin = [[BACK + 0.03, 0.085, 0.14], [BACK - 0.002, 0.093, 0.148], [BACK - 0.008, 0.105, 0.16], [BACK - 0.013, 0.13, 0.185]].map(([z, inset, fold]) => ({ z, inset, fold }));
  const base = new THREE.Group();
  base.rotation.z = Math.PI;
  group.add(base, lid);
  // The lid's back is matte glass; the base's is the outer display, asleep.
  for (const [half, material] of [[base, glass], [lid, back]]) {
    put(half, loft(tray, ring), frame);
    put(half, loft(skin, ring), material);
    put(half, plate(ring(skin[3]), skin[3].z, true), material);
  }
  cameras(lid, put, frame, back, glass);
  edges(group, lid, put, frame, band, black);

  // Rubber around the display, its black border, and the picture, each a hair above the last.
  put(group, sheet(5.822, 8.158, 1.15, -0.02, turn), rubber);
  put(group, sheet(5.652, 7.988, 1.0, -0.012, turn), black);
  put(group, sheet(SCREEN[0] / 2, SCREEN[1] / 2, 0.92, -0.004, turn), display(texture));

  lid.position.set(0, GAP * Math.sin(turn), GAP * (1 - Math.cos(turn)));
  lid.rotation.x = turn;
  const spine = put(group, spineShape(), metal(tone.spine, 0.22)), reach = lerp(0.244 + GAP, 0.05, (turn / Math.PI) ** 1.6);
  spine.position.set(0, reach * Math.sin(turn / 2), GAP - reach * Math.cos(turn / 2));
  spine.rotation.x = turn / 2;
  return group;
}

function spineShape() {
  const w = 0.41, shape = new THREE.Shape(), length = 11.5;
  shape.moveTo(-w, 0.14);
  shape.lineTo(-w, -0.02);
  shape.bezierCurveTo(-w, -0.12, -w * 0.72, -0.145, -w * 0.4, -0.147);
  shape.lineTo(w * 0.4, -0.147);
  shape.bezierCurveTo(w * 0.72, -0.145, w, -0.12, w, -0.02);
  shape.lineTo(w, 0.14);
  const geometry = new THREE.ExtrudeGeometry(shape, { depth: length, bevelEnabled: false, curveSegments: 24 });
  // Extruded along z; turned to run along x with its curved side to the back.
  geometry.translate(0, 0, -length / 2);
  return geometry.applyMatrix4(new THREE.Matrix4().set(0, 0, 1, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1));
}

function edges(group, lid, put, frame, band, black) {
  const middle = (TOP + BACK) / 2;
  const onEdge = (parent, edge, along, length, width, height, material) => {
    const part = put(parent, pill(length, width, height), material);
    if (edge === 'far') {
      part.rotation.x = -Math.PI / 2;
      part.position.set(along, LENGTH - 0.004, middle);
    } else {
      const sign = edge === 'right' ? 1 : -1;
      part.rotation.set(0, (sign * Math.PI) / 2, Math.PI / 2, 'YXZ');
      part.position.set(sign * (SIDE - 0.004), along, middle);
    }
  };
  onEdge(lid, 'far', -1.6, 1.87, 0.3, 0.05, frame);
  onEdge(lid, 'far', 2.6, 1.7, 0.24, 0.012, black);
  onEdge(lid, 'left', 5.6, 1.09, 0.235, 0.045, frame);
  onEdge(lid, 'left', 4.25, 1.09, 0.235, 0.045, frame);
  onEdge(group, 'right', -4.09, 0.9, 0.27, 0.007, black);
  const hole = (parent, y) => {
    const dot = put(parent, new THREE.CircleGeometry(0.068, 24), black);
    dot.rotation.y = Math.PI / 2;
    dot.position.set(SIDE + 0.003, y, middle);
  };
  for (let i = 0; i < 6; i++) hole(lid, 3.42 + i * 0.27);
  for (const y of [-5.35, -5.1, -4.85, -3.33, -3.08, -2.83]) hole(group, y);
  // Antenna breaks.
  for (const [parent, direction] of [[lid, 1], [group, -1]]) {
    for (const x of [-4.35, 4.35]) put(parent, new THREE.BoxGeometry(0.065, 0.008, 0.3), band).position.set(x, direction * (LENGTH - 0.002), middle);
    for (const side of [-1, 1]) for (const y of [1.55, 6.88]) put(parent, new THREE.BoxGeometry(0.008, 0.065, 0.3), band).position.set(side * (SIDE - 0.002), direction * y, middle);
  }
}

/** The camera plateau, which rises out of the back, and what is on it. */
function cameras(lid, put, frame, back, glass) {
  const x = (-5.74 - 2.85) / 2, y = (1.71 + 8.08) / 2, levels = [];
  const raised = ({ inset }) => outline(1.445 - inset, 1.71 - y + inset, 8.08 - y - inset, 1.4 - inset, 1.4 - inset, 2).map(([px, py]) => [px + x, py + y]);
  for (let i = 0; i <= 20; i++) levels.push({ z: lerp(-0.548, -0.914, (i / 20) ** 2 * (3 - (2 * i) / 20)), inset: (0.36 * i) / 20 });
  put(lid, loft(levels, raised), back);
  put(lid, plate(raised(levels[20]), levels[20].z, true), back);
  const facing = (geometry, material, cx, cy, z) => { const mesh = put(lid, geometry, material); mesh.rotation.y = Math.PI; mesh.position.set(cx, cy, z); };
  for (const cy of [4.92, 6.7]) {
    const profile = [[0.81, 0.9], [0.81, 1.07], [0.795, 1.095], [0.77, 1.104], [0.725, 1.104], [0.7, 1.085], [0.7, 1.06]].map(([r, z]) => new THREE.Vector2(r, z));
    const collar = put(lid, new THREE.LatheGeometry(profile, 96), frame);
    collar.rotation.x = -Math.PI / 2;
    collar.position.set(-4.36, cy, 0);
    // The cover glass is slightly domed, so it takes a curved reflection of the light.
    const dome = Array.from({ length: 13 }, (_, i) => new THREE.Vector2((0.705 * i) / 12, 1.09 - 0.022 * (i / 12) ** 2));
    const cover = put(lid, new THREE.LatheGeometry(dome, 96), glass);
    cover.rotation.x = -Math.PI / 2;
    cover.position.set(-4.36, cy, 0);
    facing(new THREE.RingGeometry(0.44, 0.47, 96), solid(0x1b1e26, 0.3, { metalness: 0.7 }), -4.36, cy, -1.093);
    facing(new THREE.RingGeometry(0.25, 0.4, 96), solid(0x0b0e15, 0.2, { metalness: 0.6 }), -4.36, cy, -1.0935);
    facing(new THREE.CircleGeometry(0.21, 64), solid(0x0a1130, 0.06), -4.36, cy, -1.094);
  }
  facing(new THREE.CircleGeometry(0.22, 48), solid(0xd8d3c6, 0.35), -3.92, 3.26, -0.916);
  facing(new THREE.CircleGeometry(0.17, 48), solid(0xf3e7bd, 0.2), -3.92, 3.26, -0.918);
  facing(pill(0.24, 0.1, 0.002), solid(0x0b0b0b, 0.6), -4.79, 3.26, -0.914);
}
