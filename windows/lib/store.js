'use strict';

/**
 * KAT-TODO v2 state store, validation, migration, atomic persistence,
 * CRUD helpers, undo manager, backup export/import, and card sorting.
 *
 * Exports:
 *   Constants:
 *     SCHEMA_VERSION, ALLOWED_EVERY, ALLOWED_PRIORITIES, ALLOWED_THEMES,
 *     ALLOWED_POP_BG, MAX_TEXT_LEN, MAX_ITEMS, MAX_ARCHIVE, MAX_UNDO
 *   Validation & migration:
 *     defaultState(), isValidDateKey(s), migrateAndValidate(raw, nowSec?)
 *   Persistence:
 *     loadState(filePath, { fs, now }?), saveStateAtomic(filePath, state, { fs }?)
 *   CRUD (mutate `state` in place; `removeTask`, `archiveFinished`, `clearArchive`
 *         accept an optional `undo` manager from createUndoManager()):
 *     addTask(state, { text, due, priority }, nowSec?)
 *     updateTask(state, id, patch, nowSec?)
 *     toggleTask(state, id, nowSec?)
 *     removeTask(state, id, undo?)
 *     reorderTasks(state, orderedIds)
 *     archiveFinished(state, nowSec?, undo?)
 *     restoreArchived(state, id, nowSec?)
 *     deleteArchived(state, id)
 *     clearArchive(state, undo?)
 *   Undo:
 *     createUndoManager(limit?) -> { push, undo, canUndo, peek, clear, size }
 *   Settings:
 *     setSetting(state, key, value)
 *   Backup:
 *     exportBackup(state, nowIso?), importBackup(state, payload, mode?, nowSec?)
 *   View helper:
 *     sortForCard(items)
 */

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const coatsData = require('../shared/coats.json');

const SCHEMA_VERSION = 2;
const ALLOWED_EVERY = Object.freeze([900, 1800, 3600, 7200, 10800]);
const ALLOWED_PRIORITIES = Object.freeze(['none', 'normal', 'high']);
const ALLOWED_THEMES = Object.freeze(['system', 'dark', 'light']);
const ALLOWED_POP_BG = Object.freeze(['auto', 'dark', 'light', 'image']);
const MAX_TEXT_LEN = 300;
const MAX_ITEMS = 500;
const MAX_ARCHIVE = 500;
const MAX_UNDO = 20;

const VALID_COAT_IDS = Object.freeze([...coatsData.presets.map((p) => p.id), 'custom']);
const DANGEROUS_KEYS = Object.freeze(['__proto__', 'constructor', 'prototype']);
const TIME_HHMM_RE = /^([01]\d|2[0-3]):[0-5]\d$/;
const HEX6_LOWER_RE = /^[0-9a-f]{6}$/;
const HEX6_ANY_RE = /^[0-9a-f]{6}$/i;
const DATE_KEY_RE = /^(\d{4})-(\d{2})-(\d{2})$/;
const REPO_SLUG_RE = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;
const BACKUP_FORMAT = 'kat-todo-backup';

function hasOwn(obj, key) {
  return Object.prototype.hasOwnProperty.call(obj, key);
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function isFiniteNonNeg(v) {
  return typeof v === 'number' && Number.isFinite(v) && v >= 0;
}

function isValidTimeHHMM(s) {
  return typeof s === 'string' && TIME_HHMM_RE.test(s);
}

function isValidDateKey(s) {
  if (typeof s !== 'string') return false;
  const m = DATE_KEY_RE.exec(s);
  if (!m) return false;
  const year = Number(m[1]);
  const month = Number(m[2]);
  const day = Number(m[3]);
  if (month < 1 || month > 12 || day < 1 || day > 31) return false;
  const dt = new Date(Date.UTC(year, month - 1, day));
  return dt.getUTCFullYear() === year && dt.getUTCMonth() === month - 1 && dt.getUTCDate() === day;
}

function warnDangerousKeys(obj, label, warnings) {
  if (!isPlainObject(obj)) return;
  for (const key of DANGEROUS_KEYS) {
    if (hasOwn(obj, key)) {
      warnings.push(`Ignored forbidden key "${key}" in ${label}`);
    }
  }
}

function defaultSettings() {
  return {
    every: 3600,
    popOn: true,
    snoozeUntil: 0,
    theme: 'system',
    popBg: 'auto',
    coat: 'ginger',
    customFur: '9a6a4a',
    customChest: 'f6eee4',
    dailyCheckIn: true,
    openAtLogin: true,
    quietHours: { enabled: false, start: '22:00', end: '08:00' },
    pauseInFullscreen: true,
    soundEnabled: false,
    globalHotkey: 'CommandOrControl+Shift+K',
    updateRepo: 'margoni007/kat-todo',
  };
}

function defaultRuntime() {
  return {
    activeDay: '',
    activeSeconds: 0,
    checkInDay: '',
    firstRunDone: false,
    lastSlot: null,
    bgFile: '',
    bgStamp: 0,
  };
}

function defaultState() {
  return {
    schemaVersion: SCHEMA_VERSION,
    items: [],
    archive: [],
    settings: defaultSettings(),
    runtime: defaultRuntime(),
  };
}

function cloneItem(it) {
  return {
    id: it.id,
    text: it.text,
    done: it.done,
    created: it.created,
    completedAt: it.completedAt,
    due: it.due,
    priority: it.priority,
    order: it.order,
  };
}

function cloneArchived(it) {
  return {
    id: it.id,
    text: it.text,
    created: it.created,
    completedAt: it.completedAt,
    due: it.due,
    priority: it.priority,
  };
}

function cloneSettings(s) {
  return {
    every: s.every,
    popOn: s.popOn,
    snoozeUntil: s.snoozeUntil,
    theme: s.theme,
    popBg: s.popBg,
    coat: s.coat,
    customFur: s.customFur,
    customChest: s.customChest,
    dailyCheckIn: s.dailyCheckIn,
    openAtLogin: s.openAtLogin,
    quietHours: {
      enabled: s.quietHours.enabled,
      start: s.quietHours.start,
      end: s.quietHours.end,
    },
    pauseInFullscreen: s.pauseInFullscreen,
    soundEnabled: s.soundEnabled,
    globalHotkey: s.globalHotkey,
    updateRepo: s.updateRepo,
  };
}

function sanitizeItems(rawItems, warnings, nowSec) {
  if (!Array.isArray(rawItems)) {
    warnings.push('items must be an array; reset to []');
    return [];
  }
  const seen = new Set();
  const out = [];
  for (let i = 0; i < rawItems.length; i++) {
    const raw = rawItems[i];
    if (!isPlainObject(raw)) {
      warnings.push(`Dropped malformed item at index ${i}`);
      continue;
    }
    warnDangerousKeys(raw, `items[${i}]`, warnings);
    if (!hasOwn(raw, 'id') || typeof raw.id !== 'string' || raw.id.length === 0 || raw.id.length > 128) {
      warnings.push(`Dropped item at index ${i}: invalid id`);
      continue;
    }
    if (seen.has(raw.id)) {
      warnings.push(`Dropped duplicate item id "${raw.id}"`);
      continue;
    }
    if (!hasOwn(raw, 'text') || typeof raw.text !== 'string') {
      warnings.push(`Dropped item "${raw.id}": invalid text`);
      continue;
    }
    let text = raw.text.trim();
    if (!text) {
      warnings.push(`Dropped item "${raw.id}": empty text`);
      continue;
    }
    if (text.length > MAX_TEXT_LEN) {
      text = text.slice(0, MAX_TEXT_LEN);
      warnings.push(`Clamped item "${raw.id}" text to ${MAX_TEXT_LEN} chars`);
    }
    const done = hasOwn(raw, 'done') ? Boolean(raw.done) : false;
    const created = hasOwn(raw, 'created') && isFiniteNonNeg(raw.created) ? raw.created : nowSec;
    let completedAt = null;
    if (done) {
      completedAt = hasOwn(raw, 'completedAt') && isFiniteNonNeg(raw.completedAt) ? raw.completedAt : nowSec;
    }
    let due = null;
    if (hasOwn(raw, 'due') && raw.due !== null && raw.due !== '') {
      if (isValidDateKey(raw.due)) {
        due = raw.due;
      } else {
        warnings.push(`Cleared invalid due date on item "${raw.id}"`);
      }
    }
    let priority = 'normal';
    if (hasOwn(raw, 'priority')) {
      if (ALLOWED_PRIORITIES.includes(raw.priority)) {
        priority = raw.priority;
      } else {
        warnings.push(`Reset invalid priority on item "${raw.id}" to "normal"`);
      }
    }
    const order = hasOwn(raw, 'order') && Number.isInteger(raw.order) && raw.order >= 0 ? raw.order : out.length;

    seen.add(raw.id);
    out.push({ id: raw.id, text, done, created, completedAt, due, priority, order });
    if (out.length >= MAX_ITEMS) {
      if (i < rawItems.length - 1) {
        warnings.push(`Truncated items to maximum of ${MAX_ITEMS}`);
      }
      break;
    }
  }
  return out;
}

function sanitizeArchive(rawArchive, warnings, nowSec) {
  if (!Array.isArray(rawArchive)) {
    warnings.push('archive must be an array; reset to []');
    return [];
  }
  const seen = new Set();
  const out = [];
  for (let i = 0; i < rawArchive.length; i++) {
    const raw = rawArchive[i];
    if (!isPlainObject(raw)) {
      warnings.push(`Dropped malformed archive entry at index ${i}`);
      continue;
    }
    warnDangerousKeys(raw, `archive[${i}]`, warnings);
    if (!hasOwn(raw, 'id') || typeof raw.id !== 'string' || raw.id.length === 0 || raw.id.length > 128) {
      warnings.push(`Dropped archive entry at index ${i}: invalid id`);
      continue;
    }
    if (seen.has(raw.id)) {
      warnings.push(`Dropped duplicate archive id "${raw.id}"`);
      continue;
    }
    if (!hasOwn(raw, 'text') || typeof raw.text !== 'string') {
      warnings.push(`Dropped archive entry "${raw.id}": invalid text`);
      continue;
    }
    let text = raw.text.trim();
    if (!text) {
      warnings.push(`Dropped archive entry "${raw.id}": empty text`);
      continue;
    }
    if (text.length > MAX_TEXT_LEN) {
      text = text.slice(0, MAX_TEXT_LEN);
      warnings.push(`Clamped archive entry "${raw.id}" text to ${MAX_TEXT_LEN} chars`);
    }
    const created = hasOwn(raw, 'created') && isFiniteNonNeg(raw.created) ? raw.created : nowSec;
    const completedAt = hasOwn(raw, 'completedAt') && isFiniteNonNeg(raw.completedAt) ? raw.completedAt : created;
    let due = null;
    if (hasOwn(raw, 'due') && raw.due !== null && raw.due !== '') {
      if (isValidDateKey(raw.due)) {
        due = raw.due;
      } else {
        warnings.push(`Cleared invalid due date on archive entry "${raw.id}"`);
      }
    }
    let priority = 'normal';
    if (hasOwn(raw, 'priority')) {
      if (ALLOWED_PRIORITIES.includes(raw.priority)) {
        priority = raw.priority;
      } else {
        warnings.push(`Reset invalid priority on archive entry "${raw.id}" to "normal"`);
      }
    }
    seen.add(raw.id);
    out.push({ id: raw.id, text, created, completedAt, due, priority });
  }
  if (out.length > MAX_ARCHIVE) {
    out.sort((a, b) => a.completedAt - b.completedAt);
    warnings.push(`Trimmed archive to most recent ${MAX_ARCHIVE} entries`);
    return out.slice(out.length - MAX_ARCHIVE);
  }
  return out;
}

function applySettingsFields(src, settings, warnings, label) {
  warnDangerousKeys(src, label, warnings);
  if (hasOwn(src, 'every')) {
    if (typeof src.every === 'number' && ALLOWED_EVERY.includes(src.every)) {
      settings.every = src.every;
    } else {
      warnings.push(`Invalid ${label}.every; kept default ${settings.every}`);
    }
  }
  if (hasOwn(src, 'popOn')) {
    if (typeof src.popOn === 'boolean') settings.popOn = src.popOn;
    else warnings.push(`Invalid ${label}.popOn; kept default`);
  }
  if (hasOwn(src, 'snoozeUntil')) {
    if (isFiniteNonNeg(src.snoozeUntil)) settings.snoozeUntil = src.snoozeUntil;
    else warnings.push(`Invalid ${label}.snoozeUntil; kept default`);
  }
  if (hasOwn(src, 'theme')) {
    if (ALLOWED_THEMES.includes(src.theme)) settings.theme = src.theme;
    else warnings.push(`Invalid ${label}.theme; kept default`);
  }
  if (hasOwn(src, 'popBg')) {
    if (ALLOWED_POP_BG.includes(src.popBg)) settings.popBg = src.popBg;
    else warnings.push(`Invalid ${label}.popBg; kept default`);
  }
  if (hasOwn(src, 'coat')) {
    if (typeof src.coat === 'string' && VALID_COAT_IDS.includes(src.coat)) settings.coat = src.coat;
    else warnings.push(`Invalid ${label}.coat; kept default`);
  }
  if (hasOwn(src, 'customFur')) {
    if (typeof src.customFur === 'string' && HEX6_ANY_RE.test(src.customFur)) {
      settings.customFur = src.customFur.toLowerCase();
    } else {
      warnings.push(`Invalid ${label}.customFur; kept default`);
    }
  }
  if (hasOwn(src, 'customChest')) {
    if (typeof src.customChest === 'string' && HEX6_ANY_RE.test(src.customChest)) {
      settings.customChest = src.customChest.toLowerCase();
    } else {
      warnings.push(`Invalid ${label}.customChest; kept default`);
    }
  }
  if (hasOwn(src, 'dailyCheckIn')) {
    if (typeof src.dailyCheckIn === 'boolean') settings.dailyCheckIn = src.dailyCheckIn;
    else warnings.push(`Invalid ${label}.dailyCheckIn; kept default`);
  }
  if (hasOwn(src, 'openAtLogin')) {
    if (typeof src.openAtLogin === 'boolean') settings.openAtLogin = src.openAtLogin;
    else warnings.push(`Invalid ${label}.openAtLogin; kept default`);
  }
  if (hasOwn(src, 'quietHours')) {
    if (isPlainObject(src.quietHours)) {
      warnDangerousKeys(src.quietHours, `${label}.quietHours`, warnings);
      const q = src.quietHours;
      const enabled = hasOwn(q, 'enabled') && typeof q.enabled === 'boolean' ? q.enabled : settings.quietHours.enabled;
      const start = hasOwn(q, 'start') && isValidTimeHHMM(q.start) ? q.start : settings.quietHours.start;
      const end = hasOwn(q, 'end') && isValidTimeHHMM(q.end) ? q.end : settings.quietHours.end;
      if (hasOwn(q, 'start') && !isValidTimeHHMM(q.start)) {
        warnings.push(`Invalid ${label}.quietHours.start; kept default`);
      }
      if (hasOwn(q, 'end') && !isValidTimeHHMM(q.end)) {
        warnings.push(`Invalid ${label}.quietHours.end; kept default`);
      }
      settings.quietHours = { enabled, start, end };
    } else {
      warnings.push(`Invalid ${label}.quietHours; kept default`);
    }
  }
  if (hasOwn(src, 'pauseInFullscreen')) {
    if (typeof src.pauseInFullscreen === 'boolean') settings.pauseInFullscreen = src.pauseInFullscreen;
    else warnings.push(`Invalid ${label}.pauseInFullscreen; kept default`);
  }
  if (hasOwn(src, 'soundEnabled')) {
    if (typeof src.soundEnabled === 'boolean') settings.soundEnabled = src.soundEnabled;
    else warnings.push(`Invalid ${label}.soundEnabled; kept default`);
  }
  if (hasOwn(src, 'globalHotkey')) {
    if (
      typeof src.globalHotkey === 'string' &&
      src.globalHotkey.trim().length > 0 &&
      src.globalHotkey.trim().length <= 64
    ) {
      settings.globalHotkey = src.globalHotkey.trim();
    } else {
      warnings.push(`Invalid ${label}.globalHotkey; kept default`);
    }
  }
  if (hasOwn(src, 'updateRepo')) {
    if (
      typeof src.updateRepo === 'string' &&
      src.updateRepo.length <= 128 &&
      (src.updateRepo === '' || REPO_SLUG_RE.test(src.updateRepo))
    ) {
      settings.updateRepo = src.updateRepo;
    } else {
      warnings.push(`Invalid ${label}.updateRepo; kept default`);
    }
  }
}

function applyRuntimeFields(src, runtime, warnings, label) {
  warnDangerousKeys(src, label, warnings);
  if (hasOwn(src, 'activeDay')) {
    if (src.activeDay === '' || isValidDateKey(src.activeDay)) runtime.activeDay = src.activeDay;
    else warnings.push(`Invalid ${label}.activeDay; kept default`);
  }
  if (hasOwn(src, 'activeSeconds')) {
    if (isFiniteNonNeg(src.activeSeconds)) runtime.activeSeconds = src.activeSeconds;
    else warnings.push(`Invalid ${label}.activeSeconds; kept default`);
  }
  if (hasOwn(src, 'checkInDay')) {
    if (src.checkInDay === '' || isValidDateKey(src.checkInDay)) runtime.checkInDay = src.checkInDay;
    else warnings.push(`Invalid ${label}.checkInDay; kept default`);
  }
  if (hasOwn(src, 'firstRunDone')) {
    if (typeof src.firstRunDone === 'boolean') runtime.firstRunDone = src.firstRunDone;
    else warnings.push(`Invalid ${label}.firstRunDone; kept default`);
  }
  if (hasOwn(src, 'lastSlot')) {
    if (src.lastSlot === null || (Number.isInteger(src.lastSlot) && src.lastSlot >= 0)) {
      runtime.lastSlot = src.lastSlot;
    } else {
      warnings.push(`Invalid ${label}.lastSlot; kept null`);
    }
  }
  if (hasOwn(src, 'bgFile')) {
    if (typeof src.bgFile === 'string') runtime.bgFile = src.bgFile;
    else warnings.push(`Invalid ${label}.bgFile; kept empty`);
  }
  if (hasOwn(src, 'bgStamp')) {
    if (isFiniteNonNeg(src.bgStamp)) runtime.bgStamp = src.bgStamp;
    else warnings.push(`Invalid ${label}.bgStamp; kept 0`);
  }
}

function migrateAndValidate(raw, nowSec = Math.floor(Date.now() / 1000)) {
  const state = defaultState();
  const warnings = [];
  if (!isPlainObject(raw)) {
    warnings.push('Top-level state must be a plain object; using defaults');
    return { state, warnings, migrated: false };
  }
  warnDangerousKeys(raw, 'root', warnings);

  const isV2 = hasOwn(raw, 'schemaVersion') && raw.schemaVersion === SCHEMA_VERSION;
  const isV1 = !hasOwn(raw, 'schemaVersion') || raw.schemaVersion === 1;
  let migrated = false;

  if (isV1 && !isV2) {
    migrated = true;
    if (hasOwn(raw, 'items')) {
      state.items = sanitizeItems(raw.items, warnings, nowSec);
    }
    applySettingsFields(raw, state.settings, warnings, 'v1');
    applyRuntimeFields(raw, state.runtime, warnings, 'v1');
  } else {
    if (!isV2) {
      warnings.push(`Unsupported schemaVersion ${String(raw.schemaVersion)}; validating known v2 fields`);
    }
    if (hasOwn(raw, 'items')) {
      state.items = sanitizeItems(raw.items, warnings, nowSec);
    }
    if (hasOwn(raw, 'archive')) {
      state.archive = sanitizeArchive(raw.archive, warnings, nowSec);
    }
    if (hasOwn(raw, 'settings')) {
      if (isPlainObject(raw.settings)) {
        applySettingsFields(raw.settings, state.settings, warnings, 'settings');
      } else {
        warnings.push('settings must be an object; using defaults');
      }
    }
    if (hasOwn(raw, 'runtime')) {
      if (isPlainObject(raw.runtime)) {
        applyRuntimeFields(raw.runtime, state.runtime, warnings, 'runtime');
      } else {
        warnings.push('runtime must be an object; using defaults');
      }
    }
  }

  if (state.settings.popBg === 'image' && !state.runtime.bgFile) {
    state.settings.popBg = 'auto';
    warnings.push('settings.popBg was "image" without bgFile; reset to "auto"');
  }

  return { state, warnings, migrated };
}

function preserveCorruptFile(filePath, fsMod, nowMs) {
  const base = `${filePath}.corrupt-${nowMs}`;
  const exclFlag = fsMod.constants && fsMod.constants.COPYFILE_EXCL;
  for (let attempt = 0; attempt < 1000; attempt++) {
    const candidate = attempt === 0 ? base : `${base}-${attempt}`;
    try {
      if (typeof fsMod.existsSync === 'function' && fsMod.existsSync(candidate)) {
        continue;
      }
      if (typeof exclFlag === 'number') {
        fsMod.copyFileSync(filePath, candidate, exclFlag);
      } else {
        fsMod.copyFileSync(filePath, candidate);
      }
      return candidate;
    } catch (err) {
      if (err && err.code === 'EEXIST') continue;
      throw err;
    }
  }
  throw new Error(`Unable to choose unique corrupt backup path for ${filePath}`);
}

function loadState(filePath, options = {}) {
  const fsMod = options.fs || fs;
  const nowFn = options.now || (() => Date.now());
  const nowSec = Math.floor(nowFn() / 1000);

  let rawText;
  try {
    rawText = fsMod.readFileSync(filePath, 'utf8');
  } catch (err) {
    if (err && err.code === 'ENOENT') {
      return {
        state: defaultState(),
        warnings: [],
        recoveredFromBackup: false,
        corruptBackupPath: null,
        migrated: false,
      };
    }
    throw err;
  }

  let parsed;
  let corruptReason = null;
  try {
    parsed = JSON.parse(rawText);
    if (!isPlainObject(parsed)) {
      corruptReason = 'Top-level JSON value is not a plain object';
    }
  } catch (err) {
    corruptReason = `Failed to parse state JSON: ${err.message}`;
  }

  if (!corruptReason) {
    const result = migrateAndValidate(parsed, nowSec);
    return {
      state: result.state,
      warnings: result.warnings,
      recoveredFromBackup: false,
      corruptBackupPath: null,
      migrated: result.migrated,
    };
  }

  const warnings = [corruptReason];
  let corruptBackupPath = null;
  try {
    corruptBackupPath = preserveCorruptFile(filePath, fsMod, nowFn());
    warnings.push(`Preserved corrupt state file at ${corruptBackupPath}`);
  } catch (err) {
    warnings.push(`Failed to preserve corrupt state file: ${err.message}`);
  }

  const bakPath = `${filePath}.bak`;
  try {
    const bakText = fsMod.readFileSync(bakPath, 'utf8');
    const bakParsed = JSON.parse(bakText);
    if (isPlainObject(bakParsed)) {
      const recovered = migrateAndValidate(bakParsed, nowSec);
      warnings.push(`Recovered state from backup ${bakPath}`);
      return {
        state: recovered.state,
        warnings: warnings.concat(recovered.warnings),
        recoveredFromBackup: true,
        corruptBackupPath,
        migrated: recovered.migrated,
      };
    }
    warnings.push(`Backup ${bakPath} did not contain a valid top-level object`);
  } catch (err) {
    if (err && err.code === 'ENOENT') {
      warnings.push(`No backup file found at ${bakPath}`);
    } else {
      warnings.push(`Failed to load backup ${bakPath}: ${err.message}`);
    }
  }

  return {
    state: defaultState(),
    warnings,
    recoveredFromBackup: false,
    corruptBackupPath,
    migrated: false,
  };
}

function saveStateAtomic(filePath, state, options = {}) {
  const fsMod = options.fs || fs;
  const dir = path.dirname(filePath);
  const tmpPath = `${filePath}.tmp`;
  const bakPath = `${filePath}.bak`;
  const serialized = JSON.stringify(state, null, 2);

  fsMod.mkdirSync(dir, { recursive: true });

  let fd = null;
  try {
    fd = fsMod.openSync(tmpPath, 'w', 0o600);
    fsMod.writeFileSync(fd, serialized, 'utf8');
    fsMod.fsyncSync(fd);
    fsMod.closeSync(fd);
    fd = null;

    if (fsMod.existsSync(filePath)) {
      let existingValid = false;
      try {
        const existingText = fsMod.readFileSync(filePath, 'utf8');
        existingValid = isPlainObject(JSON.parse(existingText));
      } catch (_err) {
        existingValid = false;
      }
      if (existingValid) {
        fsMod.copyFileSync(filePath, bakPath);
      }
    }

    fsMod.renameSync(tmpPath, filePath);
  } catch (err) {
    if (fd !== null) {
      try {
        fsMod.closeSync(fd);
      } catch (_closeErr) {}
    }
    try {
      if (fsMod.existsSync(tmpPath)) fsMod.unlinkSync(tmpPath);
    } catch (_unlinkErr) {}
    throw err;
  }
}

function snapshotLists(state) {
  return {
    items: state.items.map(cloneItem),
    archive: state.archive.map(cloneArchived),
  };
}

function nextOrder(items) {
  let max = -1;
  for (const it of items) {
    if (Number.isInteger(it.order) && it.order > max) max = it.order;
  }
  return max + 1;
}

function addTask(state, input, nowSec = Math.floor(Date.now() / 1000)) {
  if (!isPlainObject(input)) {
    return { ok: false, item: null, state, error: 'Task input must be an object' };
  }
  if (typeof input.text !== 'string') {
    return { ok: false, item: null, state, error: 'Task text must be a string' };
  }
  const text = input.text.trim().slice(0, MAX_TEXT_LEN);
  if (!text) {
    return { ok: false, item: null, state, error: 'Task text cannot be empty' };
  }
  if (state.items.length >= MAX_ITEMS) {
    return { ok: false, item: null, state, error: `Maximum task limit (${MAX_ITEMS}) reached` };
  }
  const rawDue = hasOwn(input, 'due') ? input.due : null;
  let due = null;
  if (rawDue !== null && rawDue !== undefined && rawDue !== '') {
    if (!isValidDateKey(rawDue)) {
      return { ok: false, item: null, state, error: 'Invalid due date (expected YYYY-MM-DD)' };
    }
    due = rawDue;
  }
  const rawPriority = hasOwn(input, 'priority') && input.priority !== undefined ? input.priority : 'normal';
  if (!ALLOWED_PRIORITIES.includes(rawPriority)) {
    return { ok: false, item: null, state, error: 'Invalid priority' };
  }

  const item = {
    id: crypto.randomUUID(),
    text,
    done: false,
    created: nowSec,
    completedAt: null,
    due,
    priority: rawPriority,
    order: nextOrder(state.items),
  };
  state.items.push(item);
  return { ok: true, item, state };
}

function updateTask(state, id, patch, nowSec = Math.floor(Date.now() / 1000)) {
  const item = state.items.find((it) => it.id === id);
  if (!item) {
    return { ok: false, item: null, error: 'Task not found' };
  }
  if (!isPlainObject(patch)) {
    return { ok: false, item: null, error: 'Patch must be an object' };
  }

  let nextText = item.text;
  if (hasOwn(patch, 'text')) {
    if (typeof patch.text !== 'string') {
      return { ok: false, item: null, error: 'Task text must be a string' };
    }
    const trimmed = patch.text.trim().slice(0, MAX_TEXT_LEN);
    if (!trimmed) {
      return { ok: false, item: null, error: 'Task text cannot be empty' };
    }
    nextText = trimmed;
  }

  let nextDue = item.due;
  if (hasOwn(patch, 'due')) {
    if (patch.due === null || patch.due === '') {
      nextDue = null;
    } else if (isValidDateKey(patch.due)) {
      nextDue = patch.due;
    } else {
      return { ok: false, item: null, error: 'Invalid due date (expected YYYY-MM-DD)' };
    }
  }

  let nextPriority = item.priority;
  if (hasOwn(patch, 'priority')) {
    if (!ALLOWED_PRIORITIES.includes(patch.priority)) {
      return { ok: false, item: null, error: 'Invalid priority' };
    }
    nextPriority = patch.priority;
  }

  let nextDone = item.done;
  let nextCompletedAt = item.completedAt;
  if (hasOwn(patch, 'done')) {
    if (typeof patch.done !== 'boolean') {
      return { ok: false, item: null, error: 'done must be a boolean' };
    }
    nextDone = patch.done;
    if (nextDone && !item.done) nextCompletedAt = nowSec;
    else if (!nextDone) nextCompletedAt = null;
  }

  item.text = nextText;
  item.due = nextDue;
  item.priority = nextPriority;
  item.done = nextDone;
  item.completedAt = nextCompletedAt;
  return { ok: true, item };
}

function toggleTask(state, id, nowSec = Math.floor(Date.now() / 1000)) {
  const item = state.items.find((it) => it.id === id);
  if (!item) {
    return { ok: false, item: null, done: false };
  }
  item.done = !item.done;
  item.completedAt = item.done ? nowSec : null;
  return { ok: true, item, done: item.done };
}

function removeTask(state, id, undo) {
  const idx = state.items.findIndex((it) => it.id === id);
  if (idx === -1) {
    return { ok: false, removed: null };
  }
  if (undo && typeof undo.push === 'function') {
    undo.push('delete', snapshotLists(state));
  }
  const [removed] = state.items.splice(idx, 1);
  return { ok: true, removed };
}

function reorderTasks(state, orderedIds) {
  if (!Array.isArray(orderedIds)) {
    return { ok: false, changed: false };
  }
  const byId = new Map(state.items.map((it) => [it.id, it]));
  const picked = new Set();
  const nextList = [];

  for (const id of orderedIds) {
    if (typeof id !== 'string' || picked.has(id)) continue;
    const item = byId.get(id);
    if (item) {
      picked.add(id);
      nextList.push(item);
    }
  }

  const remaining = state.items.filter((it) => !picked.has(it.id)).sort((a, b) => a.order - b.order);
  nextList.push(...remaining);

  let changed = false;
  for (let i = 0; i < nextList.length; i++) {
    if (state.items[i] !== nextList[i] || nextList[i].order !== i) {
      changed = true;
    }
    nextList[i].order = i;
  }
  state.items = nextList;
  return { ok: true, changed };
}

function archiveFinished(state, nowSec = Math.floor(Date.now() / 1000), undo) {
  const doneItems = state.items.filter((it) => it.done);
  if (doneItems.length === 0) {
    return { count: 0, archived: [] };
  }
  if (undo && typeof undo.push === 'function') {
    undo.push('archive', snapshotLists(state));
  }
  const openItems = state.items.filter((it) => !it.done);
  const existingIds = new Set(state.archive.map((a) => a.id));
  const newlyArchived = [];

  for (const it of doneItems) {
    const entry = {
      id: it.id,
      text: it.text,
      created: it.created,
      completedAt: isFiniteNonNeg(it.completedAt) ? it.completedAt : nowSec,
      due: it.due,
      priority: it.priority,
    };
    newlyArchived.push(entry);
    if (!existingIds.has(entry.id)) {
      existingIds.add(entry.id);
      state.archive.push(entry);
    }
  }
  if (state.archive.length > MAX_ARCHIVE) {
    state.archive.sort((a, b) => a.completedAt - b.completedAt);
    state.archive = state.archive.slice(state.archive.length - MAX_ARCHIVE);
  }
  state.items = openItems;
  return { count: newlyArchived.length, archived: newlyArchived };
}

function restoreArchived(state, id, nowSec = Math.floor(Date.now() / 1000)) {
  const idx = state.archive.findIndex((a) => a.id === id);
  if (idx === -1) {
    return { ok: false, item: null, error: 'Archived item not found' };
  }
  if (state.items.length >= MAX_ITEMS) {
    return { ok: false, item: null, error: `Maximum task limit (${MAX_ITEMS}) reached` };
  }
  const [entry] = state.archive.splice(idx, 1);
  const idTaken = state.items.some((it) => it.id === entry.id);
  const item = {
    id: idTaken ? crypto.randomUUID() : entry.id,
    text: entry.text,
    done: false,
    created: isFiniteNonNeg(entry.created) ? entry.created : nowSec,
    completedAt: null,
    due: entry.due,
    priority: entry.priority,
    order: nextOrder(state.items),
  };
  state.items.push(item);
  return { ok: true, item };
}

function deleteArchived(state, id) {
  const idx = state.archive.findIndex((a) => a.id === id);
  if (idx === -1) {
    return { ok: false, removed: null };
  }
  const [removed] = state.archive.splice(idx, 1);
  return { ok: true, removed };
}

function clearArchive(state, undo) {
  const count = state.archive.length;
  if (count > 0 && undo && typeof undo.push === 'function') {
    undo.push('clear-archive', snapshotLists(state));
  }
  state.archive = [];
  return { count };
}

function createUndoManager(limit = MAX_UNDO) {
  const maxEntries = Number.isInteger(limit) && limit > 0 ? limit : MAX_UNDO;
  const stack = [];

  return {
    push(label, snapshot) {
      if (!isPlainObject(snapshot) || !Array.isArray(snapshot.items) || !Array.isArray(snapshot.archive)) {
        throw new TypeError('Undo snapshot must contain items and archive arrays');
      }
      stack.push({
        label: String(label || 'change'),
        snapshot: {
          items: snapshot.items.map(cloneItem),
          archive: snapshot.archive.map(cloneArchived),
        },
      });
      while (stack.length > maxEntries) {
        stack.shift();
      }
    },
    undo(state) {
      if (stack.length === 0) {
        return { ok: false, label: null, state };
      }
      const entry = stack.pop();
      state.items = entry.snapshot.items.map(cloneItem);
      state.archive = entry.snapshot.archive.map(cloneArchived);
      return { ok: true, label: entry.label, state };
    },
    canUndo() {
      return stack.length > 0;
    },
    peek() {
      return stack.length > 0 ? stack[stack.length - 1].label : null;
    },
    clear() {
      stack.length = 0;
    },
    get size() {
      return stack.length;
    },
  };
}

function setSetting(state, key, value) {
  if (typeof key !== 'string' || DANGEROUS_KEYS.includes(key)) {
    return { ok: false, changed: false, error: 'Disallowed setting key' };
  }
  const s = state.settings;
  let changed;

  switch (key) {
    case 'every':
      if (typeof value !== 'number' || !ALLOWED_EVERY.includes(value)) {
        return { ok: false, changed: false, error: 'Invalid reminder interval' };
      }
      changed = s.every !== value;
      s.every = value;
      return { ok: true, changed };

    case 'popOn':
    case 'dailyCheckIn':
    case 'openAtLogin':
    case 'pauseInFullscreen':
    case 'soundEnabled':
      if (typeof value !== 'boolean') {
        return { ok: false, changed: false, error: `${key} must be a boolean` };
      }
      changed = s[key] !== value;
      s[key] = value;
      return { ok: true, changed };

    case 'snoozeUntil':
      if (!isFiniteNonNeg(value)) {
        return { ok: false, changed: false, error: 'snoozeUntil must be a finite number >= 0' };
      }
      changed = s.snoozeUntil !== value;
      s.snoozeUntil = value;
      return { ok: true, changed };

    case 'theme':
      if (!ALLOWED_THEMES.includes(value)) {
        return { ok: false, changed: false, error: 'Invalid theme' };
      }
      changed = s.theme !== value;
      s.theme = value;
      return { ok: true, changed };

    case 'popBg':
      if (!ALLOWED_POP_BG.includes(value)) {
        return { ok: false, changed: false, error: 'Invalid popBg' };
      }
      if (value === 'image' && !(state.runtime && state.runtime.bgFile)) {
        return { ok: false, changed: false, error: 'No background image configured' };
      }
      changed = s.popBg !== value;
      s.popBg = value;
      return { ok: true, changed };

    case 'coat':
      if (typeof value !== 'string' || !VALID_COAT_IDS.includes(value)) {
        return { ok: false, changed: false, error: 'Invalid coat id' };
      }
      changed = s.coat !== value;
      s.coat = value;
      return { ok: true, changed };

    case 'customFur':
    case 'customChest':
      if (typeof value !== 'string' || !HEX6_LOWER_RE.test(value)) {
        return { ok: false, changed: false, error: `${key} must be 6-char lowercase hex` };
      }
      changed = s[key] !== value;
      s[key] = value;
      return { ok: true, changed };

    case 'quietHours': {
      if (!isPlainObject(value)) {
        return { ok: false, changed: false, error: 'quietHours must be an object' };
      }
      if (typeof value.enabled !== 'boolean' || !isValidTimeHHMM(value.start) || !isValidTimeHHMM(value.end)) {
        return {
          ok: false,
          changed: false,
          error: 'Invalid quietHours (expected { enabled, start: HH:MM, end: HH:MM })',
        };
      }
      changed =
        s.quietHours.enabled !== value.enabled || s.quietHours.start !== value.start || s.quietHours.end !== value.end;
      s.quietHours = { enabled: value.enabled, start: value.start, end: value.end };
      return { ok: true, changed };
    }

    case 'globalHotkey': {
      if (typeof value !== 'string') {
        return { ok: false, changed: false, error: 'globalHotkey must be a string' };
      }
      const trimmed = value.trim();
      if (!trimmed || trimmed.length > 64) {
        return { ok: false, changed: false, error: 'globalHotkey must be 1..64 characters' };
      }
      changed = s.globalHotkey !== trimmed;
      s.globalHotkey = trimmed;
      return { ok: true, changed };
    }

    case 'updateRepo':
      if (typeof value !== 'string' || value.length > 128 || (value !== '' && !REPO_SLUG_RE.test(value))) {
        return { ok: false, changed: false, error: 'Invalid updateRepo slug' };
      }
      changed = s.updateRepo !== value;
      s.updateRepo = value;
      return { ok: true, changed };

    default:
      return { ok: false, changed: false, error: `Unknown setting key: ${key}` };
  }
}

function exportBackup(state, nowIso = new Date().toISOString()) {
  return {
    format: BACKUP_FORMAT,
    schemaVersion: SCHEMA_VERSION,
    exportedAt: nowIso,
    items: state.items.map(cloneItem),
    archive: state.archive.map(cloneArchived),
    settings: cloneSettings(state.settings),
  };
}

function importBackup(state, payload, mode = 'merge', nowSec = Math.floor(Date.now() / 1000)) {
  if (mode !== 'merge' && mode !== 'replace') {
    return { ok: false, state, added: 0, replaced: 0, warnings: [], error: 'mode must be "merge" or "replace"' };
  }
  if (!isPlainObject(payload)) {
    return { ok: false, state, added: 0, replaced: 0, warnings: [], error: 'Backup payload must be a plain object' };
  }
  if (hasOwn(payload, 'format') && payload.format !== BACKUP_FORMAT) {
    return { ok: false, state, added: 0, replaced: 0, warnings: [], error: 'Invalid backup format identifier' };
  }
  if (!hasOwn(payload, 'items') || !Array.isArray(payload.items)) {
    return { ok: false, state, added: 0, replaced: 0, warnings: [], error: 'Backup items must be an array' };
  }
  if (hasOwn(payload, 'archive') && !Array.isArray(payload.archive)) {
    return { ok: false, state, added: 0, replaced: 0, warnings: [], error: 'Backup archive must be an array' };
  }

  const warnings = [];
  warnDangerousKeys(payload, 'backup', warnings);
  const incomingItems = sanitizeItems(payload.items, warnings, nowSec);
  const incomingArchive = hasOwn(payload, 'archive') ? sanitizeArchive(payload.archive, warnings, nowSec) : [];

  let added = 0;
  let replaced = 0;

  if (mode === 'replace') {
    state.items = incomingItems.map(cloneItem);
    state.archive = incomingArchive.map(cloneArchived);
    if (hasOwn(payload, 'settings')) {
      if (isPlainObject(payload.settings)) {
        const rawSettings = { ...payload.settings };
        if (hasOwn(rawSettings, 'snoozeUntil') && isFiniteNonNeg(rawSettings.snoozeUntil)) {
          if (rawSettings.snoozeUntil > 0 && rawSettings.snoozeUntil < 1e11) {
            rawSettings.snoozeUntil = Math.round(rawSettings.snoozeUntil * 1000);
            warnings.push('Normalized backup.settings.snoozeUntil from Unix seconds to milliseconds');
          }
        }
        if (hasOwn(rawSettings, 'globalHotkey') && typeof rawSettings.globalHotkey === 'string') {
          const normalized = rawSettings.globalHotkey.replace(/\bCommand\+/gi, 'CommandOrControl+');
          if (normalized !== rawSettings.globalHotkey) {
            rawSettings.globalHotkey = normalized;
            warnings.push('Normalized backup.settings.globalHotkey Command+ to CommandOrControl+');
          }
        }
        const nextSettings = defaultSettings();
        applySettingsFields(rawSettings, nextSettings, warnings, 'backup.settings');
        if (nextSettings.popBg === 'image' && !(state.runtime && state.runtime.bgFile)) {
          nextSettings.popBg = 'auto';
          warnings.push('Backup popBg was "image" without local bgFile; reset to "auto"');
        }
        state.settings = nextSettings;
      } else {
        warnings.push('backup.settings must be an object; kept existing settings');
      }
    }
    replaced = state.items.length;
  } else {
    const existingItemIds = new Set(state.items.map((it) => it.id));
    let ord = nextOrder(state.items);
    for (const it of incomingItems) {
      if (existingItemIds.has(it.id)) continue;
      if (state.items.length >= MAX_ITEMS) {
        warnings.push(`Stopped merging items at maximum limit (${MAX_ITEMS})`);
        break;
      }
      existingItemIds.add(it.id);
      const copy = cloneItem(it);
      copy.order = ord++;
      state.items.push(copy);
      added++;
    }

    const existingArchiveIds = new Set(state.archive.map((a) => a.id));
    for (const entry of incomingArchive) {
      if (existingArchiveIds.has(entry.id)) continue;
      existingArchiveIds.add(entry.id);
      state.archive.push(cloneArchived(entry));
    }
    if (state.archive.length > MAX_ARCHIVE) {
      state.archive.sort((a, b) => a.completedAt - b.completedAt);
      state.archive = state.archive.slice(state.archive.length - MAX_ARCHIVE);
      warnings.push(`Trimmed merged archive to most recent ${MAX_ARCHIVE} entries`);
    }
  }

  return { ok: true, state, added, replaced, warnings };
}

function sortForCard(items) {
  return [...items].sort((a, b) => {
    if (a.done !== b.done) return a.done ? 1 : -1;
    if (!a.done) {
      if (a.order !== b.order) return a.order - b.order;
      return (a.created || 0) - (b.created || 0);
    }
    const ca = isFiniteNonNeg(a.completedAt) ? a.completedAt : -1;
    const cb = isFiniteNonNeg(b.completedAt) ? b.completedAt : -1;
    if (ca !== cb) return cb - ca;
    return a.order - b.order;
  });
}

module.exports = {
  SCHEMA_VERSION,
  ALLOWED_EVERY,
  ALLOWED_PRIORITIES,
  ALLOWED_THEMES,
  ALLOWED_POP_BG,
  MAX_TEXT_LEN,
  MAX_ITEMS,
  MAX_ARCHIVE,
  MAX_UNDO,
  defaultState,
  isValidDateKey,
  migrateAndValidate,
  loadState,
  saveStateAtomic,
  addTask,
  updateTask,
  toggleTask,
  removeTask,
  reorderTasks,
  archiveFinished,
  restoreArchived,
  deleteArchived,
  clearArchive,
  createUndoManager,
  setSetting,
  exportBackup,
  importBackup,
  sortForCard,
};
