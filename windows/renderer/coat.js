'use strict';

// Cat coat colour remapper backed by shared/coats.json definitions.
// cat.png is drawn in the ginger coat; every other coat swaps those exact pixels.
// Includes a built-in fallback copy of coats.json so strict CSP (default-src 'none')
// never blocks loading coats before IPC delivers the canonical JSON object.
window.KatCoat = (() => {
  const MAX_CACHE = 24;
  const OUTLINE_FLOOR = [0x12, 0x12, 0x14];
  const HEX6_RE = /^#?([0-9a-f]{6})$/i;

  let BASE = {
    fur: 'e88c3e',
    stripe: 'c46626',
    chest: 'ffeccd',
    outline: '2e180e',
    eye: '22140c',
  };

  let PRESETS = [
    {
      id: 'ginger',
      name: 'Ginger',
      fur: 'e88c3e',
      stripe: 'c46626',
      chest: 'ffeccd',
      outline: '2e180e',
      eye: '22140c',
    },
    {
      id: 'golden',
      name: 'Golden',
      fur: 'f2b43c',
      stripe: 'd8952a',
      chest: 'fff0c8',
      outline: '3a2410',
      eye: '22140c',
    },
    { id: 'cream', name: 'Cream', fur: 'f3d9b1', stripe: 'e0be8f', chest: 'fff6e8', outline: '4a3420', eye: '22140c' },
    { id: 'white', name: 'White', fur: 'f7f6f2', stripe: 'e2e0da', chest: 'ffffff', outline: '3a3a40', eye: '22140c' },
    {
      id: 'grey',
      name: 'Grey tabby',
      fur: '9a9aa2',
      stripe: '76767e',
      chest: 'e6e6ea',
      outline: '2a2a30',
      eye: '22140c',
    },
    {
      id: 'blue',
      name: 'Blue grey',
      fur: '7d8aa3',
      stripe: '65718a',
      chest: 'b4bed0',
      outline: '22283a',
      eye: '22140c',
    },
    { id: 'lilac', name: 'Lilac', fur: 'a99ab8', stripe: '8b7ba0', chest: 'ece5f3', outline: '2e2438', eye: '22140c' },
    { id: 'black', name: 'Black', fur: '3c3c43', stripe: '2c2c32', chest: '55555e', outline: '0f0f12', eye: 'f2d65c' },
    {
      id: 'tuxedo',
      name: 'Tuxedo',
      fur: '34343a',
      stripe: '26262b',
      chest: 'f4f4f0',
      outline: '0e0e10',
      eye: 'f2d65c',
    },
    {
      id: 'chocolate',
      name: 'Chocolate',
      fur: '7a4a32',
      stripe: '5e3726',
      chest: 'c9a189',
      outline: '26140c',
      eye: 'f2d65c',
    },
    { id: 'peach', name: 'Peach', fur: 'f6b08a', stripe: 'e08f68', chest: 'fff1e6', outline: '3e2016', eye: '22140c' },
    {
      id: 'sakura',
      name: 'Sakura',
      fur: 'f6c3d6',
      stripe: 'e3a0bc',
      chest: 'fff0f6',
      outline: '4a2434',
      eye: '22140c',
    },
  ];

  function parseHex6(str) {
    if (typeof str !== 'string') return null;
    const m = HEX6_RE.exec(str.trim());
    return m ? m[1].toLowerCase() : null;
  }

  function hexToRgb(hex) {
    const norm = parseHex6(hex) || '000000';
    return [parseInt(norm.slice(0, 2), 16), parseInt(norm.slice(2, 4), 16), parseInt(norm.slice(4, 6), 16)];
  }

  function rgbToHex(channels) {
    return channels
      .slice(0, 3)
      .map((v) =>
        Math.max(0, Math.min(255, Math.round(v)))
          .toString(16)
          .padStart(2, '0')
      )
      .join('');
  }

  function load(coatsData) {
    if (!coatsData || typeof coatsData !== 'object') return getPresets();
    if (coatsData.base && typeof coatsData.base === 'object') {
      BASE = {
        fur: parseHex6(coatsData.base.fur) || BASE.fur,
        stripe: parseHex6(coatsData.base.stripe) || BASE.stripe,
        chest: parseHex6(coatsData.base.chest) || BASE.chest,
        outline: parseHex6(coatsData.base.outline) || BASE.outline,
        eye: parseHex6(coatsData.base.eye) || BASE.eye,
      };
    }
    if (Array.isArray(coatsData.presets) && coatsData.presets.length > 0) {
      PRESETS = coatsData.presets.map((p) => ({ ...p }));
      api.PRESETS = PRESETS;
    }
    return getPresets();
  }

  function getPresets() {
    return PRESETS.slice();
  }

  function custom(furHex, chestHex) {
    const fur = parseHex6(furHex) || '9a6a4a';
    const chest = parseHex6(chestHex) || 'f6eee4';
    const [r, g, b] = hexToRgb(fur);
    const lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
    const stripe = rgbToHex([r * 0.84, g * 0.84, b * 0.84]);
    const outline = rgbToHex([
      Math.max(OUTLINE_FLOOR[0], r * 0.2),
      Math.max(OUTLINE_FLOOR[1], g * 0.2),
      Math.max(OUTLINE_FLOOR[2], b * 0.2),
    ]);
    const eye = lum < 0.35 ? 'f2d65c' : '22140c';
    return { id: 'custom', name: 'Custom', fur, stripe, chest, outline, eye };
  }

  function fromState(s) {
    if (s && s.coat === 'custom') {
      return custom(s.customFur || '9a6a4a', s.customChest || 'f6eee4');
    }
    return PRESETS.find((c) => c.id === (s && s.coat)) || PRESETS[0];
  }

  // Bounded LRU cache (MAX_CACHE = 24)
  const lru = new Map();

  function cacheGet(key) {
    if (!lru.has(key)) return undefined;
    const val = lru.get(key);
    lru.delete(key);
    lru.set(key, val);
    return val;
  }

  function cacheSet(key, val) {
    if (lru.has(key)) lru.delete(key);
    lru.set(key, val);
    while (lru.size > MAX_CACHE) {
      const oldest = lru.keys().next().value;
      lru.delete(oldest);
    }
  }

  function clearCache() {
    lru.clear();
  }

  let sheetPromise = null;
  function loadSheet() {
    if (sheetPromise) return sheetPromise;
    sheetPromise = new Promise((resolve, reject) => {
      const im = new Image();
      im.onload = () => resolve(im);
      im.onerror = () => {
        sheetPromise = null;
        reject(new Error('Failed to load cat.png sprite sheet'));
      };
      im.src = 'cat.png';
    });
    return sheetPromise;
  }

  async function paint(coat, frame = -1) {
    const c = coat || PRESETS[0];
    const key = [c.fur, c.stripe, c.chest, c.outline, c.eye, frame].join('|');
    const cached = cacheGet(key);
    if (cached) return cached;

    const sheet = await loadSheet();
    const frameW = 40;
    const w = frame < 0 ? sheet.width : frameW;
    const h = sheet.height;
    const cv = document.createElement('canvas');
    cv.width = w;
    cv.height = h;
    const ctx = cv.getContext('2d', { willReadFrequently: true });
    ctx.drawImage(sheet, frame < 0 ? 0 : frame * frameW, 0, w, h, 0, 0, w, h);

    const imgData = ctx.getImageData(0, 0, w, h);
    const px = imgData.data;
    const map = new Map();
    for (const k of Object.keys(BASE)) {
      const srcRgb = hexToRgb(BASE[k]);
      const dstRgb = hexToRgb(c[k] || BASE[k]);
      map.set((srcRgb[0] << 16) | (srcRgb[1] << 8) | srcRgb[2], dstRgb);
    }
    for (let i = 0; i < px.length; i += 4) {
      if (px[i + 3] !== 255) continue;
      const rep = map.get((px[i] << 16) | (px[i + 1] << 8) | px[i + 2]);
      if (rep) {
        px[i] = rep[0];
        px[i + 1] = rep[1];
        px[i + 2] = rep[2];
      }
    }
    ctx.putImageData(imgData, 0, 0);
    const url = cv.toDataURL('image/png');
    cacheSet(key, url);
    return url;
  }

  async function renderIconDataUrl(coat, size = 48) {
    const sheet = await loadSheet();
    const c = coat || PRESETS[0];
    const frameUrl = await paint(c, 9);
    const frameImg = await new Promise((resolve, reject) => {
      const im = new Image();
      im.onload = () => resolve(im);
      im.onerror = () => reject(new Error('Failed to render painted cat icon'));
      im.src = frameUrl;
    });
    const cv = document.createElement('canvas');
    cv.width = size;
    cv.height = size;
    const ctx = cv.getContext('2d');
    ctx.imageSmoothingEnabled = false;
    const srcW = 40;
    const srcH = sheet.height;
    const drawW = size;
    const drawH = Math.round((srcH / srcW) * size);
    const drawY = Math.round((size - drawH) / 2);
    ctx.drawImage(frameImg, 0, 0, srcW, srcH, 0, drawY, drawW, drawH);
    return cv.toDataURL('image/png');
  }

  const api = {
    load,
    getPresets,
    PRESETS,
    custom,
    fromState,
    paint,
    renderIconDataUrl,
    clearCache,
    getCacheSize: () => lru.size,
  };
  return api;
})();
