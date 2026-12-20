'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const store = require('../lib/store');

function makeTempDir(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kat-todo-store-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test('defaultState matches schema-v2 defaults and isolates local bgFile/bgStamp in runtime', () => {
  const s = store.defaultState();
  assert.equal(s.schemaVersion, 2);
  assert.deepEqual(s.items, []);
  assert.deepEqual(s.archive, []);
  assert.equal(s.settings.every, 3600);
  assert.equal(s.settings.popOn, true);
  assert.equal(s.settings.snoozeUntil, 0);
  assert.equal(s.settings.theme, 'system');
  assert.equal(s.settings.popBg, 'auto');
  assert.equal(s.settings.coat, 'ginger');
  assert.equal(s.settings.soundEnabled, false);
  assert.equal(s.settings.pauseInFullscreen, true);
  assert.equal(s.settings.globalHotkey, 'CommandOrControl+Shift+K');
  assert.equal(s.settings.updateRepo, 'margoni007/kat-todo');
  assert.deepEqual(s.settings.quietHours, { enabled: false, start: '22:00', end: '08:00' });
  assert.equal(s.runtime.lastSlot, null);
  assert.equal(s.runtime.bgFile, '');
  assert.equal(s.runtime.bgStamp, 0);
  assert.equal('bgFile' in s.settings, false);
  assert.equal('bgStamp' in s.settings, false);
});

test('isValidDateKey validates real calendar dates strictly', () => {
  assert.equal(store.isValidDateKey('2026-12-20'), true);
  assert.equal(store.isValidDateKey('2024-02-29'), true);
  assert.equal(store.isValidDateKey('2026-02-29'), false);
  assert.equal(store.isValidDateKey('2026-04-31'), false);
  assert.equal(store.isValidDateKey('2026-13-01'), false);
  assert.equal(store.isValidDateKey('2026-00-10'), false);
  assert.equal(store.isValidDateKey('2026-1-5'), false);
  assert.equal(store.isValidDateKey(''), false);
  assert.equal(store.isValidDateKey(null), false);
});

test('migrateAndValidate migrates v1 flat state to v2 and coerces missing fields', () => {
  const v1 = {
    items: [
      { id: 'abc', text: '  Buy milk  ', done: false },
      { id: 'def', text: 'Done task', done: true },
      { id: '', text: 'Bad no id', done: false },
      { id: 'empty', text: '   ', done: false },
      'not-an-object',
    ],
    every: 1800,
    popOn: false,
    popBg: 'image',
    bgFile: '/tmp/bg.png',
    bgStamp: 12345,
    dailyCheckIn: false,
    openAtLogin: false,
    firstRunDone: true,
    coat: 'sakura',
    customFur: 'AABBCC',
    customChest: '112233',
    checkInDay: '2026-12-19',
    activeDay: '2026-12-20',
    activeSeconds: 420,
  };

  const { state, warnings, migrated } = store.migrateAndValidate(v1, 1700000000);
  assert.equal(migrated, true);
  assert.equal(state.schemaVersion, 2);
  assert.equal(state.items.length, 2);
  assert.deepEqual(state.items[0], {
    id: 'abc',
    text: 'Buy milk',
    done: false,
    created: 1700000000,
    completedAt: null,
    due: null,
    priority: 'normal',
    order: 0,
  });
  assert.equal(state.items[1].done, true);
  assert.equal(state.items[1].completedAt, 1700000000);
  assert.equal(state.items[1].order, 1);
  assert.equal(state.settings.every, 1800);
  assert.equal(state.settings.popOn, false);
  assert.equal(state.settings.popBg, 'image');
  assert.equal(state.settings.coat, 'sakura');
  assert.equal(state.settings.customFur, 'aabbcc');
  assert.equal(state.settings.customChest, '112233');
  assert.equal(state.settings.dailyCheckIn, false);
  assert.equal(state.settings.openAtLogin, false);
  assert.equal(state.runtime.bgFile, '/tmp/bg.png');
  assert.equal(state.runtime.bgStamp, 12345);
  assert.equal(state.runtime.firstRunDone, true);
  assert.equal(state.runtime.checkInDay, '2026-12-19');
  assert.equal(state.runtime.activeDay, '2026-12-20');
  assert.equal(state.runtime.activeSeconds, 420);
  assert.equal(state.runtime.lastSlot, null);
  assert.ok(warnings.length >= 3);
});

test('migrateAndValidate rejects __proto__/constructor/prototype pollution and items:null', () => {
  const raw = JSON.parse(
    '{"schemaVersion":2,"__proto__":{"polluted":true},"constructor":{"bad":1},"prototype":{"bad":2},"items":null,"settings":{"__proto__":{"x":1},"every":7200},"extraUnknown":"drop"}'
  );
  const { state, warnings, migrated } = store.migrateAndValidate(raw);
  assert.equal(migrated, false);
  assert.equal({}.polluted, undefined);
  assert.equal({}.x, undefined);
  assert.equal(Object.prototype.hasOwnProperty.call(state, 'extraUnknown'), false);
  assert.equal(Object.prototype.hasOwnProperty.call(state, '__proto__'), false);
  assert.deepEqual(state.items, []);
  assert.equal(state.settings.every, 7200);
  assert.ok(warnings.some((w) => w.includes('__proto__')));
  assert.ok(warnings.some((w) => w.includes('items must be an array')));
});

test('loadState handles missing file cleanly', (t) => {
  const dir = makeTempDir(t);
  const file = path.join(dir, 'missing.json');
  const res = store.loadState(file);
  assert.equal(res.recoveredFromBackup, false);
  assert.equal(res.corruptBackupPath, null);
  assert.equal(res.migrated, false);
  assert.deepEqual(res.warnings, []);
  assert.deepEqual(res.state, store.defaultState());
});

test('loadState preserves corrupt JSON without overwriting prior corrupt backup and restores .bak', (t) => {
  const dir = makeTempDir(t);
  const file = path.join(dir, 'kattodo.json');
  const bakFile = `${file}.bak`;
  const good = store.defaultState();
  store.addTask(good, { text: 'Saved task', priority: 'high' }, 100);
  fs.writeFileSync(bakFile, JSON.stringify(good), 'utf8');
  fs.writeFileSync(file, '{ not valid json', 'utf8');

  const fixedNow = 1700001111000;
  const first = store.loadState(file, { now: () => fixedNow });
  assert.equal(first.recoveredFromBackup, true);
  assert.equal(first.corruptBackupPath, `${file}.corrupt-${fixedNow}`);
  assert.equal(fs.readFileSync(first.corruptBackupPath, 'utf8'), '{ not valid json');
  assert.equal(first.state.items.length, 1);
  assert.equal(first.state.items[0].text, 'Saved task');

  // Second corrupt load at same timestamp must NOT overwrite the first corrupt backup
  fs.writeFileSync(file, '{ second corrupt', 'utf8');
  const second = store.loadState(file, { now: () => fixedNow });
  assert.equal(second.recoveredFromBackup, true);
  assert.equal(second.corruptBackupPath, `${file}.corrupt-${fixedNow}-1`);
  assert.equal(fs.readFileSync(`${file}.corrupt-${fixedNow}`, 'utf8'), '{ not valid json');
  assert.equal(fs.readFileSync(second.corruptBackupPath, 'utf8'), '{ second corrupt');
});

test('loadState treats non-object top-level JSON (null, array) as corrupt', (t) => {
  const dir = makeTempDir(t);
  const file = path.join(dir, 'kattodo.json');
  fs.writeFileSync(file, 'null', 'utf8');
  const res = store.loadState(file, { now: () => 5000 });
  assert.equal(res.recoveredFromBackup, false);
  assert.equal(res.corruptBackupPath, `${file}.corrupt-5000`);
  assert.equal(fs.readFileSync(res.corruptBackupPath, 'utf8'), 'null');
  assert.deepEqual(res.state, store.defaultState());
});

test('saveStateAtomic writes cleanly, leaves no .tmp, rotates .bak only from valid JSON, and cleans .tmp on failure', (t) => {
  const dir = makeTempDir(t);
  const file = path.join(dir, 'kattodo.json');

  const s1 = store.defaultState();
  store.addTask(s1, { text: 'First' }, 10);
  store.saveStateAtomic(file, s1);
  assert.equal(fs.existsSync(`${file}.tmp`), false);
  assert.equal(fs.existsSync(`${file}.bak`), false);
  assert.equal(JSON.parse(fs.readFileSync(file, 'utf8')).items[0].text, 'First');

  const s2 = store.defaultState();
  store.addTask(s2, { text: 'Second' }, 20);
  store.saveStateAtomic(file, s2);
  assert.equal(fs.existsSync(`${file}.tmp`), false);
  assert.equal(fs.existsSync(`${file}.bak`), true);
  assert.equal(JSON.parse(fs.readFileSync(`${file}.bak`, 'utf8')).items[0].text, 'First');
  assert.equal(JSON.parse(fs.readFileSync(file, 'utf8')).items[0].text, 'Second');

  // If current target is corrupt, saving valid state must NOT clobber the good .bak
  fs.writeFileSync(file, 'corrupt!!!', 'utf8');
  const s3 = store.defaultState();
  store.addTask(s3, { text: 'Third' }, 30);
  store.saveStateAtomic(file, s3);
  assert.equal(JSON.parse(fs.readFileSync(`${file}.bak`, 'utf8')).items[0].text, 'First');
  assert.equal(JSON.parse(fs.readFileSync(file, 'utf8')).items[0].text, 'Third');

  // Simulated rename failure must clean up .tmp
  const failingFs = {
    mkdirSync: (...a) => fs.mkdirSync(...a),
    openSync: (...a) => fs.openSync(...a),
    writeFileSync: (...a) => fs.writeFileSync(...a),
    fsyncSync: (...a) => fs.fsyncSync(...a),
    closeSync: (...a) => fs.closeSync(...a),
    existsSync: (...a) => fs.existsSync(...a),
    readFileSync: (...a) => fs.readFileSync(...a),
    copyFileSync: (...a) => fs.copyFileSync(...a),
    unlinkSync: (...a) => fs.unlinkSync(...a),
    renameSync: () => {
      throw new Error('disk full');
    },
  };
  assert.throws(() => store.saveStateAtomic(file, s3, { fs: failingFs }), /disk full/);
  assert.equal(fs.existsSync(`${file}.tmp`), false);
});

test('addTask enforces 300-char clamp, 500-item cap, due validation, and order increments', () => {
  const s = store.defaultState();
  const longText = 'a'.repeat(450);
  const first = store.addTask(s, { text: `  ${longText}  `, due: '2026-12-31', priority: 'high' }, 100);
  assert.equal(first.ok, true);
  assert.equal(first.item.text.length, 300);
  assert.equal(first.item.order, 0);
  assert.equal(first.item.due, '2026-12-31');
  assert.equal(first.item.priority, 'high');

  const badDue = store.addTask(s, { text: 'Bad date', due: '2026-02-30' });
  assert.equal(badDue.ok, false);

  for (let i = 1; i < store.MAX_ITEMS; i++) {
    const r = store.addTask(s, { text: `Task ${i}` }, 100 + i);
    assert.equal(r.ok, true);
  }
  assert.equal(s.items.length, 500);
  const overflow = store.addTask(s, { text: 'Task 501' });
  assert.equal(overflow.ok, false);
  assert.equal(s.items.length, 500);
});

test('updateTask, toggleTask, reorderTasks, archiveFinished, restoreArchived, undo stack', () => {
  const s = store.defaultState();
  const undo = store.createUndoManager(20);
  const a = store.addTask(s, { text: 'Alpha', priority: 'none' }, 10).item;
  const b = store.addTask(s, { text: 'Beta', priority: 'normal' }, 20).item;
  const c = store.addTask(s, { text: 'Gamma', priority: 'high' }, 30).item;

  assert.equal(store.reorderTasks(s, [c.id, a.id, b.id]).changed, true);
  assert.deepEqual(
    s.items.map((it) => it.id),
    [c.id, a.id, b.id]
  );
  assert.deepEqual(
    s.items.map((it) => it.order),
    [0, 1, 2]
  );

  const upd = store.updateTask(s, a.id, { text: 'Alpha Updated', due: '2026-12-25', priority: 'high' });
  assert.equal(upd.ok, true);
  assert.equal(a.text, 'Alpha Updated');
  assert.equal(a.due, '2026-12-25');

  const badUpd = store.updateTask(s, a.id, { text: 'Should not apply', priority: 'urgent' });
  assert.equal(badUpd.ok, false);
  assert.equal(a.text, 'Alpha Updated');

  // Toggle and delete with undo preserving exact order & fields
  assert.equal(store.toggleTask(s, b.id, 99).done, true);
  assert.equal(b.completedAt, 99);
  const del = store.removeTask(s, a.id, undo);
  assert.equal(del.ok, true);
  assert.equal(s.items.length, 2);

  // Archive done task with undo
  const arch = store.archiveFinished(s, 150, undo);
  assert.equal(arch.count, 1);
  assert.equal(s.items.length, 1);
  assert.equal(s.archive.length, 1);

  // Undo archive restores b and empties archive
  const u1 = undo.undo(s);
  assert.equal(u1.ok, true);
  assert.equal(u1.label, 'archive');
  assert.equal(s.items.length, 2);
  assert.equal(s.archive.length, 0);

  // Undo delete restores [c, a, b] in exact order 0,1,2
  const u2 = undo.undo(s);
  assert.equal(u2.ok, true);
  assert.equal(u2.label, 'delete');
  assert.deepEqual(
    s.items.map((it) => it.id),
    [c.id, a.id, b.id]
  );
  assert.deepEqual(
    s.items.map((it) => it.order),
    [0, 1, 2]
  );
  assert.equal(s.items[1].text, 'Alpha Updated');

  // Archive again, then restore, then deleteArchived, then clearArchive
  store.archiveFinished(s, 200, undo);
  assert.equal(store.restoreArchived(s, b.id, 210).ok, true);
  assert.equal(s.archive.length, 0);
  const restored = s.items.find((it) => it.id === b.id);
  assert.equal(restored.done, false);
  assert.equal(restored.completedAt, null);

  store.toggleTask(s, restored.id, 220);
  store.archiveFinished(s, 230, undo);
  assert.equal(store.deleteArchived(s, 'nope').ok, false);
  assert.equal(store.clearArchive(s, undo).count, 1);
  assert.equal(s.archive.length, 0);
  assert.equal(undo.undo(s).label, 'clear-archive');
  assert.equal(s.archive.length, 1);
});

test('archiveFinished caps archive at 500 dropping oldest entries', () => {
  const s = store.defaultState();
  for (let i = 0; i < 500; i++) {
    s.archive.push({
      id: `old-${i}`,
      text: `Old ${i}`,
      created: i,
      completedAt: i,
      due: null,
      priority: 'normal',
    });
  }
  const t1 = store.addTask(s, { text: 'New 1' }, 600).item;
  const t2 = store.addTask(s, { text: 'New 2' }, 601).item;
  store.toggleTask(s, t1.id, 610);
  store.toggleTask(s, t2.id, 611);
  const res = store.archiveFinished(s, 612);
  assert.equal(res.count, 2);
  assert.equal(s.archive.length, 500);
  assert.equal(s.archive[0].id, 'old-2');
  assert.equal(s.archive[499].id, t2.id);
});

test('setSetting enforces per-key validation strictly', () => {
  const s = store.defaultState();
  assert.equal(store.setSetting(s, 'every', 1800).ok, true);
  assert.equal(store.setSetting(s, 'every', 1800).changed, false);
  assert.equal(store.setSetting(s, 'every', 999).ok, false);
  assert.equal(store.setSetting(s, 'every', '1800').ok, false);
  assert.equal(store.setSetting(s, 'quietHours', { enabled: true, start: '23:00', end: '07:30' }).ok, true);
  assert.equal(store.setSetting(s, 'quietHours', { enabled: true, start: '25:00', end: '07:30' }).ok, false);
  assert.equal(store.setSetting(s, 'customFur', 'ff00aa').ok, true);
  assert.equal(store.setSetting(s, 'customFur', 'FF00AA').ok, false);
  assert.equal(store.setSetting(s, 'customFur', '#ff00aa').ok, false);
  assert.equal(store.setSetting(s, 'coat', 'tuxedo').ok, true);
  assert.equal(store.setSetting(s, 'coat', 'neon').ok, false);
  assert.equal(store.setSetting(s, 'popBg', 'image').ok, false);
  s.runtime.bgFile = '/tmp/pic.png';
  assert.equal(store.setSetting(s, 'popBg', 'image').ok, true);
  assert.equal(store.setSetting(s, 'snoozeUntil', -5).ok, false);
  assert.equal(store.setSetting(s, 'snoozeUntil', Infinity).ok, false);
  assert.equal(store.setSetting(s, 'globalHotkey', '').ok, false);
  assert.equal(store.setSetting(s, 'globalHotkey', 'x'.repeat(65)).ok, false);
  assert.equal(store.setSetting(s, '__proto__', {}).ok, false);
  assert.equal(store.setSetting(s, 'bgFile', '/etc/passwd').ok, false);
});

test('exportBackup omits machine-local paths and importBackup supports merge and replace', () => {
  const s = store.defaultState();
  s.runtime.bgFile = '/Users/me/secret-wallpaper.png';
  s.runtime.bgStamp = 99999;
  const t1 = store.addTask(s, { text: 'Local task' }, 10).item;
  store.setSetting(s, 'every', 1800);

  const backup = store.exportBackup(s, '2026-12-20T10:00:00.000Z');
  assert.equal(backup.format, 'kat-todo-backup');
  assert.equal(backup.schemaVersion, 2);
  assert.equal(backup.exportedAt, '2026-12-20T10:00:00.000Z');
  assert.equal('runtime' in backup, false);
  assert.equal('bgFile' in backup.settings, false);
  assert.equal('bgStamp' in backup.settings, false);

  // Merge: skips duplicate id, adds new item, preserves local settings & runtime
  const incoming = {
    format: 'kat-todo-backup',
    schemaVersion: 2,
    items: [
      {
        id: t1.id,
        text: 'Duplicate local',
        done: false,
        created: 10,
        completedAt: null,
        due: null,
        priority: 'normal',
        order: 0,
      },
      {
        id: 'remote-1',
        text: 'Remote task',
        done: false,
        created: 20,
        completedAt: null,
        due: null,
        priority: 'high',
        order: 0,
      },
    ],
    archive: [{ id: 'arch-1', text: 'Old archived', created: 5, completedAt: 6, due: null, priority: 'none' }],
    settings: { every: 7200 },
  };
  const mergeRes = store.importBackup(s, incoming, 'merge', 50);
  assert.equal(mergeRes.ok, true);
  assert.equal(mergeRes.added, 1);
  assert.equal(mergeRes.replaced, 0);
  assert.equal(s.items.length, 2);
  assert.equal(s.items[1].id, 'remote-1');
  assert.equal(s.items[1].order, 1);
  assert.equal(s.archive.length, 1);
  assert.equal(s.settings.every, 1800);
  assert.equal(s.runtime.bgFile, '/Users/me/secret-wallpaper.png');

  // Invalid items:null rejected
  assert.equal(store.importBackup(s, { format: 'kat-todo-backup', items: null }, 'merge').ok, false);

  // Replace: swaps items, archive, and settings while preserving local runtime
  const replaceRes = store.importBackup(s, incoming, 'replace', 60);
  assert.equal(replaceRes.ok, true);
  assert.equal(replaceRes.replaced, 2);
  assert.equal(s.items[0].text, 'Duplicate local');
  assert.equal(s.settings.every, 7200);
  assert.equal(s.runtime.bgFile, '/Users/me/secret-wallpaper.png');
});

test('sortForCard puts open tasks before done tasks without mutating input', () => {
  const items = [
    { id: 'd1', text: 'Done older', done: true, order: 0, created: 1, completedAt: 100 },
    { id: 'o2', text: 'Open second', done: false, order: 2, created: 2, completedAt: null },
    { id: 'd2', text: 'Done newer', done: true, order: 1, created: 3, completedAt: 200 },
    { id: 'o1', text: 'Open first', done: false, order: 1, created: 4, completedAt: null },
  ];
  const sorted = store.sortForCard(items);
  assert.deepEqual(
    sorted.map((it) => it.id),
    ['o1', 'o2', 'd2', 'd1']
  );
  assert.deepEqual(
    items.map((it) => it.id),
    ['d1', 'o2', 'd2', 'o1']
  );
});

test('importBackup keeps 500 newest archive entries when newest-first and normalizes snoozeUntil/hotkey', () => {
  const s = store.defaultState();
  // Build 505 archive entries ordered newest-first (completedAt 505 down to 1).
  const newestFirstArchive = [];
  for (let i = 505; i >= 1; i--) {
    newestFirstArchive.push({
      id: `a-${i}`,
      text: `Archived ${i}`,
      created: i - 1,
      completedAt: i,
      due: null,
      priority: 'normal',
    });
  }
  const incoming = {
    format: 'kat-todo-backup',
    schemaVersion: 2,
    items: [],
    archive: newestFirstArchive,
    settings: {
      snoozeUntil: 1700000000, // Unix seconds (< 1e11)
      globalHotkey: 'Command+Shift+K',
    },
  };
  const res = store.importBackup(s, incoming, 'replace', 1000);
  assert.equal(res.ok, true);
  assert.equal(s.archive.length, 500);
  assert.equal(s.archive[0].completedAt, 6);
  assert.equal(s.archive[499].completedAt, 505);
  assert.equal(s.settings.snoozeUntil, 1700000000000);
  assert.equal(s.settings.globalHotkey, 'CommandOrControl+Shift+K');

  // Already-ms snoozeUntil and 0 stay untouched.
  const msRes = store.importBackup(
    s,
    {
      format: 'kat-todo-backup',
      schemaVersion: 2,
      items: [],
      archive: [],
      settings: { snoozeUntil: 1700000000123, globalHotkey: 'CommandOrControl+Alt+K' },
    },
    'replace',
    1000
  );
  assert.equal(msRes.ok, true);
  assert.equal(s.settings.snoozeUntil, 1700000000123);
  assert.equal(s.settings.globalHotkey, 'CommandOrControl+Alt+K');
});
