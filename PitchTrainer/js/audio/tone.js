// Synthesized sounds: reference tones (one-shot and continuous) and the hit chime.
// Everything is generated with Web Audio oscillators; no samples are loaded.

import { TONE } from '../config.js';
import { midiToFreq } from '../music/notes.js';

export const TIMBRES = {
  soft: 'Soft',
  pure: 'Pure (sine)',
  piano: 'Piano-like',
};

const volumeToGain = (v) => TONE.maxGain * Math.max(0, Math.min(1, v)) ** 2;

/**
 * Build one voice at `freq` feeding `env` (a GainNode the caller envelopes).
 * Returns { oscs, setFreq(f, t) }.
 */
function buildVoice(ctx, freq, timbre, env, t0) {
  const oscs = [];

  if (timbre === 'piano') {
    // Additive synthesis: a few slightly-stretched partials, higher ones quieter and
    // decaying faster. Reads as "plucked/struck string" without any samples. [VERIFY]
    const B = 0.0004; // string inharmonicity
    const partials = [];
    for (let n = 1; n <= 10; n++) {
      const f = n * freq * Math.sqrt(1 + B * n * n);
      if (f > 10000) break;
      partials.push({ f, a: 1 / Math.pow(n, 1.4), decay: 1.6 / (1 + 0.6 * (n - 1)) });
    }
    const norm = partials.reduce((s, p) => s + p.a, 0);
    for (const p of partials) {
      const o = ctx.createOscillator();
      o.type = 'sine';
      o.frequency.value = p.f;
      const g = ctx.createGain();
      g.gain.setValueAtTime(p.a / norm, t0);
      g.gain.setTargetAtTime(0, t0 + 0.01, p.decay / 3);
      o.connect(g).connect(env);
      oscs.push(o);
    }
    return { oscs, setFreq() {} };
  }

  const o = ctx.createOscillator();
  o.frequency.value = freq;
  if (timbre === 'pure') {
    o.type = 'sine';
    o.connect(env);
  } else {
    // 'soft': triangle with its upper harmonics rounded off. Unlike a pure sine it
    // stays audible on small laptop/phone speakers even for low notes.
    o.type = 'triangle';
    const lp = ctx.createBiquadFilter();
    lp.type = 'lowpass';
    lp.frequency.value = Math.min(9000, freq * 6);
    lp.Q.value = 0.5;
    o.connect(lp).connect(env);
    return {
      oscs: [o],
      setFreq(f, t) {
        o.frequency.setTargetAtTime(f, t, 0.03);
        lp.frequency.setTargetAtTime(Math.min(9000, f * 6), t, 0.03);
      },
    };
  }
  oscs.push(o);
  return { oscs, setFreq(f, t) { o.frequency.setTargetAtTime(f, t, 0.03); } };
}

/**
 * Each voice goes env -> fader -> destination. The envelope carries the note's own
 * shape; the fader stays at 1 with no automation until we need to cut the voice short.
 * Fading the fader avoids cancelAndHoldAtTime, which holds the wrong level in some
 * browsers when the envelope has future events (heard as a click).
 */
function makeFader(ctx) {
  const fader = ctx.createGain();
  fader.gain.value = 1;
  fader.connect(ctx.destination);
  return fader;
}

/** Fade a voice's fader to silence (no click). Returns the time it reaches zero. */
function fadeOut(ctx, fader, seconds) {
  const now = ctx.currentTime;
  fader.gain.setValueAtTime(1, now);
  fader.gain.linearRampToValueAtTime(0, now + seconds);
  return now + seconds;
}

export class TonePlayer {
  /** @param {() => BaseAudioContext|null} getCtx */
  constructor(getCtx) {
    this.getCtx = getCtx;
    this.oneShot = null;     // { env, oscs }
    this.oneShotUntil = 0;   // ctx time when the one-shot (plus listen tail) is over
    this.drone = null;       // { env, voice, oscs, midi }
  }

  /**
   * Play a reference note once. Returns the time in ms until it has fully finished
   * (including the listen tail), or 0 if audio isn't available.
   */
  play(midi, { timbre = TONE.defaultTimbre, volume = TONE.defaultVolume, durationMs = TONE.durationMs } = {}) {
    const ctx = this.getCtx();
    if (!ctx) return 0;
    this.stopOneShot();

    const t0 = ctx.currentTime + 0.02;
    const dur = durationMs / 1000;
    const attack = timbre === 'piano' ? 0.005 : TONE.attackMs / 1000;
    const release = TONE.releaseMs / 1000;
    const peak = volumeToGain(volume);

    const env = ctx.createGain();
    env.gain.setValueAtTime(0, t0);
    env.gain.linearRampToValueAtTime(peak, t0 + attack);
    if (timbre === 'piano') {
      // Overall decay toward 35%, then pin the decayed level at the release point so
      // the fade-out ramp starts from the right value (ramps after setTarget are tricky).
      const floor = peak * 0.35, tau = 0.5;
      env.gain.setTargetAtTime(floor, t0 + attack, tau);
      env.gain.setValueAtTime(floor + (peak - floor) * Math.exp(-(dur - attack) / tau), t0 + dur);
    } else {
      env.gain.setValueAtTime(peak, t0 + dur);
    }
    env.gain.linearRampToValueAtTime(0, t0 + dur + release);
    const fader = makeFader(ctx);
    env.connect(fader);

    const voice = buildVoice(ctx, midiToFreq(midi), timbre, env, t0);
    const end = t0 + dur + release + 0.05;
    for (const o of voice.oscs) { o.start(t0); o.stop(end); }
    voice.oscs[0].onended = () => { env.disconnect(); fader.disconnect(); };

    this.oneShot = { fader, oscs: voice.oscs };
    this.oneShotUntil = t0 + dur + release + TONE.listenTailMs / 1000;
    return Math.max(0, (this.oneShotUntil - ctx.currentTime) * 1000);
  }

  stopOneShot() {
    if (!this.oneShot) return; // check first: don't create an AudioContext for nothing
    const ctx = this.getCtx();
    if (!ctx) return;
    const { fader, oscs } = this.oneShot;
    const end = fadeOut(ctx, fader, 0.03);
    for (const o of oscs) { try { o.stop(end + 0.02); } catch { /* already stopped */ } }
    this.oneShot = null;
    this.oneShotUntil = Math.min(this.oneShotUntil, end + TONE.listenTailMs / 1000);
  }

  /** True while a one-shot tone (or its echo tail) may still be heard by the mic. */
  isOneShotSounding() {
    if (!this.oneShotUntil) return false;
    const ctx = this.getCtx();
    return !!ctx && ctx.currentTime < this.oneShotUntil;
  }

  // ---------- continuous drone (for headphone users) ----------

  startContinuous(midi, { timbre = TONE.defaultTimbre, volume = TONE.defaultVolume } = {}) {
    const ctx = this.getCtx();
    if (!ctx) return;
    if (this.drone) { this.setContinuousNote(midi); this.setContinuousVolume(volume); return; }
    // A decaying piano voice can't sustain, so the drone uses the soft timbre instead.
    const t = timbre === 'piano' ? 'soft' : timbre;
    const t0 = ctx.currentTime + 0.02;
    const env = ctx.createGain();
    env.gain.setValueAtTime(0, t0);
    env.gain.linearRampToValueAtTime(volumeToGain(volume) * TONE.continuousScale, t0 + 0.15);
    const fader = makeFader(ctx);
    env.connect(fader);
    const voice = buildVoice(ctx, midiToFreq(midi), t, env, t0);
    for (const o of voice.oscs) o.start(t0);
    this.drone = { env, fader, voice, oscs: voice.oscs, midi };
  }

  setContinuousNote(midi) {
    if (!this.drone || this.drone.midi === midi) return;
    const ctx = this.getCtx();
    if (!ctx) return;
    this.drone.voice.setFreq(midiToFreq(midi), ctx.currentTime);
    this.drone.midi = midi;
  }

  setContinuousVolume(volume) {
    if (!this.drone) return;
    const ctx = this.getCtx();
    if (!ctx) return;
    this.drone.env.gain.setTargetAtTime(volumeToGain(volume) * TONE.continuousScale, ctx.currentTime, 0.05);
  }

  stopContinuous() {
    if (!this.drone) return;
    const ctx = this.getCtx();
    if (!ctx) return;
    const { env, fader, oscs } = this.drone;
    const end = fadeOut(ctx, fader, 0.15);
    for (const o of oscs) { try { o.stop(end + 0.02); } catch { /* already stopped */ } }
    oscs[0].onended = () => { env.disconnect(); fader.disconnect(); };
    this.drone = null;
  }

  get continuousOn() {
    return !!this.drone;
  }

  stopAll() {
    this.stopOneShot();
    this.stopContinuous();
  }
}

/**
 * A short, soft bell-like chime: a few sine partials with a quick attack and
 * exponential decay (no clicks). Its partials sit above the detector's range,
 * so if the mic picks it up it isn't mistaken for the singer.
 */
export function playChime(ctx, volume = 0.12) {
  if (!ctx || ctx.state !== 'running') return;
  const t = ctx.currentTime + 0.01;
  const out = ctx.createGain();
  out.gain.value = volume;
  out.connect(ctx.destination);

  // E6 bell with two softer upper partials, then a quieter B6 a moment later.
  const notes = [
    { f: 1318.5, a: 1, at: 0, dur: 1.0 },
    { f: 2637.0, a: 0.25, at: 0, dur: 0.5 },
    { f: 3955.5, a: 0.08, at: 0, dur: 0.3 },
    { f: 1975.5, a: 0.6, at: 0.09, dur: 0.9 },
  ];
  for (const n of notes) {
    const o = ctx.createOscillator();
    o.type = 'sine';
    o.frequency.value = n.f;
    const g = ctx.createGain();
    const start = t + n.at;
    g.gain.setValueAtTime(0, start);
    g.gain.linearRampToValueAtTime(n.a, start + 0.008);
    g.gain.exponentialRampToValueAtTime(0.0001, start + n.dur);
    o.connect(g).connect(out);
    o.start(start);
    o.stop(start + n.dur + 0.05);
    o.onended = () => { o.disconnect(); g.disconnect(); };
  }
  setTimeout(() => out.disconnect(), 1500);
}
