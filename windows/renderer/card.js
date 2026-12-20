'use strict';

(() => {
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const checkIn = new URLSearchParams(location.search).get('checkin') === '1';
  const DURATION_MS = (checkIn ? 25 : 10) * 1000;

  const wrap = document.getElementById('wrap');
  const card = document.getElementById('card');
  const bgImg = document.getElementById('cardBgImg');
  const titleEl = document.getElementById('cardTitle');
  const subEl = document.getElementById('cardSub');
  const rowsEl = document.getElementById('cardRows');
  const moreEl = document.getElementById('cardMore');
  const addForm = document.getElementById('addForm');
  const addIn = document.getElementById('addIn');
  const footNote = document.getElementById('footNote');
  const snoozeBtn = document.getElementById('snoozeBtn');
  const notTodayBtn = document.getElementById('notTodayBtn');
  const openBtn = document.getElementById('openBtn');
  const closeBtn = document.getElementById('closeBtn');
  const barEl = document.getElementById('bar');

  let remainingMs = DURATION_MS;
  let lastTick = Date.now();
  let hovered = false;
  let inputFocused = false;
  let closing = false;
  let bgBroken = false;
  let lastBgUrl = '';
  let lastHeight = 0;

  const rowNodes = new Map();

  function makeCheckSvg() {
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', '0 0 12 12');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '2.4');
    svg.setAttribute('aria-hidden', 'true');
    const path = document.createElementNS(SVG_NS, 'path');
    path.setAttribute('d', 'M2 6.5l2.6 2.5L10 3');
    svg.appendChild(path);
    return svg;
  }

  function sortItems(items) {
    return [...items].sort((a, b) => {
      if (a.done !== b.done) return a.done ? 1 : -1;
      if (!a.done) {
        const oa = Number.isInteger(a.order) ? a.order : 0;
        const ob = Number.isInteger(b.order) ? b.order : 0;
        if (oa !== ob) return oa - ob;
        return (a.created || 0) - (b.created || 0);
      }
      const ca = typeof a.completedAt === 'number' && Number.isFinite(a.completedAt) ? a.completedAt : -1;
      const cb = typeof b.completedAt === 'number' && Number.isFinite(b.completedAt) ? b.completedAt : -1;
      if (ca !== cb) return cb - ca;
      return (a.order || 0) - (b.order || 0);
    });
  }

  function styleFor(s) {
    if (s.popBg === 'dark' || s.popBg === 'light') return s.popBg;
    if (s.popBg === 'image' && s.bgUrl && !bgBroken) return 'image';
    return s.systemDark ? 'dark' : 'light';
  }

  function notifySize() {
    requestAnimationFrame(() => {
      const h = wrap.offsetHeight;
      if (h > 0 && h !== lastHeight) {
        lastHeight = h;
        kat.cardSize(h);
      }
    });
  }

  function createRowNode(item) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'crow';
    btn.dataset.id = item.id;

    const chk = document.createElement('span');
    chk.className = 'chk';
    chk.setAttribute('aria-hidden', 'true');
    chk.appendChild(makeCheckSvg());

    const label = document.createElement('span');
    label.className = 'crow-text';

    btn.appendChild(chk);
    btn.appendChild(label);
    return btn;
  }

  function patchRowNode(btn, item) {
    btn.classList.toggle('done', Boolean(item.done));
    btn.setAttribute('aria-pressed', String(Boolean(item.done)));
    const label = btn.querySelector('.crow-text');
    if (label && label.textContent !== item.text) {
      label.textContent = item.text;
    }
    btn.title = item.text;
  }

  function patchRows(sorted) {
    const shown = sorted.slice(0, 6);
    const keep = new Set(shown.map((it) => it.id));

    for (const [id, node] of rowNodes.entries()) {
      if (!keep.has(id)) {
        node.remove();
        rowNodes.delete(id);
      }
    }

    let cursor = rowsEl.firstElementChild;
    for (const item of shown) {
      let node = rowNodes.get(item.id);
      if (!node) {
        node = createRowNode(item);
        rowNodes.set(item.id, node);
      }
      patchRowNode(node, item);
      if (node !== cursor) {
        rowsEl.insertBefore(node, cursor);
      } else {
        cursor = cursor.nextElementSibling;
      }
    }
  }

  function render(s) {
    if (!s) return;
    if (window.KatSfx) window.KatSfx.setEnabled(Boolean(s.soundEnabled));

    if (s.bgUrl !== lastBgUrl) {
      lastBgUrl = s.bgUrl || '';
      bgBroken = false;
      if (lastBgUrl) bgImg.src = lastBgUrl;
      else bgImg.removeAttribute('src');
    }

    const style = styleFor(s);
    card.className = `card ${style}${closing ? ' out' : ''}`;
    bgImg.hidden = style !== 'image';

    const rawItems = Array.isArray(s.items) ? s.items : [];
    const sorted = Array.isArray(s.cardItems) ? s.cardItems : sortItems(rawItems);
    const openCount = rawItems.filter((t) => !t.done).length;
    const anyDone = rawItems.some((t) => t.done);

    titleEl.textContent = checkIn ? 'Hey!' : openCount ? `To do · ${openCount}` : 'All clear';

    if (checkIn) {
      subEl.hidden = false;
      subEl.textContent = 'Anything I should remind you about today?';
    } else if (rawItems.length === 0) {
      subEl.hidden = false;
      subEl.textContent = 'Nothing on your list. Nice work.';
    } else {
      subEl.hidden = true;
    }

    patchRows(sorted);

    if (sorted.length > 6) {
      moreEl.hidden = false;
      moreEl.textContent = `+ ${sorted.length - 6} more`;
    } else {
      moreEl.hidden = true;
    }

    addForm.hidden = !checkIn;
    notTodayBtn.hidden = !checkIn;
    openBtn.textContent = checkIn ? 'Open app' : 'Open';
    footNote.textContent = checkIn
      ? ''
      : anyDone
        ? "Ticked items move to Archive on the cat's next visit."
        : 'Tick what you finished.';

    notifySize();
  }

  function extend() {
    remainingMs = DURATION_MS;
    lastTick = Date.now();
  }

  function finish(openMain, markDismissed = false) {
    if (closing) return;
    closing = true;
    if (checkIn && markDismissed && typeof kat.markCheckedIn === 'function') {
      try {
        const res = kat.markCheckedIn();
        if (res && typeof res.catch === 'function') res.catch(() => {});
      } catch (_err) {
        // Ignore transient IPC error while dismissing card.
      }
    }
    if (openMain) {
      kat.cardOpen();
      return;
    }
    card.classList.add('out');
    kat.cardClose();
  }

  bgImg.addEventListener('error', () => {
    bgBroken = true;
    bgImg.hidden = true;
    card.classList.remove('image');
    card.classList.add('dark');
  });

  rowsEl.addEventListener('click', (e) => {
    const row = e.target.closest('.crow');
    if (!row || !row.dataset.id) return;
    if (window.KatSfx) window.KatSfx.play('check');
    kat.toggle(row.dataset.id);
    extend();
  });

  addIn.addEventListener('pointerdown', () => {
    kat.cardFocus();
  });
  addIn.addEventListener('focus', () => {
    inputFocused = true;
    kat.cardFocus();
  });
  addIn.addEventListener('blur', () => {
    inputFocused = false;
    lastTick = Date.now();
  });
  addIn.addEventListener('input', extend);

  addForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    const v = addIn.value.trim();
    if (!v) return;
    addIn.value = '';
    try {
      await kat.add({ text: v });
      if (checkIn) await kat.markCheckedIn();
      if (window.KatSfx) window.KatSfx.play('complete');
    } catch (_err) {
      // Ignore transient IPC error; timer still extends.
    }
    extend();
  });

  snoozeBtn.addEventListener('click', async () => {
    try {
      await kat.snooze('15m');
    } catch (_err) {
      // Ignore transient IPC error; timer still extends.
    }
    finish(false);
  });

  closeBtn.addEventListener('click', () => finish(false, true));
  notTodayBtn.addEventListener('click', () => finish(false, true));
  openBtn.addEventListener('click', () => finish(true, false));

  card.addEventListener('mouseenter', () => {
    hovered = true;
  });
  card.addEventListener('mouseleave', () => {
    hovered = false;
    lastTick = Date.now();
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      e.preventDefault();
      finish(false, true);
    }
  });

  if (typeof ResizeObserver === 'function') {
    const ro = new ResizeObserver(notifySize);
    ro.observe(wrap);
  }

  kat.onState(render);
  kat
    .getState()
    .then(render)
    .catch(() => {});

  setInterval(() => {
    const now = Date.now();
    const dt = Math.max(0, now - lastTick);
    lastTick = now;
    if (!closing && !hovered && !inputFocused) {
      remainingMs = Math.max(0, remainingMs - dt);
    }
    const pct = Math.max(0, Math.min(1, remainingMs / DURATION_MS));
    barEl.style.transform = `scaleX(${pct})`;
    if (remainingMs <= 0 && !closing) {
      finish(false);
    }
  }, 100);
})();
