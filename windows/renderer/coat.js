// Cat colours. cat.png is drawn in the ginger coat; every other coat swaps those exact colours.
window.KatCoat = (() => {
  const BASE = { fur: 'e88c3e', stripe: 'c46626', chest: 'ffeccd', outline: '2e180e', eye: '22140c' };
  const C = (id, name, fur, stripe, chest, outline, eye = '22140c') => ({ id, name, fur, stripe, chest, outline, eye });
  const PRESETS = [
    C('ginger', 'Ginger', ...Object.values(BASE).slice(0, 4)),
    C('golden', 'Golden', 'f2b43c', 'd8952a', 'fff0c8', '3a2410'),
    C('cream', 'Cream', 'f3d9b1', 'e0be8f', 'fff6e8', '4a3420'),
    C('white', 'White', 'f7f6f2', 'e2e0da', 'ffffff', '3a3a40'),
    C('grey', 'Grey tabby', '9a9aa2', '76767e', 'e6e6ea', '2a2a30'),
    C('blue', 'Blue grey', '7d8aa3', '65718a', 'b4bed0', '22283a'),
    C('lilac', 'Lilac', 'a99ab8', '8b7ba0', 'ece5f3', '2e2438'),
    C('black', 'Black', '3c3c43', '2c2c32', '55555e', '0f0f12', 'f2d65c'),
    C('tuxedo', 'Tuxedo', '34343a', '26262b', 'f4f4f0', '0e0e10', 'f2d65c'),
    C('chocolate', 'Chocolate', '7a4a32', '5e3726', 'c9a189', '26140c', 'f2d65c'),
    C('peach', 'Peach', 'f6b08a', 'e08f68', 'fff1e6', '3e2016'),
    C('sakura', 'Sakura', 'f6c3d6', 'e3a0bc', 'fff0f6', '4a2434'),
  ];
  const rgb = h => [0, 2, 4].map(i => parseInt(h.slice(i, i + 2), 16));
  const hex = a => a.map(v => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
  function custom(fur, chest) {
    const [r, g, b] = rgb(fur), lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
    return { id: 'custom', name: 'Custom', fur, chest, stripe: hex([r, g, b].map(v => v * 0.84)),
      outline: hex([r, g, b].map(v => v * 0.2)), eye: lum < 0.35 ? 'f2d65c' : '22140c' };
  }
  function fromState(s) {
    if (s && s.coat === 'custom') return custom(s.customFur || '9a6a4a', s.customChest || 'f6eee4');
    return PRESETS.find(c => c.id === (s && s.coat)) || PRESETS[0];
  }
  let sheet = null;
  const ready = new Promise(res => { const im = new Image(); im.onload = () => { sheet = im; res(); }; im.src = 'cat.png'; });
  const cache = {};
  // Returns a data URL of the sprite sheet (or one frame) painted in the coat.
  async function paint(coat, frame = -1) {
    await ready;
    const key = [coat.fur, coat.stripe, coat.chest, coat.outline, coat.eye, frame].join();
    if (cache[key]) return cache[key];
    const w = frame < 0 ? sheet.width : 40, h = sheet.height;
    const cv = document.createElement('canvas'); cv.width = w; cv.height = h;
    const x = cv.getContext('2d', { willReadFrequently: true });
    x.drawImage(sheet, frame < 0 ? 0 : frame * 40, 0, w, h, 0, 0, w, h);
    const d = x.getImageData(0, 0, w, h), p = d.data, map = {};
    for (const k of Object.keys(BASE)) map[parseInt(BASE[k], 16)] = rgb(coat[k]);
    for (let i = 0; i < p.length; i += 4) {
      if (p[i + 3] !== 255) continue;
      const n = map[(p[i] << 16) | (p[i + 1] << 8) | p[i + 2]];
      if (n) { p[i] = n[0]; p[i + 1] = n[1]; p[i + 2] = n[2]; }
    }
    x.putImageData(d, 0, 0);
    return (cache[key] = cv.toDataURL());
  }
  return { PRESETS, custom, fromState, paint };
})();
