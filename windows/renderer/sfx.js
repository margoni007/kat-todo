'use strict';

// Lightweight muted-by-default WebAudio 8-bit chirp/purr/pop synth.
// Zero external audio files. Safely no-ops if disabled or unsupported.
window.KatSfx = (() => {
  let enabled = false;
  let ctx = null;

  function ensureContext() {
    if (ctx) return ctx;
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    if (!AudioCtx) return null;
    try {
      ctx = new AudioCtx();
    } catch (_err) {
      return null;
    }
    return ctx;
  }

  function tone(audioCtx, type, startFreq, endFreq, startOffset, duration, gainPeak) {
    const t0 = audioCtx.currentTime + startOffset;
    const t1 = t0 + duration;
    const osc = audioCtx.createOscillator();
    const gain = audioCtx.createGain();
    osc.type = type;
    osc.frequency.setValueAtTime(startFreq, t0);
    if (endFreq !== startFreq) {
      osc.frequency.exponentialRampToValueAtTime(Math.max(40, endFreq), t1);
    }
    gain.gain.setValueAtTime(0.0001, t0);
    gain.gain.linearRampToValueAtTime(gainPeak, t0 + Math.min(0.015, duration * 0.25));
    gain.gain.exponentialRampToValueAtTime(0.0001, t1);
    osc.connect(gain);
    gain.connect(audioCtx.destination);
    osc.start(t0);
    osc.stop(t1 + 0.01);
  }

  function play(name, force = false) {
    if (!enabled && !force) return;
    const audioCtx = ensureContext();
    if (!audioCtx) return;
    if (audioCtx.state === 'suspended' && typeof audioCtx.resume === 'function') {
      audioCtx.resume().catch(() => {});
    }
    try {
      switch (name) {
        case 'pop':
          tone(audioCtx, 'square', 330, 520, 0, 0.075, 0.045);
          break;
        case 'catch':
          tone(audioCtx, 'triangle', 520, 740, 0, 0.06, 0.06);
          tone(audioCtx, 'triangle', 740, 990, 0.055, 0.08, 0.055);
          break;
        case 'check':
          tone(audioCtx, 'triangle', 480, 720, 0, 0.055, 0.045);
          break;
        case 'complete':
          tone(audioCtx, 'triangle', 523, 523, 0, 0.065, 0.045);
          tone(audioCtx, 'triangle', 659, 659, 0.065, 0.065, 0.045);
          tone(audioCtx, 'triangle', 784, 880, 0.13, 0.1, 0.05);
          break;
        case 'pet':
          tone(audioCtx, 'sine', 240, 320, 0, 0.07, 0.04);
          tone(audioCtx, 'sine', 190, 260, 0.07, 0.09, 0.032);
          tone(audioCtx, 'triangle', 580, 780, 0.14, 0.075, 0.04);
          break;
        default:
          break;
      }
    } catch (_err) {
      // Silently ignore WebAudio playback errors.
    }
  }

  return {
    setEnabled(flag) {
      enabled = Boolean(flag);
    },
    isEnabled() {
      return enabled;
    },
    play,
  };
})();
