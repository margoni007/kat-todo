'use strict';

/**
 * Pure color and pixel-remapping core for KAT-TODO cat coats.
 * Loads preset definitions from ../shared/coats.json.
 *
 * Exports:
 *   BASE, PRESETS
 *   parseHex6(str)
 *   hexToRgb(hex)
 *   rgbToHex(rgbOrR, g?, b?)
 *   customCoat(furHex, chestHex)
 *   coatFromSettings(settings)
 *   remapPixels(rgbaUint8, targetCoat, base?)
 *   createLruCache(maxEntries?)
 */

const coatsData = require('../shared/coats.json');

const BASE = Object.freeze({ ...coatsData.base });
const PRESETS = Object.freeze(coatsData.presets.map((p) => Object.freeze({ ...p })));
const COLOR_KEYS = Object.freeze(['fur', 'stripe', 'chest', 'outline', 'eye']);
const DEFAULT_CUSTOM_FUR = '9a6a4a';
const DEFAULT_CUSTOM_CHEST = 'f6eee4';
const OUTLINE_FLOOR = Object.freeze([0x12, 0x12, 0x14]);
const HEX6_RE = /^#?([0-9a-f]{6})$/i;

function parseHex6(str) {
  if (typeof str !== 'string') return null;
  const m = HEX6_RE.exec(str.trim());
  return m ? m[1].toLowerCase() : null;
}

function hexToRgb(hex) {
  const norm = parseHex6(hex);
  if (!norm) {
    throw new TypeError(`Invalid 6-char hex color: ${String(hex)}`);
  }
  return [parseInt(norm.slice(0, 2), 16), parseInt(norm.slice(2, 4), 16), parseInt(norm.slice(4, 6), 16)];
}

function clampByte(v) {
  return Math.max(0, Math.min(255, Math.round(v)));
}

function rgbToHex(rgbOrR, g, b) {
  const channels = Array.isArray(rgbOrR) ? rgbOrR : [rgbOrR, g, b];
  return channels
    .slice(0, 3)
    .map((v) => clampByte(v).toString(16).padStart(2, '0'))
    .join('');
}

function customCoat(furHex, chestHex) {
  const fur = parseHex6(furHex) || DEFAULT_CUSTOM_FUR;
  const chest = parseHex6(chestHex) || DEFAULT_CUSTOM_CHEST;
  const [r, g, b] = hexToRgb(fur);
  const lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
  const stripe = rgbToHex(r * 0.84, g * 0.84, b * 0.84);
  const outline = rgbToHex(
    Math.max(OUTLINE_FLOOR[0], r * 0.2),
    Math.max(OUTLINE_FLOOR[1], g * 0.2),
    Math.max(OUTLINE_FLOOR[2], b * 0.2)
  );
  const eye = lum < 0.35 ? 'f2d65c' : '22140c';
  return { id: 'custom', name: 'Custom', fur, stripe, chest, outline, eye };
}

function coatFromSettings(settings) {
  if (settings && settings.coat === 'custom') {
    return customCoat(settings.customFur || DEFAULT_CUSTOM_FUR, settings.customChest || DEFAULT_CUSTOM_CHEST);
  }
  const found = settings && PRESETS.find((c) => c.id === settings.coat);
  return found || PRESETS[0];
}

function remapPixels(rgbaUint8, targetCoat, base = BASE) {
  const map = new Map();
  for (const key of COLOR_KEYS) {
    const srcHex = parseHex6(base[key]);
    const dstHex = parseHex6(targetCoat[key]);
    if (!srcHex || !dstHex) continue;
    const srcRgb = hexToRgb(srcHex);
    const dstRgb = hexToRgb(dstHex);
    const packed = (srcRgb[0] << 16) | (srcRgb[1] << 8) | srcRgb[2];
    map.set(packed, dstRgb);
  }

  let remapped = 0;
  for (let i = 0; i < rgbaUint8.length; i += 4) {
    if (rgbaUint8[i + 3] !== 255) continue;
    const r = rgbaUint8[i];
    const g = rgbaUint8[i + 1];
    const b = rgbaUint8[i + 2];
    const replacement = map.get((r << 16) | (g << 8) | b);
    if (!replacement) continue;
    if (replacement[0] !== r || replacement[1] !== g || replacement[2] !== b) {
      rgbaUint8[i] = replacement[0];
      rgbaUint8[i + 1] = replacement[1];
      rgbaUint8[i + 2] = replacement[2];
      remapped++;
    }
  }
  return remapped;
}

function createLruCache(maxEntries = 24) {
  const limit = Number.isInteger(maxEntries) && maxEntries >= 1 ? maxEntries : 24;
  const map = new Map();

  return {
    get(key) {
      if (!map.has(key)) return undefined;
      const value = map.get(key);
      map.delete(key);
      map.set(key, value);
      return value;
    },
    set(key, value) {
      if (map.has(key)) {
        map.delete(key);
      }
      map.set(key, value);
      while (map.size > limit) {
        const oldestKey = map.keys().next().value;
        map.delete(oldestKey);
      }
    },
    has(key) {
      return map.has(key);
    },
    clear() {
      map.clear();
    },
    get size() {
      return map.size;
    },
  };
}

module.exports = {
  BASE,
  PRESETS,
  parseHex6,
  hexToRgb,
  rgbToHex,
  customCoat,
  coatFromSettings,
  remapPixels,
  createLruCache,
};
