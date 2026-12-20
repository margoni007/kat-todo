'use strict';

const {
  app,
  BrowserWindow,
  Tray,
  Menu,
  ipcMain,
  screen,
  nativeTheme,
  powerMonitor,
  dialog,
  nativeImage,
  protocol,
  globalShortcut,
  shell,
  session,
} = require('electron');
const path = require('path');
const fs = require('fs');
const { execFile } = require('child_process');
const { fileURLToPath } = require('url');

const store = require('./lib/store');
const scheduler = require('./lib/scheduler');
const coatsData = require('./shared/coats.json');
const moves = require('./shared/moves.json');

if (!app.requestSingleInstanceLock()) {
  app.quit();
  process.exit(0);
}
app.setAppUserModelId('com.logesh.kattodo');

protocol.registerSchemesAsPrivileged([
  {
    scheme: 'kat-bg',
    privileges: { standard: true, secure: true, supportFetchAPI: false },
  },
]);

const rendererDir = path.resolve(__dirname, 'renderer');
const R = (...p) => path.join(rendererDir, ...p);
const dataDir = () => app.getPath('userData');
const dataFile = () => path.join(dataDir(), 'kattodo.json');

const RELEASES_URL = 'https://github.com/margoni007/kat-todo/releases/latest';
const BG_FILENAME_RE = /^popup-background\.(png|jpe?g|webp|gif)$/i;
const MAX_BG_BYTES = 15 * 1024 * 1024;
const MAX_IMPORT_BYTES = 5 * 1024 * 1024;
const MAX_ICON_DATA_URL_LEN = 256 * 1024;
const MIME_BY_EXT = Object.freeze({
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
});

const CW = 160;
const CH = 128;
const CARD_W = 340;
const QUICK_W = 420;
const QUICK_H = 88;
const LOGIN_ITEM_NAME = 'KAT-TODO';

// ---------- State ----------
let S = store.defaultState();
const undo = store.createUndoManager(20);
let recoveryWarning = '';
let hotkeyActive = false;
let hotkeyError = '';
let registeredHotkey = '';
let currentAppIcon = null;

const nowSec = () => Math.floor(Date.now() / 1000);
const openItems = () => S.items.filter((t) => !t.done);

function resolveSafeBgFile() {
  const raw = S.runtime && S.runtime.bgFile;
  if (!raw || typeof raw !== 'string') return null;
  const dir = path.resolve(dataDir());
  const candidate = path.resolve(raw);
  const base = path.basename(candidate);
  if (path.dirname(candidate) !== dir || !BG_FILENAME_RE.test(base)) return null;
  try {
    const realDir = fs.realpathSync(dir);
    const realFile = fs.realpathSync(candidate);
    if (path.dirname(realFile) !== realDir || !BG_FILENAME_RE.test(path.basename(realFile))) {
      return null;
    }
    const stat = fs.statSync(realFile);
    if (!stat.isFile()) return null;
    return realFile;
  } catch (_err) {
    return null;
  }
}

function load() {
  const loaded = store.loadState(dataFile());
  S = loaded.state;
  const parts = [];
  if (loaded.recoveredFromBackup) {
    parts.push('State file was corrupted; recovered your tasks from backup.');
  } else if (loaded.corruptBackupPath) {
    parts.push(`State file was corrupted and saved at ${path.basename(loaded.corruptBackupPath)}. Started fresh.`);
  }
  recoveryWarning = parts.join(' ');

  if (S.runtime.bgFile && !resolveSafeBgFile()) {
    S.runtime.bgFile = '';
    S.runtime.bgStamp = 0;
    if (S.settings.popBg === 'image') S.settings.popBg = 'auto';
  } else if (S.settings.popBg === 'image' && !S.runtime.bgFile) {
    S.settings.popBg = 'auto';
  }

  if (loaded.migrated) {
    save();
  }
}

function save() {
  try {
    store.saveStateAtomic(dataFile(), S);
    return true;
  } catch (err) {
    console.error('[KAT-TODO] Failed to save state:', err && err.message ? err.message : err);
    sendToast('Could not save changes to disk.', 'error');
    return false;
  }
}

function readLoginItem() {
  try {
    const supported = process.platform === 'win32' || process.platform === 'darwin';
    if (!supported) {
      return { supported: false, openAtLogin: Boolean(S.settings.openAtLogin) };
    }
    const info = app.getLoginItemSettings({ name: LOGIN_ITEM_NAME, args: ['--hidden'] });
    return { supported: true, openAtLogin: Boolean(info.openAtLogin) };
  } catch (_err) {
    return { supported: false, openAtLogin: Boolean(S.settings.openAtLogin) };
  }
}

function applyLogin(openAtLogin) {
  try {
    if (process.platform === 'win32' || process.platform === 'darwin') {
      app.setLoginItemSettings({
        openAtLogin: Boolean(openAtLogin),
        name: LOGIN_ITEM_NAME,
        args: ['--hidden'],
      });
    }
  } catch (_err) {}
}

function getCatState() {
  return {
    coat: S.settings.coat,
    customFur: S.settings.customFur,
    customChest: S.settings.customChest,
    soundEnabled: S.settings.soundEnabled,
    coats: coatsData,
  };
}

function getThemePayload() {
  return {
    theme: S.settings.theme,
    systemDark: nativeTheme.shouldUseDarkColors,
    soundEnabled: S.settings.soundEnabled,
    globalHotkey: S.settings.globalHotkey,
  };
}

function publicState() {
  const nowMs = Date.now();
  const login = readLoginItem();
  const bgValid = Boolean(resolveSafeBgFile());
  return {
    schemaVersion: S.schemaVersion,
    items: S.items,
    cardItems: store.sortForCard(S.items),
    archive: S.archive,
    every: S.settings.every,
    popOn: S.settings.popOn,
    snoozeUntil: S.settings.snoozeUntil,
    theme: S.settings.theme,
    popBg: S.settings.popBg,
    bgUrl: bgValid ? `kat-bg://current/popup?v=${S.runtime.bgStamp || 0}` : '',
    bgStamp: S.runtime.bgStamp || 0,
    dailyCheckIn: S.settings.dailyCheckIn,
    openAtLogin: login.openAtLogin,
    openAtLoginSaved: S.settings.openAtLogin,
    openAtLoginMismatch: login.supported && login.openAtLogin !== S.settings.openAtLogin,
    coat: S.settings.coat,
    customFur: S.settings.customFur,
    customChest: S.settings.customChest,
    quietHours: { ...S.settings.quietHours },
    pauseInFullscreen: S.settings.pauseInFullscreen,
    soundEnabled: S.settings.soundEnabled,
    globalHotkey: S.settings.globalHotkey,
    hotkeyActive,
    hotkeyError,
    updateRepo: S.settings.updateRepo,
    appVersion: app.getVersion(),
    canUndo: undo.canUndo(),
    undoLabel: undo.peek(),
    systemDark: nativeTheme.shouldUseDarkColors,
    inQuietHours: scheduler.isInQuietHours(nowMs, S.settings.quietHours),
    isSnoozed: scheduler.isSnoozed(nowMs, S.settings.snoozeUntil),
    minutesToNext: scheduler.minutesToNext(nowMs, S.settings.every, S.settings.snoozeUntil),
    recoveryWarning,
    firstRunDone: S.runtime.firstRunDone,
    moves,
    coats: coatsData,
  };
}

function sendToast(message, kind = 'info', undoable = false) {
  if (mainWin && !mainWin.isDestroyed()) {
    mainWin.webContents.send('toast', { message, kind, undoable });
  }
}

function broadcast() {
  const payload = publicState();
  for (const w of [mainWin, cardWin]) {
    if (w && !w.isDestroyed()) {
      w.webContents.send('state', payload);
    }
  }
  if (catWin && !catWin.isDestroyed()) {
    catWin.webContents.send('coat-update', getCatState());
  }
  updateTray();
}

function sendCountdown() {
  if (!mainWin || mainWin.isDestroyed() || !mainWin.isVisible()) return;
  const nowMs = Date.now();
  mainWin.webContents.send('countdown', {
    minutesToNext: scheduler.minutesToNext(nowMs, S.settings.every, S.settings.snoozeUntil),
    snoozeUntil: S.settings.snoozeUntil,
    inQuietHours: scheduler.isInQuietHours(nowMs, S.settings.quietHours),
    popOn: S.settings.popOn,
  });
}

// ---------- Security Helpers ----------
function isTrustedSender(event, allowedPages) {
  try {
    const frameUrl = event && event.senderFrame && event.senderFrame.url;
    if (typeof frameUrl !== 'string' || !frameUrl.startsWith('file:')) return false;
    const parsed = new URL(frameUrl);
    if (parsed.protocol !== 'file:') return false;
    const resolved = path.resolve(fileURLToPath(parsed));
    const prefix = rendererDir.endsWith(path.sep) ? rendererDir : rendererDir + path.sep;
    if (!resolved.startsWith(prefix)) return false;
    if (Array.isArray(allowedPages) && allowedPages.length > 0) {
      return allowedPages.includes(path.basename(resolved));
    }
    return true;
  } catch (_err) {
    return false;
  }
}

function secureHandle(channel, allowedPages, handler) {
  ipcMain.handle(channel, (event, ...args) => {
    if (!isTrustedSender(event, allowedPages)) {
      return { ok: false, error: 'Unauthorized sender' };
    }
    return handler(event, ...args);
  });
}

function secureOn(channel, allowedPages, handler) {
  ipcMain.on(channel, (event, ...args) => {
    if (!isTrustedSender(event, allowedPages)) return;
    handler(event, ...args);
  });
}

function hardenWindow(win) {
  win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  win.webContents.on('will-navigate', (e) => e.preventDefault());
  win.webContents.session.setPermissionRequestHandler((_wc, _permission, cb) => cb(false));
}

function defaultIconPath() {
  const png = path.join(__dirname, 'build', 'icon.png');
  return png;
}

function registerBgProtocol() {
  protocol.handle('kat-bg', async () => {
    const safeFile = resolveSafeBgFile();
    if (!safeFile) {
      return new Response('Not found', { status: 404 });
    }
    try {
      const ext = path.extname(safeFile).toLowerCase();
      const mime = MIME_BY_EXT[ext] || 'application/octet-stream';
      const bytes = await fs.promises.readFile(safeFile);
      return new Response(bytes, {
        status: 200,
        headers: {
          'Content-Type': mime,
          'Cache-Control': 'no-store',
          'X-Content-Type-Options': 'nosniff',
        },
      });
    } catch (_err) {
      return new Response('Not found', { status: 404 });
    }
  });
}

// ---------- Main window ----------
let mainWin = null;
let quitting = false;

function createMain(show) {
  mainWin = new BrowserWindow({
    width: 460,
    height: 780,
    minWidth: 380,
    minHeight: 560,
    show: false,
    backgroundColor: '#07090d',
    title: 'KAT-TODO',
    autoHideMenuBar: true,
    icon: currentAppIcon || defaultIconPath(),
    webPreferences: {
      preload: path.join(__dirname, 'preload-main.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      webSecurity: true,
    },
  });
  hardenWindow(mainWin);
  mainWin.removeMenu();
  mainWin.loadFile(R('main.html'));
  mainWin.once('ready-to-show', () => {
    if (show && mainWin && !mainWin.isDestroyed()) mainWin.show();
  });
  mainWin.on('close', (e) => {
    if (!quitting) {
      e.preventDefault();
      mainWin.hide();
      if (!S.runtime.firstRunDone) {
        S.runtime.firstRunDone = true;
        save();
        if (process.platform === 'win32' && tray && typeof tray.displayBalloon === 'function') {
          try {
            tray.displayBalloon({
              title: 'KAT-TODO is still running',
              content: 'Click the cat icon in your taskbar tray anytime to reopen.',
            });
          } catch (_err) {}
        }
      }
    }
  });
  mainWin.on('closed', () => {
    mainWin = null;
  });
}

function showMain() {
  if (!mainWin || mainWin.isDestroyed()) createMain(true);
  if (mainWin.isMinimized()) mainWin.restore();
  mainWin.show();
  mainWin.focus();
}

// ---------- Quick Add window ----------
let quickAddWin = null;

function createQuickAdd() {
  quickAddWin = new BrowserWindow({
    width: QUICK_W,
    height: QUICK_H,
    transparent: true,
    frame: false,
    resizable: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    hasShadow: false,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload-quick-add.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      webSecurity: true,
    },
  });
  hardenWindow(quickAddWin);
  quickAddWin.setAlwaysOnTop(true, 'floating');
  quickAddWin.loadFile(R('quick-add.html'));
  quickAddWin.on('blur', () => {
    if (quickAddWin && !quickAddWin.isDestroyed() && quickAddWin.isVisible()) {
      quickAddWin.hide();
    }
  });
  quickAddWin.on('closed', () => {
    quickAddWin = null;
  });
}

function openQuickAdd() {
  const display = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
  const wa = display.workArea;
  if (!quickAddWin || quickAddWin.isDestroyed()) {
    createQuickAdd();
  }
  const x = Math.round(wa.x + Math.max(0, (wa.width - QUICK_W) / 2));
  const y = Math.round(wa.y + Math.max(8, wa.height * 0.28));
  quickAddWin.setBounds({ x, y, width: QUICK_W, height: QUICK_H });
  if (quickAddWin.isVisible()) {
    quickAddWin.hide();
    return;
  }
  quickAddWin.show();
  quickAddWin.focus();
}

function registerGlobalHotkey() {
  if (registeredHotkey) {
    try {
      globalShortcut.unregister(registeredHotkey);
    } catch (_err) {}
    registeredHotkey = '';
  }
  const accel = S.settings.globalHotkey;
  if (!accel) {
    hotkeyActive = false;
    hotkeyError = 'No shortcut configured.';
    return;
  }
  try {
    const ok = globalShortcut.register(accel, () => openQuickAdd());
    if (ok) {
      registeredHotkey = accel;
      hotkeyActive = true;
      hotkeyError = '';
    } else {
      hotkeyActive = false;
      hotkeyError = `Could not register "${accel}" (already in use or unsupported).`;
    }
  } catch (err) {
    hotkeyActive = false;
    hotkeyError = `Invalid shortcut "${accel}".`;
  }
}

// ---------- Tray ----------
let tray = null;

function applySnooze(preset) {
  if (preset === 'resume' || preset === 'off' || preset === 0 || preset === null) {
    S.settings.snoozeUntil = 0;
  } else {
    try {
      S.settings.snoozeUntil = scheduler.computeSnoozeUntil(Date.now(), preset);
    } catch (err) {
      return { ok: false, error: err.message };
    }
  }
  save();
  broadcast();
  return { ok: true, snoozeUntil: S.settings.snoozeUntil };
}

function updateTray() {
  if (!tray) return;
  const nowMs = Date.now();
  const n = openItems().length;
  const snoozed = scheduler.isSnoozed(nowMs, S.settings.snoozeUntil);
  tray.setToolTip(snoozed ? 'KAT-TODO: snoozed' : n ? `KAT-TODO: ${n} to do` : 'KAT-TODO: all clear');

  const sorted = store.sortForCard(S.items);
  const shown = sorted.slice(0, 12).map((t) => ({
    label: t.text.length > 50 ? t.text.slice(0, 49) + '…' : t.text,
    type: 'checkbox',
    checked: t.done,
    click: () => {
      store.toggleTask(S, t.id, nowSec());
      save();
      broadcast();
    },
  }));
  if (sorted.length > 12) {
    shown.push({ label: `+ ${sorted.length - 12} more`, enabled: false });
  }

  tray.setContextMenu(
    Menu.buildFromTemplate([
      ...(shown.length ? shown : [{ label: 'Nothing to do', enabled: false }]),
      { type: 'separator' },
      { label: 'Quick Add', click: openQuickAdd },
      { label: 'Send the cat now', click: () => popNow(true, false) },
      { label: 'Check in now', click: () => popNow(true, true) },
      {
        label: 'Snooze',
        submenu: [
          { label: '15 minutes', click: () => applySnooze('15m') },
          { label: '1 hour', click: () => applySnooze('1h') },
          { label: 'Until tomorrow', click: () => applySnooze('tomorrow') },
          { type: 'separator' },
          { label: 'Resume now', enabled: snoozed, click: () => applySnooze('resume') },
        ],
      },
      {
        label: 'Pop-ups on',
        type: 'checkbox',
        checked: S.settings.popOn,
        click: () => {
          store.setSetting(S, 'popOn', !S.settings.popOn);
          save();
          broadcast();
        },
      },
      { type: 'separator' },
      { label: 'Open KAT-TODO', click: showMain },
      {
        label: 'Quit KAT-TODO',
        click: () => {
          quitting = true;
          app.quit();
        },
      },
    ])
  );
}

// ---------- Fullscreen check (Windows only, right before scheduled pop) ----------
function isFullscreenActive() {
  if (process.platform !== 'win32' || !S.settings.pauseInFullscreen) {
    return Promise.resolve(false);
  }
  const psScript = [
    '$sig = \'[DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int pquns);\';',
    '$t = Add-Type -MemberDefinition $sig -Name "KATShell" -Namespace "Win32" -PassThru;',
    '$s = 0; $null = $t::SHQueryUserNotificationState([ref]$s); Write-Output $s',
  ].join(' ');
  const psExe = path.join(
    process.env.SystemRoot || 'C:\\Windows',
    'System32',
    'WindowsPowerShell',
    'v1.0',
    'powershell.exe'
  );
  return new Promise((resolve) => {
    execFile(
      psExe,
      ['-NoProfile', '-NonInteractive', '-Command', psScript],
      { timeout: 1500, windowsHide: true },
      (err, stdout) => {
        if (err) {
          resolve(false);
          return;
        }
        const code = Number.parseInt(String(stdout || '').trim(), 10);
        // 2 = QUNS_BUSY, 3 = QUNS_RUNNING_D3D_FULL_SCREEN, 4 = QUNS_PRESENTATION_MODE
        resolve(code === 2 || code === 3 || code === 4);
      }
    );
  });
}

// ---------- The cat ----------
const WALK = moves.walk;
const DASH = moves.dash;
const IDLES = moves.idles;
const PET_MOVE = moves.pet || { frames: [10, 11, 12, 10], fps: 4, duration: 1.2 };

let busy = false;
let checkInMode = false;
let catWin = null;
let catTimer = null;
let cat = null;
let area = null;

function pickIdle() {
  const total = IDLES.reduce((acc, m) => acc + (m.weight || 1), 0);
  let r = Math.random() * total;
  for (const m of IDLES) {
    r -= m.weight || 1;
    if (r <= 0) return m;
  }
  return IDLES[0];
}

function clampRand(lo, hi) {
  const safeHi = Math.max(lo, hi);
  return lo + Math.random() * (safeHi - lo);
}

function travel(fast) {
  const mv = fast ? DASH : WALK;
  cat.mode = fast ? 'dash' : 'walk';
  cat.frames = mv.frames;
  cat.fps = mv.fps;
  cat.t = 0;
  cat.tx = clampRand(area.x + 10, area.x + area.width - CW - 10);
  cat.ty = clampRand(area.y + 10, area.y + area.height - CH - 10);
  const base = Math.max(150, Math.min(area.width, 1600) / 9);
  cat.speed = fast ? base * (2.4 + Math.random() * 0.8) : base * (0.8 + Math.random() * 0.4);
}

function setCatBounds(x, y) {
  if (!catWin || catWin.isDestroyed()) return;
  catWin.setBounds({ x: Math.round(x), y: Math.round(y), width: CW, height: CH });
}

function popNow(preview, checkIn) {
  if (busy) return { ok: false, reason: 'busy' };
  if (!preview && !checkIn && openItems().length === 0) {
    return { ok: false, reason: 'empty' };
  }

  // Archive finished items only when a visit actually launches.
  const archived = store.archiveFinished(S, nowSec(), undo);
  if (archived.count > 0) {
    save();
  }
  broadcast();

  busy = true;
  checkInMode = Boolean(checkIn);
  area = screen.getDisplayNearestPoint(screen.getCursorScreenPoint()).workArea;

  const w = new BrowserWindow({
    width: CW,
    height: CH,
    transparent: true,
    frame: false,
    resizable: false,
    movable: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    focusable: false,
    hasShadow: false,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload-cat.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      webSecurity: true,
    },
  });
  catWin = w;
  hardenWindow(w);
  w.setAlwaysOnTop(true, 'screen-saver');
  w.loadFile(R('cat.html'));

  w.on('closed', () => {
    if (catWin === w) {
      if (catTimer) {
        clearInterval(catTimer);
        catTimer = null;
      }
      catWin = null;
      if (!cardWin) busy = false;
    }
  });

  const edge = Math.floor(Math.random() * 4);
  cat = {
    x:
      edge === 0
        ? area.x - CW - 10
        : edge === 1
          ? area.x + area.width + 10
          : clampRand(area.x, area.x + area.width - CW),
    y:
      edge === 2
        ? area.y - CH - 10
        : edge === 3
          ? area.y + area.height + 10
          : clampRand(area.y, area.y + area.height - CH),
    flip: false,
    el: 0,
    t: 0,
    left: 0,
    last: Date.now(),
    shown: -1,
    shownFlip: null,
  };
  travel(false);
  setCatBounds(cat.x, cat.y);
  w.once('ready-to-show', () => {
    if (!w.isDestroyed()) w.showInactive();
  });
  catTimer = setInterval(stepCat, 16);
  return { ok: true };
}

function stepCat() {
  if (!catWin || catWin.isDestroyed() || !cat) return;
  const now = Date.now();
  const dt = Math.min(0.05, (now - cat.last) / 1000);
  cat.last = now;
  cat.el += dt;
  cat.t += dt;

  if (cat.mode !== 'leave' && cat.el > 25) {
    cat.mode = 'leave';
    cat.frames = DASH.frames;
    cat.fps = DASH.fps;
    cat.speed = Math.max(500, area.width / 2.5);
    cat.tx = cat.x < area.x + area.width / 2 ? area.x - CW - 60 : area.x + area.width + 60;
    cat.ty = cat.y;
  }

  if (cat.mode === 'idle') {
    cat.left -= dt;
    if (cat.left <= 0) travel(Math.random() < 0.3);
  } else {
    const dx = cat.tx - cat.x;
    const dy = cat.ty - cat.y;
    const d = Math.hypot(dx, dy);
    const s = cat.speed * dt;
    if (d <= s) {
      cat.x = cat.tx;
      cat.y = cat.ty;
      if (cat.mode === 'leave') {
        const spotX = area.x + Math.max(120, area.width - 180);
        const spotY = area.y + Math.min(140, Math.max(40, Math.floor(area.height / 3)));
        stopCat();
        showCard(spotX, spotY);
        return;
      }
      if (Math.random() < 0.55) {
        const m = pickIdle();
        cat.mode = 'idle';
        cat.frames = m.frames;
        cat.fps = m.fps;
        cat.left = m.duration;
        cat.t = 0;
      } else {
        travel(Math.random() < 0.3);
      }
    } else {
      cat.x += (dx / d) * s;
      cat.y += (dy / d) * s;
      if (Math.abs(dx) > 2) cat.flip = dx > 0;
    }
  }

  const f = cat.frames[Math.floor(cat.t * cat.fps) % cat.frames.length];
  if (f !== cat.shown || cat.flip !== cat.shownFlip) {
    cat.shown = f;
    cat.shownFlip = cat.flip;
    catWin.webContents.send('cat-frame', { frame: f, flip: cat.flip });
  }
  setCatBounds(cat.x, cat.y);
}

function stopCat() {
  if (catTimer) {
    clearInterval(catTimer);
    catTimer = null;
  }
  const w = catWin;
  catWin = null;
  if (w && !w.isDestroyed()) w.destroy();
}

secureOn('cat-pet', ['cat.html'], () => {
  if (!catWin || catWin.isDestroyed() || !cat) return;
  if (cat.mode === 'leave') return;
  cat.mode = 'idle';
  cat.frames = PET_MOVE.frames;
  cat.fps = PET_MOVE.fps;
  cat.left = PET_MOVE.duration || 1.2;
  cat.t = 0;
});

secureOn('cat-caught', ['cat.html'], () => {
  if (!catWin) return;
  const p = screen.getCursorScreenPoint();
  area = screen.getDisplayNearestPoint(p).workArea;
  const w = catWin;
  if (catTimer) {
    clearInterval(catTimer);
    catTimer = null;
  }
  catWin = null;
  setTimeout(() => {
    if (w && !w.isDestroyed()) w.destroy();
  }, 300);
  showCard(p.x, p.y);
});

// ---------- The card ----------
let cardWin = null;
let cardEnding = false;

function showCard(cx, cy) {
  area = screen.getDisplayNearestPoint({ x: Math.round(cx), y: Math.round(cy) }).workArea;
  cardEnding = false;
  const w = new BrowserWindow({
    width: CARD_W,
    height: 320,
    transparent: true,
    frame: false,
    resizable: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    focusable: false,
    hasShadow: false,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload-card.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      webSecurity: true,
    },
  });
  cardWin = w;
  cardWin.__spot = { x: Math.round(cx), y: Math.round(cy) };
  hardenWindow(w);
  w.setAlwaysOnTop(true, 'screen-saver');
  w.loadFile(R('card.html'), { query: { checkin: checkInMode ? '1' : '0' } });
  w.on('closed', () => {
    if (cardWin === w) {
      cardWin = null;
      cardEnding = false;
      busy = false;
    }
  });
}

secureOn('card-focus', ['card.html'], () => {
  if (!cardWin || cardWin.isDestroyed() || cardEnding) return;
  try {
    cardWin.setFocusable(true);
    cardWin.focus();
  } catch (_err) {}
});

secureOn('card-size', ['card.html'], (_e, rawH) => {
  if (!cardWin || cardWin.isDestroyed() || cardEnding) return;
  if (typeof rawH !== 'number' || !Number.isFinite(rawH)) return;
  const height = Math.min(620, Math.max(80, Math.ceil(rawH)));
  const spot = cardWin.__spot || { x: area.x + area.width - 180, y: area.y + 140 };
  const wa = screen.getDisplayNearestPoint(spot).workArea;
  const x = Math.round(
    Math.min(Math.max(spot.x - CARD_W / 2, wa.x + 4), Math.max(wa.x + 4, wa.x + wa.width - CARD_W - 4))
  );
  const y = Math.round(
    Math.min(Math.max(spot.y - height / 2, wa.y + 4), Math.max(wa.y + 4, wa.y + wa.height - height - 4))
  );
  cardWin.setBounds({ x, y, width: CARD_W, height });
  if (!cardWin.isVisible()) {
    cardWin.showInactive();
  }
});

function endCard(openMainAfter) {
  if (!cardWin || cardWin.isDestroyed()) {
    cardWin = null;
    cardEnding = false;
    busy = false;
    if (openMainAfter) showMain();
    return;
  }
  if (cardEnding) return;
  cardEnding = true;
  const w = cardWin;
  try {
    w.setIgnoreMouseEvents(true);
  } catch (_err) {}
  if (openMainAfter) {
    cardWin = null;
    cardEnding = false;
    busy = false;
    if (!w.isDestroyed()) w.destroy();
    showMain();
    return;
  }
  setTimeout(() => {
    if (!w.isDestroyed()) w.destroy();
  }, 240);
}

secureOn('card-close', ['card.html'], () => endCard(false));
secureOn('card-open', ['card.html'], () => endCard(true));
secureOn('quick-add-close', ['quick-add.html'], () => {
  if (quickAddWin && !quickAddWin.isDestroyed()) quickAddWin.hide();
});

// ---------- IPC Handlers ----------
secureHandle('get-state', ['main.html', 'card.html'], () => publicState());
secureHandle('get-cat-state', ['cat.html'], () => getCatState());
secureHandle('get-theme', ['quick-add.html'], () => getThemePayload());

secureHandle('add', ['main.html', 'card.html', 'quick-add.html'], (_e, payload) => {
  const input = typeof payload === 'string' ? { text: payload } : payload;
  const res = store.addTask(S, input, nowSec());
  if (res.ok) {
    save();
    broadcast();
  }
  return { ok: res.ok, item: res.item, error: res.error || '' };
});

secureHandle('update', ['main.html'], (_e, id, patch) => {
  const res = store.updateTask(S, id, patch, nowSec());
  if (res.ok) {
    save();
    broadcast();
  }
  return { ok: res.ok, item: res.item, error: res.error || '' };
});

secureHandle('toggle', ['main.html', 'card.html'], (_e, id) => {
  const res = store.toggleTask(S, id, nowSec());
  if (res.ok) {
    save();
    broadcast();
  }
  return { ok: res.ok, done: res.done };
});

secureHandle('remove', ['main.html'], (_e, id) => {
  const res = store.removeTask(S, id, undo);
  if (res.ok) {
    save();
    broadcast();
  }
  return { ok: res.ok, canUndo: undo.canUndo() };
});

secureHandle('reorder', ['main.html'], (_e, orderedIds) => {
  const res = store.reorderTasks(S, orderedIds);
  if (res.ok && res.changed) {
    save();
    broadcast();
  }
  return res;
});

secureHandle('archive-finished', ['main.html'], () => {
  const res = store.archiveFinished(S, nowSec(), undo);
  if (res.count > 0) {
    save();
    broadcast();
  }
  return { ok: true, count: res.count, canUndo: undo.canUndo() };
});

secureHandle('restore-archived', ['main.html'], (_e, id) => {
  const res = store.restoreArchived(S, id, nowSec());
  if (res.ok) {
    save();
    broadcast();
  }
  return { ok: res.ok, item: res.item, error: res.error || '' };
});

secureHandle('delete-archived', ['main.html'], (_e, id) => {
  const res = store.deleteArchived(S, id);
  if (res.ok) {
    save();
    broadcast();
  }
  return { ok: res.ok };
});

secureHandle('clear-archive', ['main.html'], () => {
  const res = store.clearArchive(S, undo);
  if (res.count > 0) {
    save();
    broadcast();
  }
  return { ok: true, count: res.count, canUndo: undo.canUndo() };
});

secureHandle('undo', ['main.html'], () => {
  const res = undo.undo(S);
  if (res.ok) {
    save();
    broadcast();
  }
  return { ok: res.ok, label: res.label, canUndo: undo.canUndo() };
});

secureHandle('set', ['main.html'], (_e, key, val) => {
  const res = store.setSetting(S, key, val);
  if (!res.ok) return res;
  if (key === 'every' && res.changed) {
    scheduler.onEveryChanged(S, Date.now());
  } else if (key === 'openAtLogin') {
    applyLogin(val);
  } else if (key === 'globalHotkey') {
    registerGlobalHotkey();
  }
  save();
  broadcast();
  return { ok: true, changed: res.changed, hotkeyActive, hotkeyError };
});

secureHandle('snooze', ['main.html', 'card.html'], (_e, preset) => applySnooze(preset));

secureHandle('mark-checked-in', ['card.html'], () => {
  scheduler.markCheckedIn(S, Date.now());
  save();
  broadcast();
  return { ok: true };
});

secureHandle('send-cat', ['main.html'], (_e, checkIn) => popNow(true, Boolean(checkIn)));
secureHandle('open-quick-add', ['main.html'], () => {
  openQuickAdd();
  return { ok: true };
});

secureHandle('dismiss-recovery-warning', ['main.html'], () => {
  recoveryWarning = '';
  broadcast();
  return { ok: true };
});

function removeOtherBgFiles(keepBasename) {
  try {
    const dir = dataDir();
    for (const entry of fs.readdirSync(dir)) {
      if (BG_FILENAME_RE.test(entry) && entry !== keepBasename) {
        try {
          fs.unlinkSync(path.join(dir, entry));
        } catch (_err) {}
      }
    }
  } catch (_err) {}
}

secureHandle('choose-image', ['main.html'], async () => {
  const r = await dialog.showOpenDialog(mainWin, {
    title: 'Choose a picture for the pop-up background',
    properties: ['openFile'],
    filters: [{ name: 'Images', extensions: ['jpg', 'jpeg', 'png', 'gif', 'webp'] }],
  });
  if (r.canceled || !r.filePaths[0]) return { ok: false, canceled: true };

  const src = r.filePaths[0];
  try {
    const stat = fs.statSync(src);
    if (!stat.isFile()) return { ok: false, error: 'Selected path is not a file.' };
    if (stat.size > MAX_BG_BYTES) {
      return { ok: false, error: 'Image is larger than 15 MB. Please pick a smaller file.' };
    }
  } catch (_err) {
    return { ok: false, error: 'Could not read that file.' };
  }

  let img;
  try {
    img = nativeImage.createFromPath(src);
  } catch (_err) {
    return { ok: false, error: 'Could not decode that image.' };
  }
  if (!img || img.isEmpty()) {
    return { ok: false, error: 'Unsupported or corrupted image file.' };
  }

  const size = img.getSize();
  if (size.width <= 0 || size.height <= 0) {
    return { ok: false, error: 'Image has invalid dimensions.' };
  }
  if (Math.max(size.width, size.height) > 1280) {
    img =
      size.width >= size.height
        ? img.resize({ width: 1280, quality: 'good' })
        : img.resize({ height: 1280, quality: 'good' });
  }

  const srcExt = path.extname(src).toLowerCase();
  const isJpeg = srcExt === '.jpg' || srcExt === '.jpeg';
  const outExt = isJpeg ? '.jpg' : '.png';
  const encoded = isJpeg ? img.toJPEG(85) : img.toPNG();
  if (!encoded || encoded.length === 0) {
    return { ok: false, error: 'Failed to process that image.' };
  }

  const destName = `popup-background${outExt}`;
  const dest = path.join(dataDir(), destName);
  const tmp = `${dest}.tmp`;
  try {
    fs.mkdirSync(dataDir(), { recursive: true });
    fs.writeFileSync(tmp, encoded, { mode: 0o600 });
    fs.renameSync(tmp, dest);
    removeOtherBgFiles(destName);
  } catch (_err) {
    try {
      if (fs.existsSync(tmp)) fs.unlinkSync(tmp);
    } catch (_cleanupErr) {}
    return { ok: false, error: 'Failed to save background image.' };
  }

  S.runtime.bgFile = dest;
  S.runtime.bgStamp = Date.now();
  S.settings.popBg = 'image';
  save();
  broadcast();
  return { ok: true };
});

secureHandle('clear-image', ['main.html'], () => {
  removeOtherBgFiles('');
  S.runtime.bgFile = '';
  S.runtime.bgStamp = 0;
  if (S.settings.popBg === 'image') S.settings.popBg = 'auto';
  save();
  broadcast();
  return { ok: true };
});

secureHandle('set-app-icon', ['main.html'], (_e, dataUrl) => {
  if (typeof dataUrl !== 'string' || dataUrl.length > MAX_ICON_DATA_URL_LEN) {
    return { ok: false, error: 'Invalid icon payload' };
  }
  if (!dataUrl.startsWith('data:image/png;base64,')) {
    return { ok: false, error: 'Icon must be PNG data URL' };
  }
  try {
    const img = nativeImage.createFromDataURL(dataUrl);
    if (!img || img.isEmpty()) return { ok: false, error: 'Empty icon image' };
    currentAppIcon = img;
    if (tray) {
      tray.setImage(
        img.resize({ width: process.platform === 'win32' ? 32 : 24, height: process.platform === 'win32' ? 32 : 24 })
      );
    }
    if (mainWin && !mainWin.isDestroyed()) {
      mainWin.setIcon(img);
    }
    return { ok: true };
  } catch (_err) {
    return { ok: false, error: 'Could not apply icon' };
  }
});

secureHandle('export-backup', ['main.html'], async () => {
  const d = new Date();
  const stamp = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  const r = await dialog.showSaveDialog(mainWin, {
    title: 'Export KAT-TODO backup',
    defaultPath: `kat-todo-backup-${stamp}.json`,
    filters: [{ name: 'JSON backup', extensions: ['json'] }],
  });
  if (r.canceled || !r.filePath) return { ok: false, canceled: true };
  const tmp = `${r.filePath}.tmp`;
  try {
    const payload = JSON.stringify(store.exportBackup(S), null, 2);
    fs.writeFileSync(tmp, payload, { encoding: 'utf8', mode: 0o600 });
    fs.renameSync(tmp, r.filePath);
    return { ok: true, path: r.filePath };
  } catch (_err) {
    try {
      if (fs.existsSync(tmp)) fs.unlinkSync(tmp);
    } catch (_cleanupErr) {}
    return { ok: false, error: 'Failed to write backup file.' };
  }
});

secureHandle('import-backup', ['main.html'], async (_e, mode) => {
  const importMode = mode === 'replace' ? 'replace' : 'merge';
  const r = await dialog.showOpenDialog(mainWin, {
    title: 'Import KAT-TODO backup',
    properties: ['openFile'],
    filters: [{ name: 'JSON backup', extensions: ['json'] }],
  });
  if (r.canceled || !r.filePaths[0]) return { ok: false, canceled: true };
  const src = r.filePaths[0];
  try {
    const stat = fs.statSync(src);
    if (!stat.isFile() || stat.size > MAX_IMPORT_BYTES) {
      return { ok: false, error: 'Backup file must be valid JSON under 5 MB.' };
    }
    const parsed = JSON.parse(fs.readFileSync(src, 'utf8'));
    if (
      importMode === 'replace' &&
      parsed &&
      typeof parsed === 'object' &&
      !Array.isArray(parsed) &&
      parsed.settings &&
      typeof parsed.settings === 'object' &&
      !Array.isArray(parsed.settings)
    ) {
      if (typeof parsed.settings.globalHotkey === 'string') {
        parsed.settings.globalHotkey = parsed.settings.globalHotkey.replace(/\bCommand\+/gi, 'CommandOrControl+');
      }
      if (
        typeof parsed.settings.snoozeUntil === 'number' &&
        Number.isFinite(parsed.settings.snoozeUntil) &&
        parsed.settings.snoozeUntil > 0 &&
        parsed.settings.snoozeUntil < 1e11
      ) {
        parsed.settings.snoozeUntil = Math.round(parsed.settings.snoozeUntil * 1000);
      }
    }
    const res = store.importBackup(S, parsed, importMode, nowSec());
    if (!res.ok) return { ok: false, error: res.error || 'Invalid backup file.' };
    if (importMode === 'replace') {
      registerGlobalHotkey();
    }
    save();
    broadcast();
    return { ok: true, added: res.added, replaced: res.replaced, warnings: res.warnings };
  } catch (_err) {
    return { ok: false, error: 'Could not read or parse that backup JSON.' };
  }
});

secureHandle('open-data-folder', ['main.html'], async () => {
  try {
    fs.mkdirSync(dataDir(), { recursive: true });
    const err = await shell.openPath(dataDir());
    return { ok: !err, error: err || '' };
  } catch (_err) {
    return { ok: false, error: 'Could not open data folder.' };
  }
});

secureHandle('open-releases', ['main.html'], async () => {
  try {
    await shell.openExternal(RELEASES_URL);
    return { ok: true };
  } catch (_err) {
    return { ok: false, error: 'Could not open Releases page.' };
  }
});

// ---------- Every 15 seconds ----------
let lastTickMs = null;
let tickInFlight = false;

async function tick() {
  if (tickInFlight) return;
  tickInFlight = true;
  try {
    const nowMs = Date.now();
    const idleSec = powerMonitor.getSystemIdleTime();
    const lookingAtApp = Boolean(mainWin && !mainWin.isDestroyed() && mainWin.isVisible() && mainWin.isFocused());
    const everyAtStart = S.settings.every;
    const lastSlotAtStart = S.runtime.lastSlot;
    const curSlot = scheduler.slot(nowMs, everyAtStart);

    const step = scheduler.stepTick({
      state: S,
      nowMs,
      lastTickMs,
      idleSec,
      lookingAtApp,
      busy,
      isFullscreen: false,
    });
    lastTickMs = nowMs;

    if (step.dirty) save();
    sendCountdown();

    if (step.action !== 'pop' && step.action !== 'checkin') return;
    if (step.action === 'pop' && openItems().length === 0) return;

    const fsActive = await isFullscreenActive();
    if (fsActive) {
      if (step.action === 'pop' && S.settings.every === everyAtStart && S.runtime.lastSlot === curSlot) {
        S.runtime.lastSlot = lastSlotAtStart;
        save();
      }
      return;
    }

    if (busy) return;
    if (step.action === 'checkin') {
      popNow(false, true);
    } else {
      popNow(false, false);
    }
  } finally {
    tickInFlight = false;
  }
}

// ---------- Start ----------
app.on('second-instance', showMain);
app.on('before-quit', () => {
  quitting = true;
});
app.on('will-quit', () => {
  try {
    globalShortcut.unregisterAll();
  } catch (_err) {}
});
app.on('window-all-closed', () => {
  // Keep running in the tray.
});

app.whenReady().then(() => {
  session.defaultSession.setPermissionRequestHandler((_wc, _permission, cb) => cb(false));
  registerBgProtocol();
  load();
  createMain(!process.argv.includes('--hidden'));

  const trayIcon = nativeImage.createFromPath(R('tray32.png'));
  const fallbackIcon = nativeImage.createFromPath(defaultIconPath());
  try {
    tray = new Tray(trayIcon.isEmpty() ? fallbackIcon : trayIcon);
    tray.on('click', showMain);
    updateTray();
  } catch (err) {
    console.error('[KAT-TODO] Tray unavailable:', err && err.message ? err.message : err);
  }

  registerGlobalHotkey();
  nativeTheme.on('updated', broadcast);
  lastTickMs = Date.now();
  setInterval(tick, 15000);
});
