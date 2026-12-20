'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');

const coat = require('../lib/coat-core');

function paethPredictor(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

/**
 * Zero-dependency decoder for non-interlaced 8-bit RGBA PNG files.
 */
function decodeRgbaPng(filePath) {
  const buf = fs.readFileSync(filePath);
  const sig = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  assert.ok(buf.subarray(0, 8).equals(sig), 'valid PNG signature');

  let width = 0;
  let height = 0;
  const idatChunks = [];
  let off = 8;
  while (off < buf.length) {
    const len = buf.readUInt32BE(off);
    const type = buf.subarray(off + 4, off + 8).toString('ascii');
    const data = buf.subarray(off + 8, off + 8 + len);
    if (type === 'IHDR') {
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      assert.equal(data[8], 8, '8-bit depth');
      assert.equal(data[9], 6, 'RGBA color type');
      assert.equal(data[12], 0, 'non-interlaced');
    } else if (type === 'IDAT') {
      idatChunks.push(data);
    } else if (type === 'IEND') {
      break;
    }
    off += 12 + len;
  }

  const raw = zlib.inflateSync(Buffer.concat(idatChunks));
  const bpp = 4;
  const stride = width * bpp;
  const out = new Uint8Array(height * stride);

  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)];
    const rowIn = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
    const rowOut = out.subarray(y * stride, (y + 1) * stride);
    const prevOut = y > 0 ? out.subarray((y - 1) * stride, y * stride) : null;

    for (let x = 0; x < stride; x++) {
      const left = x >= bpp ? rowOut[x - bpp] : 0;
      const up = prevOut ? prevOut[x] : 0;
      const upLeft = prevOut && x >= bpp ? prevOut[x - bpp] : 0;
      let val = rowIn[x];
      if (filter === 1) val = (val + left) & 0xff;
      else if (filter === 2) val = (val + up) & 0xff;
      else if (filter === 3) val = (val + ((left + up) >> 1)) & 0xff;
      else if (filter === 4) val = (val + paethPredictor(left, up, upLeft)) & 0xff;
      else assert.equal(filter, 0, `unknown PNG filter ${filter}`);
      rowOut[x] = val;
    }
  }

  return { width, height, rgba: out };
}

test('every non-ginger preset remaps all base cat.png colors with 0 stray ginger pixels left', () => {
  const pngPath = path.resolve(__dirname, '../../assets/cat.png');
  const { rgba } = decodeRgbaPng(pngPath);
  const colorKeys = ['fur', 'stripe', 'chest', 'outline', 'eye'];

  // Verify all base colors actually exist in cat.png
  const baseCounts = new Map();
  for (const k of colorKeys) {
    baseCounts.set(coat.BASE[k], 0);
  }
  for (let i = 0; i < rgba.length; i += 4) {
    if (rgba[i + 3] !== 255) continue;
    const hex = coat.rgbToHex(rgba[i], rgba[i + 1], rgba[i + 2]);
    if (baseCounts.has(hex)) baseCounts.set(hex, baseCounts.get(hex) + 1);
  }
  for (const k of colorKeys) {
    assert.ok(baseCounts.get(coat.BASE[k]) > 0, `cat.png contains base ${k} (${coat.BASE[k]})`);
  }

  const nonGinger = coat.PRESETS.filter((p) => p.id !== 'ginger');
  assert.ok(nonGinger.length >= 11);

  for (const preset of nonGinger) {
    const copy = new Uint8Array(rgba);
    const changed = coat.remapPixels(copy, preset);
    assert.ok(changed > 0, `${preset.id} should remap pixels`);

    const strayKeys = new Set(colorKeys.filter((k) => preset[k] !== coat.BASE[k]).map((k) => coat.BASE[k]));
    const targetPresent = new Set();
    for (let i = 0; i < copy.length; i += 4) {
      if (copy[i + 3] !== 255) continue;
      const hex = coat.rgbToHex(copy[i], copy[i + 1], copy[i + 2]);
      assert.equal(strayKeys.has(hex), false, `Preset ${preset.id} left stray ginger base pixel #${hex}`);
      targetPresent.add(hex);
    }
    for (const k of colorKeys) {
      assert.ok(targetPresent.has(preset[k]), `Preset ${preset.id} produced expected ${k} color #${preset[k]}`);
    }
  }
});

test('customCoat enforces minimum outline channel floor (#121214) for ultra-dark fur', () => {
  const blackCustom = coat.customCoat('000000', 'ffffff');
  assert.equal(blackCustom.id, 'custom');
  assert.equal(blackCustom.outline, '121214');
  assert.equal(blackCustom.eye, 'f2d65c');

  const [r, g, b] = coat.hexToRgb(coat.customCoat('0a0a0a', 'eeeeee').outline);
  assert.ok(r >= 0x12 && g >= 0x12 && b >= 0x14);

  const brightCustom = coat.customCoat('#ffffff', '#112233');
  assert.equal(brightCustom.fur, 'ffffff');
  assert.equal(brightCustom.chest, '112233');
  assert.equal(brightCustom.eye, '22140c');
  assert.equal(brightCustom.outline, '333333');
});

test('coatFromSettings resolves presets, custom, and falls back to ginger', () => {
  assert.equal(coat.coatFromSettings({ coat: 'tuxedo' }).id, 'tuxedo');
  assert.equal(coat.coatFromSettings({ coat: 'missing' }).id, 'ginger');
  assert.equal(coat.coatFromSettings(null).id, 'ginger');
  const custom = coat.coatFromSettings({ coat: 'custom', customFur: '223344', customChest: 'eeddcc' });
  assert.equal(custom.id, 'custom');
  assert.equal(custom.fur, '223344');
  assert.equal(custom.chest, 'eeddcc');
});

test('parseHex6, hexToRgb, and rgbToHex normalize and validate properly', () => {
  assert.equal(coat.parseHex6('#A1B2C3'), 'a1b2c3');
  assert.equal(coat.parseHex6('e88c3e'), 'e88c3e');
  assert.equal(coat.parseHex6('fff'), null);
  assert.equal(coat.parseHex6('zzzzzz'), null);
  assert.deepEqual(coat.hexToRgb('e88c3e'), [0xe8, 0x8c, 0x3e]);
  assert.throws(() => coat.hexToRgb('nope'), TypeError);
  assert.equal(coat.rgbToHex([255, 0, 128]), 'ff0080');
  assert.equal(coat.rgbToHex(-10, 300, 16), '00ff10');
});

test('createLruCache evicts least recently used entry at 24 entries', () => {
  const lru = coat.createLruCache(24);
  for (let i = 0; i < 24; i++) {
    lru.set(`k${i}`, i);
  }
  assert.equal(lru.size, 24);
  assert.equal(lru.get('k0'), 0); // refresh k0 so k1 becomes oldest
  lru.set('k24', 24);
  assert.equal(lru.size, 24);
  assert.equal(lru.has('k0'), true);
  assert.equal(lru.has('k1'), false);
  assert.equal(lru.has('k24'), true);

  lru.clear();
  assert.equal(lru.size, 0);
});
