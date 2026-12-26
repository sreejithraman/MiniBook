// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// node make.mjs <captures folder> <output folder> [--draft] [name…]
// Photographs the devices in pictures.mjs with a path tracer, and sets the words over them. A name
// is a picture's, or the start of some ("iphone"). A draft is 0.4 of the size, and
// goes in the output folder's drafts/.
// Scripts/store-assets.sh studio runs this.

import { readFile, mkdir, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import path from 'node:path';
import { buildSync } from 'esbuild';
import puppeteer from 'puppeteer-core';
import separate from './pictures.mjs';
import strips from './strips.mjs';

const pictures = { ...separate, ...strips };

const here = import.meta.dirname;
const [captures, output, ...rest] = process.argv.slice(2);
const draft = rest.includes('--draft'), names = rest.filter((word) => word !== '--draft');
const wanted = Object.entries(pictures).filter(([name]) => !names.length || names.some((start) => name.startsWith(start)));
if (!wanted.length) throw new Error(`No picture is called ${names.join(' or ')}`);
const chrome = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const pixel = createRequire(import.meta.url).resolve('geist/fonts/geist-pixel/GeistPixel-Square.woff2');

const bundle = buildSync({ entryPoints: [path.join(here, 'studio.js')], bundle: true, format: 'esm', write: false }).outputFiles[0].contents;
const files = {
  '/': ['text/html', () => '<style>@font-face { font-family: "Geist Pixel"; src: url(/pixel.woff2) }</style><body><script type="module" src="/studio.js"></script>'],
  '/studio.js': ['text/javascript', () => bundle],
  '/pixel.woff2': ['font/woff2', () => readFile(pixel)],
};
const server = createServer(async (request, response) => {
  const name = decodeURIComponent(request.url);
  const [type, read] = files[name] ?? ['image/png', () => readFile(path.join(captures, path.basename(name)))];
  try {
    const body = await read();
    response.setHeader('content-type', type);
    response.end(body);
  } catch {
    response.statusCode = 404;
    response.end();
  }
}).listen(0, '127.0.0.1');
await new Promise((ready) => server.once('listening', ready));

/** Makes one picture in a browser of its own: the tracer's memory is not given back in one page. */
async function make(picture, size, scale) {
  const browser = await puppeteer.launch({ executablePath: chrome, args: ['--use-angle=metal', '--ignore-gpu-blocklist', '--force-color-profile=srgb'], protocolTimeout: 3_600_000 });
  try {
    const page = await browser.newPage();
    page.on('pageerror', (error) => console.log(`    ${error.message}`));
    await page.goto(`http://127.0.0.1:${server.address().port}/`);
    await page.waitForFunction('window.shoot');
    const png = await page.evaluate((spec) => (spec.shots ? window.strip(spec) : window.shoot(spec)), { ...picture, size, scale, samples: Number(process.env.SAMPLES) || (draft ? 60 : 240) });
    return Buffer.from(png.split(',')[1], 'base64');
  } finally {
    // Chrome can hang on quitting after a long trace, and it has nothing left to save.
    browser.process().kill('SIGKILL');
  }
}

for (const [name, picture] of wanted) {
  const started = Date.now(), scale = draft ? Number(process.env.SCALE) || 0.4 : 1, size = (picture.size ?? picture.full).map((side) => Math.round(side * scale));
  let png;
  for (let attempt = 1; !png; attempt++) {
    try {
      png = await make(picture, size, scale);
    } catch (error) {
      if (attempt === 4) throw error;
      console.log(`    ${name}: ${error.message}. Trying again.`);
    }
  }
  const file = path.join(output, draft ? 'drafts' : '', `${name}.png`);
  await mkdir(path.dirname(file), { recursive: true });
  await writeFile(file, png);
  console.log(`    ${file}  ${size.join('×')}  ${Math.round((Date.now() - started) / 1000)} s`);
}
process.exit(0);
