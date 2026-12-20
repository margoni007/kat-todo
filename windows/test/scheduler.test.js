'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const path = require('node:path');

const store = require('../lib/store');
const sched = require('../lib/scheduler');

function localMs(y, m, d, hh, mm, ss = 0, ms = 0) {
  return new Date(y, m - 1, d, hh, mm, ss, ms).getTime();
}

test('dayKey rolls over strictly at 04:00 local time including month/year/leap boundaries', () => {
  assert.equal(sched.dayKey(localMs(2026, 12, 20, 3, 59, 59, 999)), '2026-12-19');
  assert.equal(sched.dayKey(localMs(2026, 12, 20, 4, 0, 0, 0)), '2026-12-20');
  assert.equal(sched.dayKey(localMs(2026, 1, 1, 3, 59, 0)), '2025-12-31');
  assert.equal(sched.dayKey(localMs(2024, 3, 1, 3, 59, 0)), '2024-02-29');
  assert.equal(sched.dayKey(localMs(2026, 3, 1, 3, 59, 0)), '2026-02-28');
});

test('dayKey stays anchored at 04:00 local across America/New_York DST spring-forward and fall-back', () => {
  const schedPath = path.resolve(__dirname, '../lib/scheduler.js');
  const script = `
    const { dayKey } = require(${JSON.stringify(schedPath)});
    const out = {
      springBefore: dayKey(new Date('2026-03-08T07:59:00Z').getTime()), // 03:59 EDT
      springAt:     dayKey(new Date('2026-03-08T08:00:00Z').getTime()), // 04:00 EDT
      fallBefore:   dayKey(new Date('2026-11-01T08:59:00Z').getTime()), // 03:59 EST
      fallAt:       dayKey(new Date('2026-11-01T09:00:00Z').getTime()), // 04:00 EST
    };
    console.log(JSON.stringify(out));
  `;
  const stdout = execFileSync(process.execPath, ['-e', script], {
    env: { ...process.env, TZ: 'America/New_York' },
    encoding: 'utf8',
  });
  const out = JSON.parse(stdout);
  assert.deepEqual(out, {
    springBefore: '2026-03-07',
    springAt: '2026-03-08',
    fallBefore: '2026-10-31',
    fallAt: '2026-11-01',
  });
});

test('isInQuietHours handles disabled, same-day, overnight, and equal start==end', () => {
  const overnight = { enabled: true, start: '22:00', end: '08:00' };
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 10, 21, 59), overnight), false);
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 10, 22, 0), overnight), true);
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 10, 23, 30), overnight), true);
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 11, 7, 59), overnight), true);
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 11, 8, 0), overnight), false);

  const sameDay = { enabled: true, start: '09:00', end: '17:00' };
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 10, 8, 59), sameDay), false);
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 10, 9, 0), sameDay), true);
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 10, 16, 59), sameDay), true);
  assert.equal(sched.isInQuietHours(localMs(2026, 6, 10, 17, 0), sameDay), false);

  assert.equal(
    sched.isInQuietHours(localMs(2026, 6, 10, 23, 30), { enabled: false, start: '22:00', end: '08:00' }),
    false
  );
  assert.equal(
    sched.isInQuietHours(localMs(2026, 6, 10, 10, 0), { enabled: true, start: '10:00', end: '10:00' }),
    false
  );
});

test('computeSnoozeUntil, isSnoozed, and minutesToNext work properly', () => {
  const afternoon = localMs(2026, 6, 10, 14, 0);
  assert.equal(sched.computeSnoozeUntil(afternoon, '15m'), afternoon + 15 * 60 * 1000);
  assert.equal(sched.computeSnoozeUntil(afternoon, '1h'), afternoon + 60 * 60 * 1000);
  assert.equal(sched.computeSnoozeUntil(afternoon, 'tomorrow'), localMs(2026, 6, 11, 9, 0));

  // Before 09:00 by <= 1h jumps to tomorrow 09:00; > 1h uses today 09:00
  const justBeforeNine = localMs(2026, 6, 10, 8, 30);
  assert.equal(sched.computeSnoozeUntil(justBeforeNine, 'tomorrow'), localMs(2026, 6, 11, 9, 0));
  const earlyMorning = localMs(2026, 6, 10, 2, 0);
  assert.equal(sched.computeSnoozeUntil(earlyMorning, 'tomorrow'), localMs(2026, 6, 10, 9, 0));

  assert.throws(() => sched.computeSnoozeUntil(afternoon, 'week'), /Unknown snooze preset/);

  const until = afternoon + 15 * 60 * 1000;
  assert.equal(sched.isSnoozed(afternoon, until), true);
  assert.equal(sched.isSnoozed(until, until), false);
  assert.equal(sched.isSnoozed(afternoon, 0), false);

  const aligned = 3600 * 1000 * 1000;
  assert.equal(sched.minutesToNext(aligned + 30 * 60 * 1000, 3600, 0), 30);
  assert.equal(sched.minutesToNext(aligned + 30 * 60 * 1000, 3600, aligned + 90 * 60 * 1000), 60);
  assert.equal(sched.minutesToNext(aligned + 3599 * 1000, 3600, 0), 1);
});

test('stepTick clamps sleep delta to <=15s and skips idle users', () => {
  const s = store.defaultState();
  const t0 = localMs(2026, 6, 10, 10, 0);
  s.runtime.activeDay = sched.dayKey(t0);
  s.runtime.lastSlot = sched.slot(t0, s.settings.every);

  // 2-hour sleep jump credits at most 15s
  const tSleep = t0 + 2 * 3600 * 1000;
  const r1 = sched.stepTick({ state: s, nowMs: tSleep, lastTickMs: t0, idleSec: 0, busy: true });
  assert.equal(s.runtime.activeSeconds, 15);
  assert.equal(r1.dirty, true);

  // Idle >= 300s credits 0s
  const r2 = sched.stepTick({ state: s, nowMs: tSleep + 15000, lastTickMs: tSleep, idleSec: 300, busy: true });
  assert.equal(s.runtime.activeSeconds, 15);
  assert.equal(r2.dirty, false);
});

test('stepTick clears expired snooze and respects every-change reset', () => {
  const s = store.defaultState();
  const t0 = localMs(2026, 6, 10, 10, 5);
  s.runtime.activeDay = sched.dayKey(t0);
  s.settings.snoozeUntil = t0 + 60 * 1000;

  // Init slot while snoozed
  const rInit = sched.stepTick({ state: s, nowMs: t0, lastTickMs: null, idleSec: 0 });
  assert.equal(rInit.action, 'none');
  assert.equal(s.runtime.lastSlot, sched.slot(t0, 3600));

  // Advance to next hour, snooze expired -> clears snooze and pops
  const tNext = t0 + 3600 * 1000;
  const rPop = sched.stepTick({ state: s, nowMs: tNext, lastTickMs: tNext - 15000, idleSec: 0 });
  assert.equal(s.settings.snoozeUntil, 0);
  assert.equal(rPop.action, 'pop');
  assert.equal(rPop.dirty, true);

  // Changing `every` resets lastSlot so it does not immediately pop
  s.settings.every = 900;
  sched.onEveryChanged(s, tNext);
  const rAfter = sched.stepTick({ state: s, nowMs: tNext + 1000, lastTickMs: tNext, idleSec: 0 });
  assert.equal(rAfter.action, 'none');
  assert.equal(rAfter.reason, 'same-slot');
});

test('stepTick delays pop during fullscreen and delivers right after exit', () => {
  const s = store.defaultState();
  const t0 = localMs(2026, 6, 10, 10, 0);
  s.runtime.activeDay = sched.dayKey(t0);
  s.runtime.lastSlot = sched.slot(t0, s.settings.every);
  const tNext = t0 + 3600 * 1000;

  // In fullscreen: suppressed, lastSlot NOT advanced
  const rFull = sched.stepTick({ state: s, nowMs: tNext, lastTickMs: tNext - 15000, idleSec: 0, isFullscreen: true });
  assert.equal(rFull.action, 'none');
  assert.equal(rFull.reason, 'fullscreen');
  assert.equal(s.runtime.lastSlot, sched.slot(t0, s.settings.every));

  // Exit fullscreen: pops immediately on next tick and advances lastSlot
  const rExit = sched.stepTick({ state: s, nowMs: tNext + 15000, lastTickMs: tNext, idleSec: 0, isFullscreen: false });
  assert.equal(rExit.action, 'pop');
  assert.equal(s.runtime.lastSlot, sched.slot(tNext + 15000, s.settings.every));
});

test('stepTick does NOT mark daily check-in spent until markCheckedIn is called', () => {
  const s = store.defaultState();
  const t0 = localMs(2026, 6, 10, 11, 0);
  s.runtime.activeDay = sched.dayKey(t0);
  s.runtime.activeSeconds = 1800;
  s.runtime.lastSlot = sched.slot(t0, s.settings.every);

  const r1 = sched.stepTick({ state: s, nowMs: t0, lastTickMs: t0 - 15000, idleSec: 0 });
  assert.equal(r1.action, 'checkin');
  assert.equal(s.runtime.checkInDay, '');

  // Still not spent if called again before markCheckedIn
  const r2 = sched.stepTick({ state: s, nowMs: t0 + 15000, lastTickMs: t0, idleSec: 0 });
  assert.equal(r2.action, 'checkin');
  assert.equal(s.runtime.checkInDay, '');

  // After markCheckedIn, does not fire again today
  sched.markCheckedIn(s, t0 + 15000);
  assert.equal(s.runtime.checkInDay, sched.dayKey(t0));
  const r3 = sched.stepTick({ state: s, nowMs: t0 + 30000, lastTickMs: t0 + 15000, idleSec: 0 });
  assert.equal(r3.action, 'none');
});
