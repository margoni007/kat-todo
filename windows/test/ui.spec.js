'use strict';

const fs = require('fs');
const path = require('path');
const http = require('http');
const { test, expect } = require('@playwright/test');

const RENDERER_DIR = path.resolve(__dirname, '..', 'renderer');
const SCREENS_DIR = path.resolve(__dirname, '..', 'test-results', 'screens');

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.ttf': 'font/ttf',
  '.svg': 'image/svg+xml',
};

function startServer() {
  return new Promise((resolve, reject) => {
    const server = http.createServer((req, res) => {
      const reqUrl = new URL(req.url || '/', 'http://127.0.0.1');
      let relPath = decodeURIComponent(reqUrl.pathname);
      if (relPath === '/favicon.ico') {
        res.writeHead(204);
        res.end();
        return;
      }
      if (relPath === '/') relPath = '/main.html';
      const filePath = path.resolve(RENDERER_DIR, '.' + relPath);
      if (!filePath.startsWith(RENDERER_DIR + path.sep) || !fs.existsSync(filePath)) {
        res.writeHead(404);
        res.end('Not found');
        return;
      }
      const ext = path.extname(filePath).toLowerCase();
      res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
      fs.createReadStream(filePath).pipe(res);
    });
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({ server, baseUrl: `http://127.0.0.1:${addr.port}` });
    });
  });
}

function buildMockInitScript(overrides = {}) {
  return `
    (() => {
      const today = (() => {
        const d = new Date();
        return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
      })();
      const tomorrow = (() => {
        const d = new Date();
        d.setDate(d.getDate() + 1);
        return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
      })();
      const nowSec = Math.floor(Date.now() / 1000);
      const stateListeners = [];
      const countdownListeners = [];
      const toastListeners = [];
      const calls = [];
      const undoStack = [];

      const defaultState = {
        schemaVersion: 2,
        items: [
          { id: 't1', text: 'Ship KAT-TODO v2 release', done: false, created: nowSec - 600, completedAt: null, due: today, priority: 'high', order: 0 },
          { id: 't2', text: 'Review cat coat swatches', done: false, created: nowSec - 500, completedAt: null, due: tomorrow, priority: 'normal', order: 1 },
          { id: 't3', text: '<img src=x onerror=window.__xss=1>', done: false, created: nowSec - 400, completedAt: null, due: null, priority: 'none', order: 2 },
          { id: 't4', text: 'Feed the pixel cat', done: true, created: nowSec - 300, completedAt: nowSec - 60, due: null, priority: 'normal', order: 3 },
        ],
        archive: [
          { id: 'a1', text: 'Archive old drafts', created: nowSec - 7200, completedAt: nowSec - 3600, due: null, priority: 'normal' },
          { id: 'a2', text: 'Yesterday check-in task', created: nowSec - 90000, completedAt: nowSec - 86400, due: null, priority: 'high' },
        ],
        every: 3600,
        popOn: true,
        snoozeUntil: 0,
        theme: 'dark',
        popBg: 'dark',
        bgUrl: '/led.jpg?q="quote)(paren"',
        bgStamp: 123,
        dailyCheckIn: true,
        openAtLogin: true,
        openAtLoginMismatch: false,
        coat: 'ginger',
        customFur: '9a6a4a',
        customChest: 'f6eee4',
        quietHours: { enabled: false, start: '22:00', end: '08:00' },
        pauseInFullscreen: true,
        soundEnabled: false,
        globalHotkey: 'CommandOrControl+Shift+K',
        hotkeyActive: true,
        hotkeyError: '',
        appVersion: '2.0.1',
        canUndo: false,
        undoLabel: null,
        systemDark: true,
        inQuietHours: false,
        isSnoozed: false,
        minutesToNext: 42,
        recoveryWarning: '',
      };

      const overrides = ${JSON.stringify(overrides)};
      const state = Object.assign({}, defaultState, overrides);

      function sortForCard(items) {
        return [...items].sort((a, b) => {
          if (a.done !== b.done) return a.done ? 1 : -1;
          if (!a.done) return (a.order || 0) - (b.order || 0);
          return (b.completedAt || -1) - (a.completedAt || -1);
        });
      }

      function snapshot() {
        return JSON.parse(JSON.stringify(Object.assign({}, state, { cardItems: sortForCard(state.items) })));
      }

      function emitState() {
        const snap = snapshot();
        for (const fn of stateListeners) fn(snap);
      }

      window.__mockKat = {
        calls,
        getState: snapshot,
        emitState,
        emitCountdown(info) {
          for (const fn of countdownListeners) fn(info);
        },
        emitToast(info) {
          for (const fn of toastListeners) fn(info);
        },
        setState(patch) {
          Object.assign(state, patch);
          emitState();
        },
      };

      window.kat = {
        getState: async () => snapshot(),
        onState: fn => { stateListeners.push(fn); return () => {}; },
        onCountdown: fn => { countdownListeners.push(fn); return () => {}; },
        onToast: fn => { toastListeners.push(fn); return () => {}; },
        add: async payload => {
          calls.push(['add', payload]);
          const inp = typeof payload === 'string' ? { text: payload } : payload;
          const item = {
            id: 'n' + Date.now() + Math.random().toString(36).slice(2, 5),
            text: String(inp.text || '').trim(),
            done: false,
            created: Math.floor(Date.now() / 1000),
            completedAt: null,
            due: inp.due || null,
            priority: inp.priority || 'normal',
            order: state.items.length,
          };
          state.items.push(item);
          emitState();
          return { ok: true, item };
        },
        update: async (id, patch) => {
          calls.push(['update', id, patch]);
          const it = state.items.find(x => x.id === id);
          if (!it) return { ok: false };
          Object.assign(it, patch);
          emitState();
          return { ok: true, item: it };
        },
        toggle: async id => {
          calls.push(['toggle', id]);
          const it = state.items.find(x => x.id === id);
          if (!it) return { ok: false };
          it.done = !it.done;
          it.completedAt = it.done ? Math.floor(Date.now() / 1000) : null;
          emitState();
          return { ok: true, done: it.done };
        },
        remove: async id => {
          calls.push(['remove', id]);
          undoStack.push(JSON.parse(JSON.stringify({ items: state.items, archive: state.archive })));
          state.items = state.items.filter(x => x.id !== id);
          state.canUndo = true;
          emitState();
          return { ok: true, canUndo: true };
        },
        reorder: async ids => {
          calls.push(['reorder', ids]);
          const byId = new Map(state.items.map(x => [x.id, x]));
          state.items = ids.map((id, i) => Object.assign({}, byId.get(id), { order: i })).filter(Boolean);
          emitState();
          return { ok: true, changed: true };
        },
        archiveFinished: async () => {
          calls.push(['archiveFinished']);
          const done = state.items.filter(x => x.done);
          if (!done.length) return { ok: true, count: 0 };
          undoStack.push(JSON.parse(JSON.stringify({ items: state.items, archive: state.archive })));
          state.items = state.items.filter(x => !x.done);
          for (const d of done) state.archive.push({ id: d.id, text: d.text, created: d.created, completedAt: d.completedAt || Math.floor(Date.now() / 1000), due: d.due, priority: d.priority });
          state.canUndo = true;
          emitState();
          return { ok: true, count: done.length, canUndo: true };
        },
        restoreArchived: async id => {
          calls.push(['restoreArchived', id]);
          const idx = state.archive.findIndex(x => x.id === id);
          if (idx === -1) return { ok: false };
          const [entry] = state.archive.splice(idx, 1);
          state.items.push({ id: entry.id, text: entry.text, done: false, created: entry.created, completedAt: null, due: entry.due, priority: entry.priority, order: state.items.length });
          emitState();
          return { ok: true };
        },
        deleteArchived: async id => {
          calls.push(['deleteArchived', id]);
          state.archive = state.archive.filter(x => x.id !== id);
          emitState();
          return { ok: true };
        },
        clearArchive: async () => {
          calls.push(['clearArchive']);
          const c = state.archive.length;
          undoStack.push(JSON.parse(JSON.stringify({ items: state.items, archive: state.archive })));
          state.archive = [];
          emitState();
          return { ok: true, count: c };
        },
        undo: async () => {
          calls.push(['undo']);
          const snap = undoStack.pop();
          if (!snap) return { ok: false };
          state.items = snap.items;
          state.archive = snap.archive;
          state.canUndo = undoStack.length > 0;
          emitState();
          return { ok: true };
        },
        set: async (key, val) => {
          calls.push(['set', key, val]);
          state[key] = val;
          emitState();
          return { ok: true };
        },
        snooze: async preset => {
          calls.push(['snooze', preset]);
          state.snoozeUntil = preset === 'resume' ? 0 : Date.now() + 15 * 60000;
          emitState();
          return { ok: true };
        },
        markCheckedIn: async () => {
          calls.push(['markCheckedIn']);
          return { ok: true };
        },
        chooseImage: async () => ({ ok: false, canceled: true }),
        clearImage: async () => { state.bgUrl = ''; if (state.popBg === 'image') state.popBg = 'auto'; emitState(); return { ok: true }; },
        sendCat: async checkIn => { calls.push(['sendCat', checkIn]); return { ok: true }; },
        openQuickAdd: async () => { calls.push(['openQuickAdd']); return { ok: true }; },
        exportBackup: async () => ({ ok: true }),
        importBackup: async mode => ({ ok: true, added: mode === 'merge' ? 1 : 0, replaced: mode === 'replace' ? 2 : 0 }),
        openDataFolder: async () => ({ ok: true }),
        openReleases: async () => ({ ok: true }),
        setAppIcon: async () => ({ ok: true }),
        dismissRecoveryWarning: async () => { state.recoveryWarning = ''; emitState(); return { ok: true }; },
        cardFocus: () => calls.push(['cardFocus']),
        cardSize: h => calls.push(['cardSize', h]),
        cardClose: () => calls.push(['cardClose']),
        cardOpen: () => calls.push(['cardOpen']),
        getTheme: async () => ({ theme: state.theme, systemDark: state.systemDark, soundEnabled: state.soundEnabled }),
        close: () => calls.push(['close']),
      };
    })();
  `;
}

let srv = null;

test.beforeAll(async () => {
  fs.mkdirSync(SCREENS_DIR, { recursive: true });
  srv = await startServer();
});

test.afterAll(async () => {
  if (srv) await new Promise((resolve) => srv.server.close(resolve));
});

test('main UI: zero errors, XSS safe, no overflow across viewports/tabs/themes, screenshots', async ({ page }) => {
  const errors = [];
  page.on('console', (msg) => {
    if (msg.type() === 'error') errors.push(msg.text());
  });
  page.on('pageerror', (err) => errors.push(err.message));

  await page.addInitScript(
    buildMockInitScript({
      recoveryWarning: 'State file was corrupted; recovered your tasks from backup.',
      popBg: 'image',
    })
  );
  await page.setViewportSize({ width: 460, height: 780 });
  await page.goto(`${srv.baseUrl}/main.html`, { waitUntil: 'networkidle' });

  // XSS must never execute and literal markup must render as text.
  const xssFlag = await page.evaluate(() => window.__xss);
  expect(xssFlag).toBeUndefined();
  await expect(page.locator('.task-text', { hasText: '<img src=x onerror=window.__xss=1>' })).toBeVisible();

  // Recovery warning visible and dismissible.
  await expect(page.locator('#recoveryBanner')).toBeVisible();
  await page.click('#recoveryDismiss');
  await expect(page.locator('#recoveryBanner')).toBeHidden();

  // Capture Tasks Dark screenshot (default 460x780).
  await page.screenshot({ path: path.join(SCREENS_DIR, 'main-tasks-dark.png'), fullPage: true });

  // Verify overflow across 3 viewports, 4 tabs, Dark and Light.
  const viewports = [
    { width: 380, height: 560 },
    { width: 440, height: 800 },
    { width: 520, height: 840 },
  ];
  const tabs = ['tasks', 'archive', 'studio', 'settings'];

  for (const theme of ['dark', 'light']) {
    await page.evaluate((t) => window.__mockKat.setState({ theme: t }), theme);
    for (const vp of viewports) {
      await page.setViewportSize(vp);
      for (const tab of tabs) {
        await page.click(`#tab-${tab}`);
        await page.waitForTimeout(80);
        const overflow = await page.evaluate(() => {
          const docOverflow = document.documentElement.scrollWidth > document.documentElement.clientWidth;
          const sw = document.querySelector('#swatches');
          const swOverflow = sw && sw.offsetParent !== null ? sw.scrollWidth > sw.clientWidth : false;
          return {
            docScroll: document.documentElement.scrollWidth,
            docClient: document.documentElement.clientWidth,
            docOverflow,
            swOverflow,
          };
        });
        expect(
          overflow.docOverflow,
          `doc overflow theme=${theme} vp=${vp.width}x${vp.height} tab=${tab}: ${overflow.docScroll} > ${overflow.docClient}`
        ).toBe(false);
        expect(overflow.swOverflow, `swatches overflow theme=${theme} vp=${vp.width}x${vp.height} tab=${tab}`).toBe(
          false
        );
      }
    }
  }

  // Capture remaining screenshots at 460x780.
  await page.setViewportSize({ width: 460, height: 780 });
  await page.evaluate(() => window.__mockKat.setState({ theme: 'light' }));
  await page.click('#tab-tasks');
  await page.waitForTimeout(80);
  await page.screenshot({ path: path.join(SCREENS_DIR, 'main-tasks-light.png'), fullPage: true });

  await page.click('#tab-studio');
  await page.waitForTimeout(120);
  await page.screenshot({ path: path.join(SCREENS_DIR, 'main-studio-light.png'), fullPage: true });

  await page.evaluate(() => window.__mockKat.setState({ theme: 'dark', popBg: 'dark' }));
  await page.waitForTimeout(120);
  await page.screenshot({ path: path.join(SCREENS_DIR, 'main-studio-dark.png'), fullPage: true });

  await page.click('#tab-archive');
  await page.waitForTimeout(80);
  await page.screenshot({ path: path.join(SCREENS_DIR, 'main-archive-dark.png'), fullPage: true });

  await page.click('#tab-settings');
  await page.waitForTimeout(80);
  await page.screenshot({ path: path.join(SCREENS_DIR, 'main-settings-dark.png'), fullPage: true });

  expect(errors, `Unexpected browser errors: ${errors.join(' | ')}`).toEqual([]);
});

test('main UI interactions: add priority/due, filters, inline edit, archive restore, undo toast, roving tabindex, countdown focus', async ({
  page,
}) => {
  const errors = [];
  page.on('console', (msg) => {
    if (msg.type() === 'error') errors.push(msg.text());
  });
  page.on('pageerror', (err) => errors.push(err.message));

  await page.addInitScript(buildMockInitScript());
  await page.goto(`${srv.baseUrl}/main.html`, { waitUntil: 'networkidle' });

  // Add with priority=high and due=today.
  const todayKey = await page.evaluate(() => {
    const d = new Date();
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  });
  await page.selectOption('#addPriority', 'high');
  await page.fill('#addDue', todayKey);
  await page.fill('#addIn', 'Prepare release notes');
  await page.click('#addForm button[type="submit"]');
  await expect(page.locator('.task-text', { hasText: 'Prepare release notes' })).toBeVisible();

  // Today / Scheduled filters.
  await page.click('[data-filter="today"]');
  await expect(page.locator('.task-text', { hasText: 'Prepare release notes' })).toBeVisible();
  await expect(page.locator('.task-text', { hasText: 'Feed the pixel cat' })).toBeHidden();
  await page.click('[data-filter="scheduled"]');
  await expect(page.locator('.task-text', { hasText: 'Review cat coat swatches' })).toBeVisible();
  await page.click('[data-filter="all"]');

  // Countdown tick must NOT steal focus or clear typed input in #addIn.
  await page.fill('#addIn', 'Draft in progress');
  await page.locator('.chk').first().focus();
  await page.evaluate(() => {
    window.__mockKat.emitCountdown({ minutesToNext: 17, snoozeUntil: 0, inQuietHours: false, popOn: true });
  });
  await expect(page.locator('#next')).toHaveText('Next visit in 17 min');
  await expect(page.locator('#addIn')).toHaveValue('Draft in progress');
  const focusStillOnChk = await page.evaluate(() => document.activeElement?.classList.contains('chk'));
  expect(focusStillOnChk).toBe(true);

  // Inline edit.
  await page.click('button[aria-label="Edit: Review cat coat swatches"]');
  await page.fill('.edit-in', 'Review updated swatches');
  await page.press('.edit-in', 'Enter');
  await expect(page.locator('.task-text', { hasText: 'Review updated swatches' })).toBeVisible();

  // Delete + Undo toast.
  await page.click('button[aria-label="Delete: Review updated swatches"]');
  await expect(page.locator('#toast')).toBeVisible();
  await expect(page.locator('.task-text', { hasText: 'Review updated swatches' })).toBeHidden();
  await page.click('#toastUndo');
  await expect(page.locator('.task-text', { hasText: 'Review updated swatches' })).toBeVisible();

  // Archive restore.
  await page.click('#tab-archive');
  await expect(page.locator('.archive-text', { hasText: 'Archive old drafts' })).toBeVisible();
  await page.click('button[aria-label="Restore: Archive old drafts"]');
  await page.click('#tab-tasks');
  await expect(page.locator('.task-text', { hasText: 'Archive old drafts' })).toBeVisible();

  // Roving tabindex Arrow navigation on coat swatches (12 symmetric presets + separate custom trigger).
  await page.click('#tab-studio');
  await expect(page.locator('#swatches .sw')).toHaveCount(12);
  await expect(page.locator('[data-coat-custom]')).toBeVisible();
  const firstSw = page.locator('.sw[data-coat="ginger"]');
  await expect(firstSw).toHaveAttribute('tabindex', '0');
  await firstSw.focus();
  await page.keyboard.press('ArrowRight');
  const secondSw = page.locator('.sw[data-coat="golden"]');
  await expect(secondSw).toHaveAttribute('aria-checked', 'true');
  await expect(secondSw).toHaveAttribute('tabindex', '0');
  await expect(firstSw).toHaveAttribute('tabindex', '-1');

  expect(errors, `Unexpected browser errors: ${errors.join(' | ')}`).toEqual([]);
});

test('reduced motion disables CSS animations on main.html', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await page.addInitScript(buildMockInitScript());
  await page.goto(`${srv.baseUrl}/main.html`, { waitUntil: 'networkidle' });

  const animDuration = await page.evaluate(() => getComputedStyle(document.querySelector('.hero')).animationDuration);
  expect(parseFloat(animDuration)).toBeLessThanOrEqual(0.001);
});

test('01:30 AM uses calendar Today badge without 4 AM shift and has no overflow at 380x560', async ({ page }) => {
  await page.addInitScript(() => {
    const RealDate = Date;
    const fixedLocal = new RealDate(2026, 11, 20, 1, 30, 0);
    class MockDate extends RealDate {
      constructor(...args) {
        if (args.length === 0) super(fixedLocal.getTime());
        else super(...args);
      }
    }
    window.Date = MockDate;
  });
  await page.addInitScript(
    buildMockInitScript({
      items: [
        {
          id: 'early1',
          text: 'Early morning task',
          done: false,
          created: 1700000000,
          completedAt: null,
          due: '2026-12-20',
          priority: 'normal',
          order: 0,
        },
      ],
    })
  );
  await page.setViewportSize({ width: 380, height: 560 });
  await page.goto(`${srv.baseUrl}/main.html`, { waitUntil: 'networkidle' });

  await expect(page.locator('#fCountToday')).toHaveText('1');
  await expect(page.locator('.chip.due-today')).toHaveText('Today');
  await page.click('[data-filter="today"]');
  await expect(page.locator('.task-text', { hasText: 'Early morning task' })).toBeVisible();

  for (const tab of ['tasks', 'archive', 'studio', 'settings']) {
    await page.click(`#tab-${tab}`);
    await page.waitForTimeout(60);
    const hasOverflow = await page.evaluate(
      () => document.documentElement.scrollWidth > document.documentElement.clientWidth
    );
    expect(hasOverflow, `horizontal overflow at 380x560 on tab=${tab}`).toBe(false);
  }
});

test('card.html: prioritizes 2 open items over 6 done, hover pauses countdown, Esc closes, check-in keeps input', async ({
  page,
}) => {
  const errors = [];
  page.on('console', (msg) => {
    if (msg.type() === 'error') errors.push(msg.text());
  });
  page.on('pageerror', (err) => errors.push(err.message));

  const nowSec = Math.floor(Date.now() / 1000);
  const sixDoneTwoOpen = [
    {
      id: 'd1',
      text: 'Done 1',
      done: true,
      created: nowSec - 90,
      completedAt: nowSec - 1,
      due: null,
      priority: 'normal',
      order: 0,
    },
    {
      id: 'd2',
      text: 'Done 2',
      done: true,
      created: nowSec - 80,
      completedAt: nowSec - 2,
      due: null,
      priority: 'normal',
      order: 1,
    },
    {
      id: 'd3',
      text: 'Done 3',
      done: true,
      created: nowSec - 70,
      completedAt: nowSec - 3,
      due: null,
      priority: 'normal',
      order: 2,
    },
    {
      id: 'd4',
      text: 'Done 4',
      done: true,
      created: nowSec - 60,
      completedAt: nowSec - 4,
      due: null,
      priority: 'normal',
      order: 3,
    },
    {
      id: 'd5',
      text: 'Done 5',
      done: true,
      created: nowSec - 50,
      completedAt: nowSec - 5,
      due: null,
      priority: 'normal',
      order: 4,
    },
    {
      id: 'd6',
      text: 'Done 6',
      done: true,
      created: nowSec - 40,
      completedAt: nowSec - 6,
      due: null,
      priority: 'normal',
      order: 5,
    },
    {
      id: 'o1',
      text: 'Open Task Alpha',
      done: false,
      created: nowSec - 30,
      completedAt: null,
      due: null,
      priority: 'high',
      order: 6,
    },
    {
      id: 'o2',
      text: 'Open Task Beta',
      done: false,
      created: nowSec - 20,
      completedAt: null,
      due: null,
      priority: 'normal',
      order: 7,
    },
  ];

  await page.setViewportSize({ width: 360, height: 520 });
  await page.addInitScript(buildMockInitScript({ items: sixDoneTwoOpen, popBg: 'dark' }));
  await page.goto(`${srv.baseUrl}/card.html?checkin=1`, { waitUntil: 'networkidle' });

  // Open items MUST appear first even though 6 done items exist with lower order!
  const firstTwo = await page.locator('.crow-text').evaluateAll((els) => els.slice(0, 2).map((e) => e.textContent));
  expect(firstTwo).toEqual(['Open Task Alpha', 'Open Task Beta']);
  await expect(page.locator('#cardMore')).toHaveText('+ 2 more');

  await page.screenshot({ path: path.join(SCREENS_DIR, 'card-dark.png') });
  await page.evaluate(() => window.__mockKat.setState({ popBg: 'light' }));
  await page.waitForTimeout(80);
  await page.screenshot({ path: path.join(SCREENS_DIR, 'card-light.png') });

  // Check-in keeps typed input across onState updates.
  await page.fill('#addIn', 'Remember milk');
  await page.evaluate(() => window.__mockKat.emitState());
  await expect(page.locator('#addIn')).toHaveValue('Remember milk');

  // Verify progress bar actually decreases before hovering, then hover pauses countdown bar.
  const parseScaleX = (t) => {
    if (!t || t === 'none') return 1;
    const m = /^matrix\(([^,]+),/.exec(t);
    return m ? Number.parseFloat(m[1]) : 1;
  };
  await page.locator('#addIn').blur();
  await page.mouse.move(1, 1);
  // Let the post-fill extend() paint settle before sampling baseline scaleX.
  await page.waitForTimeout(160);
  const barBefore = await page.evaluate(() => getComputedStyle(document.querySelector('#bar')).transform);
  await page.waitForTimeout(450);
  const barAfterTick = await page.evaluate(() => getComputedStyle(document.querySelector('#bar')).transform);
  expect(parseScaleX(barAfterTick)).toBeLessThan(parseScaleX(barBefore));

  await page.locator('#card').hover();
  const barAtPause = await page.evaluate(() => getComputedStyle(document.querySelector('#bar')).transform);
  await page.waitForTimeout(450);
  const barAfterHover = await page.evaluate(() => getComputedStyle(document.querySelector('#bar')).transform);
  expect(barAfterHover).toBe(barAtPause);

  // Esc triggers cardClose.
  await page.keyboard.press('Escape');
  const closed = await page.evaluate(() => window.__mockKat.calls.some((c) => c[0] === 'cardClose'));
  expect(closed).toBe(true);

  expect(errors, `Unexpected browser errors: ${errors.join(' | ')}`).toEqual([]);
});

test('quick-add.html renders cleanly, Enter adds & closes, Esc closes', async ({ page }) => {
  const errors = [];
  page.on('console', (msg) => {
    if (msg.type() === 'error') errors.push(msg.text());
  });
  page.on('pageerror', (err) => errors.push(err.message));

  await page.setViewportSize({ width: 420, height: 88 });
  await page.addInitScript(buildMockInitScript({ theme: 'dark' }));
  await page.goto(`${srv.baseUrl}/quick-add.html`, { waitUntil: 'networkidle' });
  await page.screenshot({ path: path.join(SCREENS_DIR, 'quick-add-dark.png') });

  await page.fill('#quickIn', 'Buy catnip');
  await page.keyboard.press('Enter');
  await page.waitForTimeout(60);

  const calls = await page.evaluate(() => window.__mockKat.calls);
  expect(calls.some((c) => c[0] === 'add' && c[1] && c[1].text === 'Buy catnip')).toBe(true);
  expect(calls.some((c) => c[0] === 'close')).toBe(true);

  // Fresh load: Escape closes WITHOUT adding.
  await page.goto(`${srv.baseUrl}/quick-add.html`, { waitUntil: 'networkidle' });
  await page.fill('#quickIn', 'Should not add');
  await page.keyboard.press('Escape');
  await page.waitForTimeout(60);
  const escCalls = await page.evaluate(() => window.__mockKat.calls);
  expect(escCalls.some((c) => c[0] === 'close')).toBe(true);
  expect(escCalls.some((c) => c[0] === 'add')).toBe(false);

  expect(errors, `Unexpected browser errors: ${errors.join(' | ')}`).toEqual([]);
});
