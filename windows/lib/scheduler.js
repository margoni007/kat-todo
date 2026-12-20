'use strict';

/**
 * KAT-TODO scheduling logic (pure, clock-injectable).
 *
 * Exports:
 *   dayKey(nowMs)
 *   isInQuietHours(nowMs, quietHours)
 *   slot(nowMs, everySec)
 *   minutesToNext(nowMs, everySec, snoozeUntilMs?)
 *   isSnoozed(nowMs, snoozeUntilMs)
 *   computeSnoozeUntil(nowMs, preset)
 *   stepTick({ state, nowMs, lastTickMs, idleSec, lookingAtApp, busy, isFullscreen })
 *   markCheckedIn(state, nowMs)
 *   onEveryChanged(state, nowMs)
 */

const IDLE_THRESHOLD_SEC = 300;
const MAX_DELTA_SEC = 15;
const CHECKIN_ACTIVE_SEC = 1800;
const MIN_PERIOD_SEC = 60;
const TIME_HHMM_RE = /^([01]\d|2[0-3]):([0-5]\d)$/;

/**
 * Local Gregorian YYYY-MM-DD with the day rolling over at 04:00 local time.
 * Uses calendar arithmetic instead of subtracting 4 * 3600_000 ms so DST
 * transitions (23h/25h days) never shift the 04:00 boundary.
 */
function dayKey(nowMs = Date.now()) {
  const d = new Date(nowMs);
  const effective = d.getHours() < 4 ? new Date(d.getFullYear(), d.getMonth(), d.getDate() - 1) : d;
  const y = effective.getFullYear();
  const m = String(effective.getMonth() + 1).padStart(2, '0');
  const day = String(effective.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

function isInQuietHours(nowMs, quietHours) {
  if (!quietHours || !quietHours.enabled) return false;
  const sm = TIME_HHMM_RE.exec(quietHours.start);
  const em = TIME_HHMM_RE.exec(quietHours.end);
  if (!sm || !em) return false;
  const startMin = Number(sm[1]) * 60 + Number(sm[2]);
  const endMin = Number(em[1]) * 60 + Number(em[2]);
  if (startMin === endMin) return false;

  const d = new Date(nowMs);
  const curMin = d.getHours() * 60 + d.getMinutes();
  if (startMin < endMin) {
    return curMin >= startMin && curMin < endMin;
  }
  return curMin >= startMin || curMin < endMin;
}

function slot(nowMs, everySec) {
  const period = Math.max(Number(everySec) || 3600, MIN_PERIOD_SEC);
  return Math.floor(nowMs / 1000 / period);
}

function minutesToNext(nowMs, everySec, snoozeUntilMs = 0) {
  const period = Math.max(Number(everySec) || 3600, MIN_PERIOD_SEC);
  const nextSlotMs = (slot(nowMs, period) + 1) * period * 1000;
  const snooze = typeof snoozeUntilMs === 'number' && Number.isFinite(snoozeUntilMs) ? snoozeUntilMs : 0;
  const targetMs = Math.max(nextSlotMs, snooze);
  return Math.max(1, Math.ceil((targetMs - nowMs) / 60000));
}

function isSnoozed(nowMs, snoozeUntilMs) {
  return (
    typeof snoozeUntilMs === 'number' && Number.isFinite(snoozeUntilMs) && snoozeUntilMs > 0 && nowMs < snoozeUntilMs
  );
}

function computeSnoozeUntil(nowMs, preset) {
  switch (preset) {
    case '15m':
      return nowMs + 15 * 60 * 1000;
    case '1h':
      return nowMs + 60 * 60 * 1000;
    case 'tomorrow': {
      const d = new Date(nowMs);
      const todayNine = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 9, 0, 0, 0);
      if (todayNine.getTime() - nowMs > 60 * 60 * 1000) {
        return todayNine.getTime();
      }
      const tomorrowNine = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1, 9, 0, 0, 0);
      return tomorrowNine.getTime();
    }
    default:
      throw new Error(`Unknown snooze preset: ${String(preset)}`);
  }
}

function stepTick({
  state,
  nowMs,
  lastTickMs = null,
  idleSec = 0,
  lookingAtApp = false,
  busy = false,
  isFullscreen = false,
}) {
  let dirty = false;
  const today = dayKey(nowMs);

  if (state.runtime.activeDay !== today) {
    state.runtime.activeDay = today;
    state.runtime.activeSeconds = 0;
    dirty = true;
  }

  const delta = lastTickMs == null ? 0 : Math.min(Math.max(0, (nowMs - lastTickMs) / 1000), MAX_DELTA_SEC);
  if (idleSec < IDLE_THRESHOLD_SEC && delta > 0) {
    state.runtime.activeSeconds += delta;
    dirty = true;
  }

  if (state.settings.snoozeUntil > 0 && nowMs >= state.settings.snoozeUntil) {
    state.settings.snoozeUntil = 0;
    dirty = true;
  }

  const snoozed = isSnoozed(nowMs, state.settings.snoozeUntil);
  const quiet = isInQuietHours(nowMs, state.settings.quietHours);
  const fullscreenBlocked = Boolean(state.settings.pauseInFullscreen && isFullscreen);
  const suppressed = Boolean(busy || lookingAtApp || snoozed || quiet || fullscreenBlocked);

  const checkedInToday = state.runtime.checkInDay === today;
  if (
    state.settings.dailyCheckIn &&
    !checkedInToday &&
    state.runtime.activeSeconds >= CHECKIN_ACTIVE_SEC &&
    !suppressed
  ) {
    return { action: 'checkin', dirty, reason: 'daily-checkin' };
  }

  const curSlot = slot(nowMs, state.settings.every);
  if (state.runtime.lastSlot === null) {
    state.runtime.lastSlot = curSlot;
    dirty = true;
    return { action: 'none', dirty, reason: 'init-slot' };
  }

  if (curSlot === state.runtime.lastSlot) {
    return { action: 'none', dirty, reason: 'same-slot' };
  }

  if (!state.settings.popOn) {
    state.runtime.lastSlot = curSlot;
    dirty = true;
    return { action: 'none', dirty, reason: 'pop-disabled' };
  }

  if (suppressed) {
    const reason = busy
      ? 'busy'
      : lookingAtApp
        ? 'looking-at-app'
        : snoozed
          ? 'snoozed'
          : quiet
            ? 'quiet-hours'
            : 'fullscreen';
    return { action: 'none', dirty, reason };
  }

  state.runtime.lastSlot = curSlot;
  dirty = true;
  return { action: 'pop', dirty, reason: 'scheduled' };
}

function markCheckedIn(state, nowMs = Date.now()) {
  state.runtime.checkInDay = dayKey(nowMs);
  state.runtime.lastSlot = slot(nowMs, state.settings.every);
}

function onEveryChanged(state, nowMs = Date.now()) {
  state.runtime.lastSlot = slot(nowMs, state.settings.every);
}

module.exports = {
  dayKey,
  isInQuietHours,
  slot,
  minutesToNext,
  isSnoozed,
  computeSnoozeUntil,
  stepTick,
  markCheckedIn,
  onEveryChanged,
};
