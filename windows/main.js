// KAT-TODO for Windows: the same app as the Mac version, built on Electron.
const { app, BrowserWindow, Tray, Menu, ipcMain, screen, nativeTheme, powerMonitor, dialog, nativeImage } = require('electron');
const path = require('path');
const fs = require('fs');

if (!app.requestSingleInstanceLock()) { app.quit(); process.exit(0); }
app.setAppUserModelId('com.logesh.kattodo');

const R = (...p) => path.join(__dirname, 'renderer', ...p);
const dataDir = () => app.getPath('userData');
const dataFile = () => path.join(dataDir(), 'kattodo.json');

// ---------- Saved state ----------
let S = {
  items: [], every: 3600, popOn: true, popBg: 'auto', bgFile: '',
  dailyCheckIn: true, openAtLogin: true, firstRunDone: false,
  coat: 'ginger', customFur: '9a6a4a', customChest: 'f6eee4',
  checkInDay: '', activeDay: '', activeSeconds: 0
};
function load() {
  try { Object.assign(S, JSON.parse(fs.readFileSync(dataFile(), 'utf8'))); } catch (e) {}
  if (S.popBg === 'image' && !(S.bgFile && fs.existsSync(S.bgFile))) S.popBg = 'auto';
}
function save() {
  try { fs.mkdirSync(dataDir(), { recursive: true }); fs.writeFileSync(dataFile(), JSON.stringify(S, null, 1)); } catch (e) {}
}
const open = () => S.items.filter(t => !t.done);
const finished = () => S.items.filter(t => t.done);
function clearFinished() { if (finished().length) { S.items = open(); save(); } }

// A day runs from 4 am to 4 am.
function dayKey() {
  const d = new Date(Date.now() - 4 * 3600 * 1000);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}
const slot = () => Math.floor(Date.now() / 1000 / Math.max(S.every, 60));

function publicState() {
  return {
    items: S.items, every: S.every, popOn: S.popOn, popBg: S.popBg,
    bgUrl: S.bgFile ? 'file:///' + S.bgFile.replace(/\\/g, '/') + '?v=' + (S.bgStamp || 0) : '',
    dailyCheckIn: S.dailyCheckIn, openAtLogin: S.openAtLogin,
    coat: S.coat, customFur: S.customFur, customChest: S.customChest,
    systemDark: nativeTheme.shouldUseDarkColors,
    minutesToNext: Math.max(1, Math.ceil(((slot() + 1) * Math.max(S.every, 60) - Date.now() / 1000) / 60))
  };
}
function broadcast() {
  for (const w of [mainWin, cardWin]) if (w && !w.isDestroyed()) w.webContents.send('state', publicState());
  updateTray();
}

// ---------- Main window ----------
let mainWin = null, quitting = false;
function createMain(show) {
  mainWin = new BrowserWindow({
    width: 440, height: 800, minWidth: 380, minHeight: 560, show: false,
    backgroundColor: '#000000', title: 'KAT-TODO', autoHideMenuBar: true,
    icon: path.join(__dirname, 'build', 'icon.png'),
    webPreferences: { preload: path.join(__dirname, 'preload.js') }
  });
  mainWin.removeMenu();
  mainWin.loadFile(R('main.html'));
  mainWin.once('ready-to-show', () => { if (show) mainWin.show(); });
  mainWin.on('close', e => { if (!quitting) { e.preventDefault(); mainWin.hide(); } });
}
function showMain() {
  if (!mainWin || mainWin.isDestroyed()) createMain(true);
  if (mainWin.isMinimized()) mainWin.restore();
  mainWin.show(); mainWin.focus();
}

// ---------- Tray (bottom-right of the taskbar) ----------
let tray = null;
function updateTray() {
  if (!tray) return;
  const n = open().length;
  tray.setToolTip(n ? `KAT-TODO: ${n} to do` : 'KAT-TODO: all clear');
  const list = S.items.slice(0, 12).map(t => ({
    label: t.text.length > 50 ? t.text.slice(0, 49) + '…' : t.text, type: 'checkbox', checked: t.done,
    click: () => { t.done = !t.done; save(); broadcast(); }
  }));
  tray.setContextMenu(Menu.buildFromTemplate([
    ...(list.length ? list : [{ label: 'Nothing to do', enabled: false }]),
    { type: 'separator' },
    { label: 'Send the cat now', click: () => popNow(true, false) },
    { label: 'Check in now', click: () => popNow(true, true) },
    { label: 'Pop-ups on', type: 'checkbox', checked: S.popOn, click: () => { S.popOn = !S.popOn; save(); broadcast(); } },
    { type: 'separator' },
    { label: 'Open KAT-TODO', click: showMain },
    { label: 'Quit KAT-TODO', click: () => { quitting = true; app.quit(); } }
  ]));
}

// ---------- The cat ----------
const WALK = [[1, 2, 3, 4], 8], DASH = [[5, 6, 7, 8], 9];
const IDLES = [ // frames, fps, seconds, weight
  [[0], 1, 1.0, 3], [[9], 1, 2.2, 3], [[10], 1, 1.8, 2], [[14], 1, 2.5, 2], [[15], 1, 3.5, 1],
  [[16, 14], 1.5, 2.0, 1], [[11, 12], 3, 2.2, 2], [[13, 9], 2.5, 2.2, 2], [[17], 1, 1.2, 2],
  [[19], 1, 1.2, 1], [[20], 1, 1.8, 1], [[21, 0], 3, 1.0, 2], [[22, 23], 2, 1.6, 2], [[18], 1, 1.0, 1]
];
const CW = 160, CH = 128;
let busy = false, checkInMode = false, catWin = null, catTimer = null, cat = null, area = null;

function pickIdle() {
  const tot = IDLES.reduce((a, m) => a + m[3], 0); let r = Math.random() * tot;
  for (const m of IDLES) { if (r < m[3]) return m; r -= m[3]; } return IDLES[0];
}
function travel(fast) {
  cat.mode = fast ? 'dash' : 'walk'; [cat.frames, cat.fps] = fast ? DASH : WALK; cat.t = 0;
  cat.tx = area.x + 10 + Math.random() * Math.max(10, area.width - CW - 20);
  cat.ty = area.y + 10 + Math.random() * Math.max(10, area.height - CH - 20);
  const base = Math.max(150, Math.min(area.width, 1600) / 9);
  cat.speed = fast ? base * (2.4 + Math.random() * 0.8) : base * (0.8 + Math.random() * 0.4);
}
function popNow(preview, checkIn) {
  if (busy) return;
  clearFinished(); broadcast();
  if (!preview && !checkIn && open().length === 0) return;
  busy = true; checkInMode = !!checkIn;
  area = screen.getDisplayNearestPoint(screen.getCursorScreenPoint()).workArea;
  catWin = new BrowserWindow({
    width: CW, height: CH, transparent: true, frame: false, resizable: false, movable: false,
    alwaysOnTop: true, skipTaskbar: true, focusable: false, hasShadow: false, show: false,
    webPreferences: { preload: path.join(__dirname, 'preload.js') }
  });
  catWin.setAlwaysOnTop(true, 'screen-saver');
  catWin.loadFile(R('cat.html'));
  const edge = Math.floor(Math.random() * 4);
  cat = {
    x: edge === 0 ? area.x - CW - 10 : edge === 1 ? area.x + area.width + 10 : area.x + Math.random() * (area.width - CW),
    y: edge === 2 ? area.y - CH - 10 : edge === 3 ? area.y + area.height + 10 : area.y + Math.random() * (area.height - CH),
    flip: false, el: 0, last: Date.now(), shown: -1, shownFlip: null
  };
  travel(false);
  catWin.setPosition(Math.round(cat.x), Math.round(cat.y));
  catWin.once('ready-to-show', () => catWin && catWin.showInactive());
  catTimer = setInterval(stepCat, 16);
}
function stepCat() {
  if (!catWin || catWin.isDestroyed()) return;
  const now = Date.now(), dt = Math.min(0.05, (now - cat.last) / 1000);
  cat.last = now; cat.el += dt; cat.t += dt;
  if (cat.mode !== 'leave' && cat.el > 25) {
    cat.mode = 'leave'; [cat.frames, cat.fps] = DASH; cat.speed = Math.max(500, area.width / 2.5);
    cat.tx = cat.x < area.x + area.width / 2 ? area.x - CW - 60 : area.x + area.width + 60; cat.ty = cat.y;
  }
  if (cat.mode === 'idle') {
    cat.left -= dt; if (cat.left <= 0) travel(Math.random() < 0.3);
  } else {
    const dx = cat.tx - cat.x, dy = cat.ty - cat.y, d = Math.hypot(dx, dy), s = cat.speed * dt;
    if (d <= s) {
      cat.x = cat.tx; cat.y = cat.ty;
      if (cat.mode === 'leave') { stopCat(); showCard(area.x + area.width - 180, area.y + 140); return; }
      if (Math.random() < 0.55) { const m = pickIdle(); cat.mode = 'idle'; cat.frames = m[0]; cat.fps = m[1]; cat.left = m[2]; cat.t = 0; }
      else travel(Math.random() < 0.3);
    } else {
      cat.x += dx / d * s; cat.y += dy / d * s;
      if (Math.abs(dx) > 2) cat.flip = dx > 0; // the cat faces left; flip it when it runs right
    }
  }
  const f = cat.frames[Math.floor(cat.t * cat.fps) % cat.frames.length];
  if (f !== cat.shown || cat.flip !== cat.shownFlip) {
    cat.shown = f; cat.shownFlip = cat.flip;
    catWin.webContents.send('cat-frame', { frame: f, flip: cat.flip });
  }
  catWin.setPosition(Math.round(cat.x), Math.round(cat.y));
}
function stopCat() {
  clearInterval(catTimer); catTimer = null;
  if (catWin && !catWin.isDestroyed()) catWin.destroy();
  catWin = null;
}
ipcMain.on('cat-caught', () => {
  if (!catWin) return;
  const p = screen.getCursorScreenPoint();
  const w = catWin; clearInterval(catTimer); catTimer = null; catWin = null;
  setTimeout(() => { if (!w.isDestroyed()) w.destroy(); }, 300);
  showCard(p.x, p.y);
});

// ---------- The card ----------
let cardWin = null;
function showCard(cx, cy) {
  cardWin = new BrowserWindow({
    width: 340, height: 300, transparent: true, frame: false, resizable: false,
    alwaysOnTop: true, skipTaskbar: true, focusable: checkInMode, hasShadow: false, show: false,
    webPreferences: { preload: path.join(__dirname, 'preload.js') }
  });
  cardWin.setAlwaysOnTop(true, 'screen-saver');
  cardWin.loadFile(R('card.html'), { query: { checkin: checkInMode ? '1' : '0' } });
  cardWin.__spot = { x: cx, y: cy };
}
ipcMain.on('card-size', (e, h) => {
  if (!cardWin || cardWin.isDestroyed()) return;
  const w = 340, height = Math.min(Math.ceil(h), 620);
  const x = Math.round(Math.min(Math.max(cardWin.__spot.x - w / 2, area.x + 4), area.x + area.width - w - 4));
  const y = Math.round(Math.min(Math.max(cardWin.__spot.y - height / 2, area.y + 4), area.y + area.height - height - 4));
  cardWin.setBounds({ x, y, width: w, height });
  if (!cardWin.isVisible()) {
    if (checkInMode) { cardWin.show(); cardWin.focus(); } else cardWin.showInactive();
  }
});
function endCard(openMainAfter) {
  if (cardWin && !cardWin.isDestroyed()) cardWin.destroy();
  cardWin = null; busy = false;
  if (openMainAfter) showMain();
}
ipcMain.on('card-close', () => endCard(false));
ipcMain.on('card-open', () => endCard(true));

// ---------- Actions from the windows ----------
ipcMain.handle('get-state', () => publicState());
ipcMain.on('add', (e, text) => {
  const t = String(text || '').trim(); if (!t) return;
  S.items.push({ id: Date.now().toString(36) + Math.random().toString(36).slice(2, 6), text: t.slice(0, 300), done: false });
  save(); broadcast();
});
ipcMain.on('toggle', (e, id) => { const t = S.items.find(x => x.id === id); if (t) { t.done = !t.done; save(); broadcast(); } });
ipcMain.on('remove', (e, id) => { S.items = S.items.filter(x => x.id !== id); save(); broadcast(); });
ipcMain.on('clear-finished', () => { clearFinished(); broadcast(); });
ipcMain.on('send-cat', (e, checkIn) => popNow(true, !!checkIn));
ipcMain.on('set', (e, key, val) => {
  if (key === 'every') S.every = Number(val) || 3600;
  else if (key === 'popOn') S.popOn = !!val;
  else if (key === 'dailyCheckIn') S.dailyCheckIn = !!val;
  else if (key === 'popBg' && ['auto', 'dark', 'light'].includes(val)) S.popBg = val;
  else if (key === 'popBg' && val === 'image' && S.bgFile) S.popBg = 'image';
  else if (key === 'coat' && typeof val === 'string' && /^[a-z]{3,12}$/.test(val)) S.coat = val;
  else if ((key === 'customFur' || key === 'customChest') && /^[0-9a-f]{6}$/.test(val)) S[key] = val;
  else if (key === 'openAtLogin') { S.openAtLogin = !!val; applyLogin(); }
  save(); broadcast();
});
ipcMain.handle('choose-image', async () => {
  const r = await dialog.showOpenDialog(mainWin, {
    title: 'Pick a picture for the pop-up background', properties: ['openFile'],
    filters: [{ name: 'Pictures', extensions: ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'] }]
  });
  if (r.canceled || !r.filePaths[0]) return false;
  try {
    const ext = path.extname(r.filePaths[0]).toLowerCase() || '.jpg';
    const dest = path.join(dataDir(), 'popup-background' + ext);
    fs.copyFileSync(r.filePaths[0], dest);
    S.bgFile = dest; S.bgStamp = Date.now(); S.popBg = 'image'; save(); broadcast();
    return true;
  } catch (e) { return false; }
});

function applyLogin() {
  try { app.setLoginItemSettings({ openAtLogin: S.openAtLogin, args: ['--hidden'] }); } catch (e) {}
}

// ---------- Every 15 seconds ----------
let lastSlot = 0;
function tick() {
  // Active use: mouse or keyboard touched in the last 5 minutes. Sleep stops this timer.
  const today = dayKey();
  if (S.activeDay !== today) { S.activeDay = today; S.activeSeconds = 0; }
  if (powerMonitor.getSystemIdleTime() < 300) S.activeSeconds += 15;
  if (S.dailyCheckIn && S.checkInDay !== today && S.activeSeconds >= 30 * 60 && !busy) {
    S.checkInDay = today; save();
    popNow(false, true); lastSlot = slot(); return;
  }
  save();
  if (mainWin && !mainWin.isDestroyed()) mainWin.webContents.send('state', publicState());
  if (slot() === lastSlot) return;
  lastSlot = slot();
  const looking = mainWin && mainWin.isVisible() && mainWin.isFocused();
  if (S.popOn && !looking) popNow(false, false);
}

// ---------- Start ----------
app.on('second-instance', showMain);
app.on('before-quit', () => { quitting = true; });
app.on('window-all-closed', e => { /* keep running in the tray */ });
app.whenReady().then(() => {
  load();
  if (!S.firstRunDone) { S.firstRunDone = true; save(); }
  applyLogin();
  createMain(!process.argv.includes('--hidden'));
  const trayIcon = nativeImage.createFromPath(R('tray32.png'));
  tray = new Tray(trayIcon.isEmpty() ? nativeImage.createFromPath(path.join(__dirname, 'build', 'icon.png')) : trayIcon);
  tray.on('click', showMain);
  updateTray();
  nativeTheme.on('updated', broadcast);
  lastSlot = slot();
  setInterval(tick, 15000);
});
