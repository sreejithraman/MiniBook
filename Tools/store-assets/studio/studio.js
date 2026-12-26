// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import * as THREE from 'three';
import { WebGLPathTracer, PhysicalCamera } from 'three-gpu-pathtracer';
import { duo, slate, DUO_FLOOR } from './devices.js';
import { rooms } from './rooms.js';

const { degToRad, smoothstep } = THREE.MathUtils;
/** The lens, in degrees from top to bottom: long, as for a product photo. */
const FIELD = 16;
const texture = (name) => new Promise((done, fail) => new THREE.TextureLoader().load(`/${name}.png`, done, undefined, () => fail(new Error(`There is no capture called ${name}`))));

/** A room's softboxes as an equirect map around the device: each is a rectangle that faces it. */
function environment({ wall, boxes }) {
  const W = 1024, H = 512, data = new Float32Array(W * H * 4), around = new THREE.Color(wall), up = new THREE.Vector3(0, 1, 0);
  const placed = boxes.map(({ at, size, power, soft = 0.16 }) => {
    const centre = new THREE.Vector3(...at), normal = centre.clone().normalize();
    const right = new THREE.Vector3().crossVectors(Math.abs(normal.y) > 0.99 ? new THREE.Vector3(0, 0, 1) : up, normal).normalize();
    return { distance: centre.length(), normal, right, top: new THREE.Vector3().crossVectors(normal, right), size, colour: new THREE.Color().setScalar(power), soft };
  });
  const ray = new THREE.Vector3(), light = new THREE.Color();
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    // The direction the tracer looks up at this texel.
    const across = ((x + 0.5) / W - 0.5) * 2 * Math.PI, height = ((y + 0.5) / H - 0.5) * Math.PI;
    ray.set(Math.cos(height) * Math.cos(across), Math.sin(height), Math.cos(height) * Math.sin(across));
    light.copy(around);
    for (const box of placed) {
      const facing = ray.dot(box.normal);
      if (facing <= 0.02) continue;
      const reach = box.distance / facing, u = Math.abs(ray.dot(box.right) * reach) / (box.size[0] / 2), v = Math.abs(ray.dot(box.top) * reach) / (box.size[1] / 2);
      const inside = (1 - smoothstep(u, 1 - box.soft, 1 + box.soft)) * (1 - smoothstep(v, 1 - box.soft, 1 + box.soft));
      light.lerp(box.colour, inside);
    }
    data.set([light.r, light.g, light.b, 1], (y * W + x) * 4);
  }
  const map = new THREE.DataTexture(data, W, H, THREE.RGBAFormat, THREE.FloatType);
  map.mapping = THREE.EquirectangularReflectionMapping;
  map.wrapS = THREE.RepeatWrapping;
  map.minFilter = map.magFilter = THREE.LinearFilter;
  map.needsUpdate = true;
  return map;
}

/** Puts a device where a scene wants it, seen from the front, with the room fixed to the camera. */
async function place({ kind, screen, turn = [0, 0, 0], focus = [0, 0, 0], at = [0, 0, 0], tip = 0, floor, ...options }) {
  const root = new THREE.Group(), stand = new THREE.Group(), picture = screen && (await texture(screen));
  root.rotation.set(...turn.map(degToRad));
  const middle = new THREE.Vector3(...focus);
  if (kind === 'duo') {
    stand.rotation.x = degToRad(tip - 90);
    middle.applyAxisAngle(new THREE.Vector3(1, 0, 0), degToRad(tip - 90));
    stand.add(duo({ ...options, texture: picture }));
  } else stand.add(slate(kind, { ...options, texture: picture }));
  if (floor) {
    const ground = new THREE.Mesh(new THREE.PlaneGeometry(900, 900), new THREE.MeshPhysicalMaterial({ side: THREE.DoubleSide, ...floor }));
    ground.position.z = DUO_FLOOR;
    ground.name = 'floor';
    stand.add(ground);
  }
  root.add(stand);
  root.position.copy(middle.applyEuler(root.rotation).negate()).add(new THREE.Vector3(...at));
  return root;
}

/** Chrome says that it lost the graphics only a moment later. Until then, what it reads back is black. */
const turn = () => new Promise((done) => setTimeout(done, 300));

/** Traces what the camera sees, as linear light with the first row at the top. */
async function trace(renderer, scene, camera, samples, screen) {
  const tracer = new WebGLPathTracer(renderer);
  tracer.tiles.setScalar(Math.ceil(Math.max(camera.size.x, camera.size.y) / 450));
  Object.assign(tracer, { renderToCanvas: false, bounces: 5, filterGlossyFactor: 0.25, minSamples: 1, fadeDuration: 0, dynamicLowRes: false, renderDelay: 0, rasterizeScene: false });
  if (screen) tracer.textureSize.set(...screen);
  tracer.setScene(scene, camera);
  // A long drawing can make the system take the graphics away, more so on a busy Mac: that leaves a
  // blank photo, so say so. Small tiles make it rare.
  const context = renderer.getContext();
  await new Promise((done, fail) => {
    const step = () => {
      const until = performance.now() + 200;
      while (performance.now() < until && tracer.samples < samples) tracer.renderSample();
      if (context.isContextLost()) fail(new Error('The system took the graphics away'));
      else if (tracer.samples >= samples) done();
      else requestAnimationFrame(step);
    };
    step();
  });
  const { width, height } = tracer.target, read = new Float32Array(width * height * 4), light = new Float32Array(width * height * 3);
  renderer.readRenderTargetPixels(tracer.target, 0, 0, width, height, read);
  await turn();
  if (context.isContextLost()) throw new Error('The system took the graphics away');
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) for (let c = 0; c < 3; c++) light[(y * width + x) * 3 + c] = read[((height - 1 - y) * width + x) * 4 + c];
  tracer.dispose();
  return light;
}

/** Blurs a plane of numbers: three box blurs, which together are close to a Gaussian. */
function blur(plane, w, h, sigma) {
  const r = Math.max(1, Math.round((Math.sqrt(4 * sigma * sigma + 1) - 1) / 2));
  let from = plane, to = new Float32Array(w * h);
  const pass = (count, length, step, stride) => {
    for (let line = 0; line < count; line++) {
      const at = (i) => line * stride + Math.min(Math.max(i, 0), length - 1) * step;
      let sum = 0;
      for (let i = -r; i <= r; i++) sum += from[at(i)];
      for (let i = 0; i < length; i++) { to[at(i)] = sum / (2 * r + 1); sum += from[at(i + r + 1)] - from[at(i - r)]; }
    }
    [from, to] = [to, from === plane ? new Float32Array(w * h) : from];
  };
  for (let i = 0; i < 3; i++) { pass(h, w, 1, w); pass(w, h, w, 1); }
  return from;
}

/**
 * How much lighter or darker the devices make the plain floor, for each pixel: their shadows, and
 * their screens' light. Smoothed, which saves hours of tracing; less so where a device touches it.
 */
function cast(photo, bare, cover, w, h, scale) {
  const n = w * h, open = new Float32Array(n), result = new Float32Array(n * 3);
  for (let i = 0; i < n; i++) open[i] = cover[i] < 0.004 ? 1 : 0;
  const near = 3 * scale, far = 22 * scale, nearby = blur(open, w, h, near), around = blur(open, w, h, far), wide = blur(open, w, h, 90 * scale);
  for (let c = 0; c < 3; c++) {
    const plane = new Float32Array(n);
    for (let i = 0; i < n; i++) plane[i] = open[i] * Math.min(photo[i * 3 + c] / Math.max(bare[i * 3 + c], 1e-5), 40);
    const small = blur(plane, w, h, near), large = blur(plane, w, h, far), huge = blur(plane, w, h, 90 * scale);
    for (let i = 0; i < n; i++) {
      const broad = around[i] > 0.02 ? large[i] / around[i] : huge[i] / Math.max(wide[i], 1e-3), close = nearby[i] > 0.02 ? small[i] / nearby[i] : broad;
      const change = close + (broad - close) * smoothstep(around[i], 0.72, 0.98) - 1;
      // Far from the device the page keeps its own colour exactly.
      result[i * 3 + c] = 1 + change * smoothstep(Math.abs(change), 0.015, 0.09);
    }
  }
  return result;
}

const toLight = (v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
const toScreen = (v) => (v <= 0.0031308 ? v * 12.92 : 1.055 * v ** (1 / 2.4) - 0.055);

/** Photographs a scene over a page. `crop` is the part of the scene's own frame to make. */
async function photograph(renderer, page, scene, [w, h], samples, scale) {
  const { room, tall, frame = [w, h], crop = [0, 0], device, floor } = scene;
  renderer.setSize(w, h);
  const set = new THREE.Scene(), night = new THREE.Color(0);
  set.environment = environment(rooms[room]);
  set.background = night;
  const model = await place({ ...device, floor });
  set.add(model);
  const camera = new PhysicalCamera(FIELD, frame[0] / frame[1], 1, 900);
  camera.size = new THREE.Vector2(w, h);
  camera.position.z = tall / 2 / Math.tan(degToRad(FIELD / 2));
  camera.setViewOffset(...frame, ...crop, w, h);
  camera.bokehSize = 0;
  camera.updateProjectionMatrix();
  set.updateMatrixWorld(true);
  let screen;
  set.traverse((o) => { screen ??= o.material?.emissiveMap?.image; });
  const photo = await trace(renderer, set, camera, samples, screen && [screen.width, screen.height]);
  let bare;
  if (floor) {
    model.traverse((o) => { if (o.isMesh && o.name !== 'floor') o.visible = false; });
    bare = await trace(renderer, set, camera, Math.ceil(samples / 3));
    model.traverse((o) => { o.visible = true; });
  }
  // Where the devices are, white on black, through the same lens.
  const white = new THREE.MeshPhysicalMaterial({ color: 0, roughness: 1, specularIntensity: 0, emissive: 0xffffff, side: THREE.DoubleSide });
  set.environment = null;
  set.traverse((o) => { if (o.name === 'floor') o.visible = false; else if (o.isMesh) o.material = white; });
  const mask = await trace(renderer, set, camera, 64), n = w * h, cover = Float32Array.from({ length: n }, (_, i) => Math.min(mask[i * 3], 1));
  const smooth = floor && blurred(bare, w, h, 24 * scale), falls = floor && cast(photo, smooth, cover, w, h, scale);
  // At a silhouette the photo has some floor in it: take the device's own light from the nearest
  // pixels that are all device. From any further in, a rim's thin dark edge would come out as dashes.
  const own = (i) => {
    const x = i % w, y = (i - x) / w, sum = [0, 0, 0];
    let weight = 0;
    for (let v = Math.max(y - 2, 0); v <= Math.min(y + 2, h - 1); v++) for (let u = Math.max(x - 2, 0); u <= Math.min(x + 2, w - 1); u++) {
      if (cover[v * w + u] <= 0.985) continue;
      const part = Math.exp(-2 * ((u - x) ** 2 + (v - y) ** 2));
      weight += part;
      for (let c = 0; c < 3; c++) sum[c] += part * Math.min(photo[(v * w + u) * 3 + c], 1);
    }
    return weight && sum.map((light) => light / weight);
  };
  const { data } = page;
  for (let i = 0; i < n; i++) {
    const clear = 1 - cover[i], edge = falls && cover[i] > 0.002 && cover[i] <= 0.985 && own(i);
    for (let c = 0; c < 3; c++) {
      const under = toLight(data[i * 4 + c] / 255), change = falls ? falls[i * 3 + c] : 1;
      let light = under * change * clear;
      if (edge) light += edge[c] * cover[i];
      else if (cover[i] > 0.002) light += photo[i * 3 + c] - (falls ? smooth[i * 3 + c] * change * clear : 0);
      // Dithered, or the long gradients would show bands.
      data[i * 4 + c] = toScreen(Math.min(Math.max(light, 0), 1)) * 255 + (falls && clear > 0.99 && Math.abs(change - 1) > 0.002 ? Math.random() - 0.5 : 0);
    }
  }
  return page;
}

function blurred(light, w, h, sigma) {
  const result = new Float32Array(light.length), plane = new Float32Array(w * h);
  for (let c = 0; c < 3; c++) {
    for (let i = 0; i < plane.length; i++) plane[i] = light[i * 3 + c];
    const soft = blur(plane.slice(), w, h, sigma);
    for (let i = 0; i < plane.length; i++) result[i * 3 + c] = soft[i];
  }
  return result;
}

// MARK: The page

const LIME = ['#9ece6a', '#6c8f4e', '#41553a', '#2c3a2f'];
const noise = (x, y) => { const n = Math.sin(x * 127.1 + y * 311.7) * 43758.5453; return n - Math.floor(n); };

/** Omarchy's scattered cells, which gather towards the page's right edge and keep off the words. */
function drawCells(context, [x0, y0, w, h], scale, words) {
  const size = Math.round(20 * scale), step = Math.round(36 * scale);
  for (let j = 0; j * step < h; j++) for (let i = 0; i * step < w; i++) {
    if (noise(i, j) >= Math.max(0, (i * step) / w - 0.55) * 0.3) continue;
    const x = x0 + i * step, y = y0 + j * step;
    if (x + 2 * step > words.left && x - 2 * step < words.right && y + step > words.top && y - step < words.bottom) continue;
    context.globalAlpha = 0.25 + 0.75 * noise(i * 3.1, j * 5.3);
    context.fillStyle = LIME[Math.floor(noise(i * 1.3, j * 2.9) * LIME.length)];
    context.fillRect(x, y, size, size);
  }
  context.globalAlpha = 1;
}

/** Where a half's words go. `x` and `y` are fractions of the picture, `size` of its width. */
async function layWords(context, { text, x, y, size, align = 'left', middle, ink, bold }, omarchy) {
  const { width, height } = context.canvas, px = size * width, line = px * (omarchy ? 1 : 1.03), rows = text.split('\n');
  context.font = omarchy ? `400 ${px}px 'Geist Pixel'` : `600 ${px}px 'SF Pro Display'`;
  await document.fonts.load(context.font);
  context.letterSpacing = `${(omarchy ? -0.06 : -0.035) * px}px`;
  context.textAlign = align;
  context.textBaseline = 'alphabetic';
  const top = y * height - (middle ? (line * rows.length) / 2 : 0), long = Math.max(...rows.map((row) => context.measureText(row).width)), left = x * width - (align === 'right' ? long : 0);
  return { rows, px, line, ink, bold, x: x * width, left, right: left + long, top, bottom: top + line * rows.length };
}

/** Sets the words that `layWords` has just laid. */
function setWords(context, { rows, px, line, x, top, ink: chosen, bold }, omarchy) {
  rows.forEach((row, i) => {
    const base = top + i * line + px * 0.86;
    if (chosen) context.fillStyle = chosen;
    else if (omarchy) {
      const ink = context.createLinearGradient(0, base - px * 0.78, 0, base + px * 0.12);
      for (const [at, colour] of [[0, '#e6f3d4'], [0.4, '#b9dd92'], [0.62, '#9ece6a'], [1, '#7ba352']]) ink.addColorStop(at, colour);
      context.fillStyle = ink;
    } else context.fillStyle = '#1d1d1f';
    // Geist Pixel has one weight: a line around it makes it bolder.
    if (bold) Object.assign(context, { strokeStyle: context.fillStyle, lineWidth: bold * px, lineJoin: 'miter' }).strokeText(row, x, base);
    context.fillText(row, x, base);
  });
}

/** A canvas to draw on. It is opaque, because the App Store refuses an alpha channel. */
const pageContext = (canvas) => canvas.getContext('2d', { alpha: false, willReadFrequently: true });

/** Draws on a new canvas. The system can take that away too, and then it is black, so draw it again. */
async function drawn(width, height, draw) {
  for (let attempt = 1; ; attempt++) {
    const canvas = new OffscreenCanvas(width, height), context = pageContext(canvas), result = await draw(context, canvas);
    await turn();
    if (!context.isContextLost()) return result;
    if (attempt === 5) throw new Error('The system took the page away');
  }
}

/** A canvas as a PNG data URL. */
const asPNG = async (canvas) => {
  const file = await canvas.convertToBlob({ type: 'image/png' });
  return new Promise((done) => { const reader = new FileReader(); reader.onload = () => done(reader.result); reader.readAsDataURL(file); });
};

/** Makes a picture from pictures.mjs, as a PNG data URL. */
window.shoot = async ({ size: [width, height], halves, samples, scale }) => {
  const renderer = new THREE.WebGLRenderer({ antialias: false });
  renderer.setPixelRatio(1);
  const canvas = new OffscreenCanvas(width, height), context = pageContext(canvas);
  for (const { omarchy, area, scene, words } of halves) {
    const [x, y, w, h] = area.map((part, i) => Math.round(part * (i % 2 ? height : width)));
    context.fillStyle = omarchy ? '#1a1b26' : '#ffffff';
    context.fillRect(x, y, w, h);
    const laid = await layWords(context, words, omarchy);
    if (omarchy) drawCells(context, [x, y, w, h], scale, laid);
    // A device over the seam is photographed once for each half, in one frame.
    const whole = scene.over && { frame: [width, height], crop: [x, y] };
    context.putImageData(await photograph(renderer, context.getImageData(x, y, w, h), { ...scene, ...whole }, [w, h], samples, scale), x, y);
    setWords(context, laid, omarchy);
  }
  return asPNG(canvas);
};

// MARK: A strip

const NIGHT = '#1a1b26';
/** A strip's page: two bands, or one day that turns to night. */
function drawPage(context, page, W, H, scale) {
  if (page.bands) {
    context.fillStyle = '#ffffff';
    context.fillRect(0, 0, W, H / 2);
    context.fillStyle = NIGHT;
    context.fillRect(0, H / 2, W, H / 2);
    return;
  }
  const lean = (page.lean ?? 0) * H, sky = context.createLinearGradient(0, H / 2 - lean / 2, W, H / 2 + lean / 2);
  for (const [at, colour] of page.sky) sky.addColorStop(at, colour);
  context.fillStyle = sky;
  context.fillRect(0, 0, W, H);
}

/** Omarchy's cells over a strip's night, thick and thin along it, and never on a word. */
function drawStripCells(context, [x0, y0, w, h], scale, laid, density) {
  const size = Math.round(20 * scale), step = Math.round(36 * scale);
  for (let j = 0; j * step < h; j++) for (let i = 0; i * step < w; i++) {
    if (noise(i, j) >= density((i * step) / w, (j * step) / h)) continue;
    const x = x0 + i * step, y = y0 + j * step, clear = 2 * step;
    if (laid.some((word) => x + clear > word.left && x - clear < word.right && y + clear > word.top && y - clear < word.bottom)) continue;
    context.globalAlpha = 0.25 + 0.75 * noise(i * 3.1, j * 5.3);
    context.fillStyle = LIME[Math.floor(noise(i * 1.3, j * 2.9) * LIME.length)];
    context.fillRect(x, y, size, size);
  }
  context.globalAlpha = 1;
}

const plainRenderer = () => { const renderer = new THREE.WebGLRenderer({ antialias: false }); renderer.setPixelRatio(1); return renderer; };
/** Makes a whole strip, from which the frames are cut. Everything is in full-size pixels. */
window.strip = async ({ full: [W, H], page, shots, words, samples, scale }) => {
  let renderer;
  const width = Math.round(W * scale), height = Math.round(H * scale), laid = [];
  // Between drawings the strip is plain numbers, which outlive the graphics.
  const whole = await drawn(width, height, async (context) => {
    drawPage(context, page, width, height, scale);
    laid.length = 0;
    for (const word of words) laid.push(await layWords(context, { ...word, x: word.x / W, y: word.y / H, size: word.size / W }, word.pixel));
    const wave = (x) => 0.5 + 0.5 * Math.sin(x * 23) * Math.sin(x * 7 + 1);
    if (page.bands) drawStripCells(context, [0, height / 2, width, height / 2], scale, laid, (x) => 0.012 + 0.075 * wave(x) ** 2);
    else drawStripCells(context, [0, 0, width, height], scale, laid, (x, y) => Math.max(0, x - page.stars) * 0.16 * (0.35 + 0.65 * wave(x + y * 0.4)));
    return context.getImageData(0, 0, width, height);
  });
  const rows = (left, top, part, copy) => { for (let j = 0; j < part.height; j++) copy(((top + j) * width + left) * 4, j * part.width * 4, part.width * 4); };
  const take = (left, top, w, h) => { const part = new ImageData(w, h); rows(left, top, part, (from, to, long) => part.data.set(whole.data.subarray(from, from + long), to)); return part; };
  const put = (part, left, top) => rows(left, top, part, (to, from, long) => whole.data.set(part.data.subarray(from, from + long), to));
  for (const [index, { area, clip = [0, 0, W, H], fade, ...scene }] of shots.entries()) {
    // What is off the strip isn't made, but the lens still sees the whole area.
    const [x, y, w, h] = area.map((side) => Math.round(side * scale)), [cx, cy, cw, ch] = clip.map((side) => Math.round(side * scale)), left = Math.max(x, cx, 0), top = Math.max(y, cy, 0), right = Math.min(x + w, cx + cw, width), bottom = Math.min(y + h, cy + ch, height), size = [right - left, bottom - top];
    // A strip takes hours at full size, so a lost graphics context costs one shot, not all of them.
    let over;
    for (let attempt = 1; !over; attempt++) {
      try {
        renderer ??= plainRenderer();
        over = await photograph(renderer, take(left, top, ...size), { ...scene, frame: [w, h], crop: [left - x, top - y] }, size, samples, scale);
      } catch (error) {
        if (attempt === 5) throw error;
        console.log(`Device ${index + 1}: ${error.message}. Trying again.`);
        renderer?.dispose();
        renderer = undefined;
        await new Promise((done) => setTimeout(done, 10_000));
      }
    }
    // A floor ends where its area does: fade it into the page at the sides and the top.
    if (fade) {
      const page = take(left, top, ...size), reach = fade * scale;
      for (let j = 0; j < size[1]; j++) for (let i = 0; i < size[0]; i++) {
        const near = Math.min(left + i - x, x + w - left - i, scene.fadeTop === false ? Infinity : top + j - y) / reach;
        if (near >= 1) continue;
        const keep = Math.max(near, 0) ** 2 * (3 - 2 * Math.max(near, 0)), at = (j * size[0] + i) * 4;
        for (let c = 0; c < 3; c++) over.data[at + c] = page.data[at + c] + (over.data[at + c] - page.data[at + c]) * keep;
      }
    }
    put(over, left, top);
  }
  made = await drawn(width, height, (context) => {
    context.putImageData(whole, 0, 0);
    for (const [i, word] of laid.entries()) {
      context.font = words[i].pixel ? `400 ${word.px}px 'Geist Pixel'` : `600 ${word.px}px 'SF Pro Display'`;
      context.letterSpacing = `${(words[i].pixel ? -0.06 : -0.035) * word.px}px`;
      context.textAlign = words[i].align ?? 'left';
      setWords(context, word, words[i].pixel);
    }
    return context.getImageData(0, 0, width, height);
  });
};
let made;
/** A part of the finished strip. One at a time, because a whole strip is large to pass on. */
window.cut = (x, y, width, height) => drawn(width, height, (context, canvas) => {
  context.putImageData(made, -x, -y);
  return asPNG(canvas);
});
