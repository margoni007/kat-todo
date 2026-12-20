'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const { test, expect, _electron: electron } = require('@playwright/test');

const MAIN_JS = path.resolve(__dirname, '..', 'main.js');

test('electron smoke: preload-main <-> ipcMain roundtrip persists atomic schemaVersion 2', async () => {
  const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'kat-todo-smoke-'));
  const consoleErrors = [];
  let app;

  try {
    app = await electron.launch({
      args: [MAIN_JS, `--user-data-dir=${userDataDir}`, '--no-sandbox'],
    });

    const page = await app.firstWindow();
    page.on('console', (msg) => {
      if (msg.type() === 'error') consoleErrors.push(msg.text());
    });
    page.on('pageerror', (err) => consoleErrors.push(err.message));

    await page.waitForLoadState('domcontentloaded');
    await expect(page.locator('#addIn')).toBeVisible();

    const result = await page.evaluate(async () => {
      const added = await window.kat.add({ text: 'Smoke test task', priority: 'high' });
      const toggled = await window.kat.toggle(added.item.id);
      const archived = await window.kat.archiveFinished();
      const setRes = await window.kat.set('theme', 'light');
      const state = await window.kat.getState();
      return { added, toggled, archived, setRes, state };
    });

    expect(result.added.ok).toBe(true);
    expect(result.toggled.ok).toBe(true);
    expect(result.toggled.done).toBe(true);
    expect(result.archived.ok).toBe(true);
    expect(result.archived.count).toBe(1);
    expect(result.setRes.ok).toBe(true);
    expect(result.state.schemaVersion).toBe(2);
    expect(result.state.theme).toBe('light');
    expect(result.state.archive.some((a) => a.text === 'Smoke test task')).toBe(true);

    const jsonPath = path.join(userDataDir, 'kattodo.json');
    expect(fs.existsSync(jsonPath)).toBe(true);
    const saved = JSON.parse(fs.readFileSync(jsonPath, 'utf8'));
    expect(saved.schemaVersion).toBe(2);
    expect(saved.settings.theme).toBe('light');
    expect(saved.archive.length).toBe(1);
    expect(saved.archive[0].text).toBe('Smoke test task');

    expect(consoleErrors, `Electron console errors: ${consoleErrors.join(' | ')}`).toEqual([]);
  } finally {
    if (app) await app.close().catch(() => {});
    fs.rmSync(userDataDir, { recursive: true, force: true });
  }
});
