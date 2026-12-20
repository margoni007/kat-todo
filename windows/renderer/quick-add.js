'use strict';

(() => {
  const form = document.getElementById('qaForm');
  const input = document.getElementById('quickIn');

  function applyTheme(info) {
    if (!info) return;
    const mode = info.theme === 'dark' || info.theme === 'light' ? info.theme : info.systemDark ? 'dark' : 'light';
    document.documentElement.dataset.theme = mode;
    if (window.KatSfx) window.KatSfx.setEnabled(Boolean(info.soundEnabled));
  }

  function focusInput() {
    requestAnimationFrame(() => input.focus());
  }

  kat
    .getTheme()
    .then(applyTheme)
    .catch(() => {
      document.documentElement.dataset.theme = 'dark';
    });

  window.addEventListener('focus', () => {
    kat
      .getTheme()
      .then(applyTheme)
      .catch(() => {});
    focusInput();
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      e.preventDefault();
      input.value = '';
      kat.close();
    }
  });

  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const text = input.value.trim();
    if (!text) {
      kat.close();
      return;
    }
    input.value = '';
    try {
      await kat.add({ text });
      if (window.KatSfx) window.KatSfx.play('check');
    } catch (_err) {
      // Close bar even if IPC rejects.
    }
    kat.close();
  });

  focusInput();
})();
