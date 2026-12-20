'use strict';

(() => {
  const c = document.getElementById('c');
  let flip = false;
  let caught = false;
  let coatKey = '';

  async function applyCoat(state) {
    if (!state) return;
    if (state.coats) KatCoat.load(state.coats);
    if (window.KatSfx) window.KatSfx.setEnabled(Boolean(state.soundEnabled));
    const coat = KatCoat.fromState(state);
    const key = [coat.fur, coat.stripe, coat.chest, coat.outline, coat.eye].join('|');
    if (key === coatKey) return;
    coatKey = key;
    try {
      const sheetUrl = await KatCoat.paint(coat);
      c.style.backgroundImage = `url("${sheetUrl}")`;
    } catch (_err) {
      // Fall back to base cat.png sprite sheet.
    }
  }

  function catchCat() {
    if (caught) return;
    caught = true;
    if (window.KatSfx) window.KatSfx.play('catch');
    c.classList.add('poof');
    kat.catCaught();
  }

  function celebrate() {
    c.classList.remove('celebrate');
    void c.offsetWidth;
    c.classList.add('celebrate');
    if (window.KatSfx) window.KatSfx.play('pet');
    kat.catPet();
  }

  kat
    .getCatState()
    .then(applyCoat)
    .catch(() => {});
  kat.onCoatUpdate(applyCoat);

  kat.onCatFrame(({ frame, flip: f }) => {
    c.style.backgroundPosition = `${-frame * 160}px 0`;
    if (f !== flip) {
      flip = f;
      c.classList.toggle('flipped', flip);
    }
  });

  c.addEventListener('mousedown', (e) => {
    if (e.button === 0) catchCat();
  });
  c.addEventListener('contextmenu', (e) => {
    e.preventDefault();
    celebrate();
  });
  c.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      catchCat();
    }
  });
})();
