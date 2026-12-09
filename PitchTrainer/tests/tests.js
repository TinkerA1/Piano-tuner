// Unit tests for the pure modules. Open tests/index.html via the local server to run.

import { freqToMidi, midiToFreq, centsOff, midiToName, parseNote, nearestNote } from '../js/music/notes.js';
import { YinDetector } from '../js/audio/pitch.js';
import { PitchSmoother } from '../js/audio/smoother.js';
import { PitchTracker } from '../js/audio/tracker.js';
import { errorToTarget, HoldTracker } from '../js/practice/scoring.js';
import { TonePlayer, TIMBRES } from '../js/audio/tone.js';
import { resolveStrictness, describeLevel } from '../js/practice/strictness.js';
import { TUNING, TONE } from '../js/config.js';

// Tests may be sync or async; results keep declaration order.
const pending = [];
function test(name, fn) {
  pending.push(
    Promise.resolve()
      .then(fn)
      .then((detail) => ({ name, ok: true, detail: detail || '' }))
      .catch((e) => ({ name, ok: false, detail: e.message }))
  );
}
function assert(cond, msg) { if (!cond) throw new Error(msg); }
function near(a, b, tol, msg) {
  assert(Math.abs(a - b) <= tol, `${msg}: got ${a}, expected ${b} ± ${tol}`);
}

// Deterministic pseudo-random numbers so failures are reproducible.
function rng(seed) {
  let s = seed >>> 0;
  return () => ((s = (s * 1664525 + 1013904223) >>> 0) / 4294967296);
}

function makeSignal(n, sr, f, { harmonics = [1], noise = 0, seed = 1 } = {}) {
  const r = rng(seed);
  const buf = new Float32Array(n);
  const phases = harmonics.map(() => r() * 2 * Math.PI);
  for (let i = 0; i < n; i++) {
    let v = 0;
    harmonics.forEach((amp, k) => {
      v += amp * Math.sin(2 * Math.PI * f * (k + 1) * i / sr + phases[k]);
    });
    if (noise) v += noise * (r() * 2 - 1) * Math.sqrt(3); // uniform noise with RMS = noise
    buf[i] = v * 0.3;
  }
  return buf;
}

function logSpaced(lo, hi, count) {
  const out = [];
  for (let i = 0; i < count; i++) out.push(lo * Math.pow(hi / lo, i / (count - 1)));
  return out;
}

const opts = { minFreq: TUNING.minFreq, maxFreq: TUNING.maxFreq, threshold: TUNING.yinThreshold, maxWindow: TUNING.maxWindow };

// ---------- notes.js ----------

test('A4 = 440 Hz = MIDI 69', () => {
  near(freqToMidi(440), 69, 1e-9, 'freqToMidi');
  near(midiToFreq(69), 440, 1e-9, 'midiToFreq');
});
test('Middle C (MIDI 60) ≈ 261.63 Hz', () => near(midiToFreq(60), 261.6256, 1e-3, 'midiToFreq(60)'));
test('MIDI ↔ frequency round trip', () => {
  for (let m = 20; m <= 100; m += 0.37) near(freqToMidi(midiToFreq(m)), m, 1e-9, `m=${m}`);
});
test('Cents sign: sharp positive, flat negative', () => {
  near(centsOff(880, 440), 1200, 1e-9, 'octave up');
  near(centsOff(440 * Math.pow(2, 1 / 1200 * 25), 440), 25, 1e-9, '25 sharp');
  assert(centsOff(430, 440) < 0, 'flat should be negative');
});
test('Note names', () => {
  assert(midiToName(69) === 'A4', midiToName(69));
  assert(midiToName(60) === 'C4', midiToName(60));
  assert(midiToName(61) === 'C#4', midiToName(61));
  assert(midiToName(45) === 'A2', midiToName(45));
});
test('parseNote accepts sharps, flats and lowercase', () => {
  const cases = { C4: 60, 'c4': 60, 'C#4': 61, 'Db4': 61, 'Bb3': 58, 'B#3': 60, 'Cb4': 59, 'F♯2': 42, 'E♭5': 75, ' A4 ': 69, 'C-1': 0, 'G9': 127 };
  for (const [s, m] of Object.entries(cases)) assert(parseNote(s) === m, `${s} → ${parseNote(s)}, expected ${m}`);
});
test('parseNote rejects invalid input', () => {
  for (const s of ['', 'H4', 'C', '4', 'C#', 'Cb-1', 'G#9', 'C44x', 'C 4 5', null]) {
    assert(parseNote(s) === null, `"${s}" should be invalid, got ${parseNote(s)}`);
  }
});
test('nearestNote', () => {
  const r = nearestNote(445);
  assert(r.midi === 69, `midi ${r.midi}`);
  near(r.cents, 19.56, 0.01, 'cents');
});

// ---------- pitch.js ----------

function sweep(label, sr, n, signalOpts, tolCents) {
  test(`${label} @ ${sr} Hz, ${n} samples (±${tolCents}¢)`, () => {
    const det = new YinDetector(sr, opts);
    let worst = 0, worstF = 0, minConf = 1;
    for (const f of logSpaced(60, 1100, 40)) {
      const { freq, confidence } = det.detect(makeSignal(n, sr, f, signalOpts));
      assert(freq > 0, `no pitch found at ${f.toFixed(1)} Hz`);
      const err = Math.abs(centsOff(freq, f));
      assert(err <= tolCents, `${f.toFixed(1)} Hz detected as ${freq.toFixed(2)} Hz (${err.toFixed(1)}¢ off)`);
      if (err > worst) { worst = err; worstF = f; }
      minConf = Math.min(minConf, confidence);
    }
    return `worst ${worst.toFixed(2)}¢ at ${worstF.toFixed(0)} Hz, lowest confidence ${minConf.toFixed(3)}`;
  });
}

sweep('Pure sine', 44100, 4096, {}, 2);
sweep('Pure sine', 48000, 4096, {}, 2);
sweep('Pure sine', 96000, 8192, {}, 2);
// Voice-like: 2nd harmonic louder than the fundamental is a classic octave-error trap.
sweep('Strong 2nd harmonic (voice-like)', 48000, 4096, { harmonics: [0.6, 1, 0.5, 0.3, 0.2] }, 3);
sweep('Sine + noise (≈ 17 dB SNR)', 48000, 4096, { noise: 0.1 }, 5);

test('Confidence passes the gate for clean tones', () => {
  const det = new YinDetector(48000, opts);
  for (const f of [82, 220, 440, 880]) {
    const { confidence } = det.detect(makeSignal(4096, 48000, f, { harmonics: [1, 0.5, 0.3] }));
    assert(confidence >= TUNING.minConfidence, `${f} Hz confidence ${confidence.toFixed(3)}`);
  }
});
test('White noise is rejected by the confidence gate', () => {
  const det = new YinDetector(48000, opts);
  let maxConf = 0;
  for (let seed = 1; seed <= 20; seed++) {
    const r = rng(seed);
    const buf = new Float32Array(4096).map(() => r() * 2 - 1);
    maxConf = Math.max(maxConf, det.detect(buf).confidence);
  }
  assert(maxConf < TUNING.minConfidence, `noise confidence ${maxConf.toFixed(3)}`);
  return `highest noise confidence ${maxConf.toFixed(3)} (gate ${TUNING.minConfidence})`;
});
test('Silence returns no pitch', () => {
  const r = new YinDetector(48000, opts).detect(new Float32Array(4096));
  assert(r.freq === 0 && r.confidence === 0, JSON.stringify(r));
});
test('Speed: detection fits in a frame budget', () => {
  const det = new YinDetector(48000, opts);
  const buf = makeSignal(4096, 48000, 220);
  const runs = 60;
  const t0 = performance.now();
  for (let i = 0; i < runs; i++) det.detect(buf);
  const ms = (performance.now() - t0) / runs;
  assert(ms < 8, `${ms.toFixed(2)} ms per frame is too slow`);
  return `${ms.toFixed(2)} ms per frame`;
});

// ---------- smoother.js ----------

test('Smoother ignores a single octave glitch', () => {
  const s = new PitchSmoother({ medianSize: 5, smoothingMs: 70, snapSemitones: 1 });
  for (let i = 0; i < 10; i++) s.push(57, 16);
  const v = s.push(69, 16); // one frame an octave up
  near(v, 57, 0.01, 'after glitch');
});
test('Smoother eases small changes and snaps big jumps', () => {
  const s = new PitchSmoother({ medianSize: 1, smoothingMs: 70, snapSemitones: 1 });
  s.push(60, 16);
  const eased = s.push(60.5, 16);
  assert(eased > 60 && eased < 60.5, `eased ${eased}`);
  const snapped = s.push(64, 16);
  near(snapped, 64, 1e-9, 'snap');
});
test('Smoother converges', () => {
  const s = new PitchSmoother({ medianSize: 5, smoothingMs: 70, snapSemitones: 1 });
  s.push(60, 16);
  let v = 0;
  for (let i = 0; i < 60; i++) v = s.push(60.3, 16); // ~1 s
  near(v, 60.3, 0.001, 'converged');
});

// ---------- tracker.js ----------

function trackerHarness() {
  const sr = 48000, N = 4096;
  const tone = (hz) => makeSignal(N, sr, hz, { harmonics: [1, 0.5, 0.3] });
  const silence = new Float32Array(N);
  const r = rng(7);
  const noise = new Float32Array(N).map(() => (r() * 2 - 1) * 0.3);
  const tr = new PitchTracker();
  let now = 0;
  const feed = (buf, frames = 1) => {
    let out;
    for (let i = 0; i < frames; i++) out = tr.process(buf, sr, (now += 1000 / 60));
    return out;
  };
  return { tone, silence, noise, feed };
}
const framesFor = (ms) => Math.ceil(ms / (1000 / 60));

test('Tracker: short sounds below onsetMs are never shown', () => {
  const { tone, silence, feed } = trackerHarness();
  const short = framesFor(TUNING.onsetMs) - 2;
  for (let i = 0; i < short; i++) {
    const f = feed(tone(220));
    assert(f.state === 'settling' && f.midi === null, `frame ${i}: ${f.state}`);
  }
  const f = feed(silence);
  assert(f.state === 'silent' && f.midi === null, `after blip: ${f.state}`);
});
test('Tracker: a held note appears after onsetMs and reads correctly', () => {
  const { tone, feed } = trackerHarness();
  const f = feed(tone(220), framesFor(TUNING.onsetMs) + 30);
  assert(f.state === 'pitched', f.state);
  near(f.midi, 57, 0.02, 'A3');
});
test('Tracker: brief dropout holds, long dropout clears', () => {
  const { tone, silence, feed } = trackerHarness();
  feed(tone(220), framesFor(TUNING.onsetMs) + 30);
  let f = feed(silence, 2);
  assert(f.state === 'pitched' && f.held, `brief: ${f.state}`);
  f = feed(silence, framesFor(TUNING.holdLastMs) + 2);
  assert(f.state === 'silent' && f.midi === null, `long: ${f.state}`);
});
test('Tracker: loud noise is not a note', () => {
  const { noise, feed } = trackerHarness();
  const f = feed(noise, 30);
  assert(f.state === 'unclear' && f.midi === null, f.state);
});
test('Tracker: a single octave glitch does not move the reading', () => {
  const { tone, feed } = trackerHarness();
  feed(tone(220), framesFor(TUNING.onsetMs) + 30);
  const f = feed(tone(440));
  near(f.midi, 57, 0.05, 'after glitch');
});

// ---------- scoring.js ----------

test('errorToTarget: same octave, sharp and flat', () => {
  near(errorToTarget(57.25, 57).cents, 25, 1e-9, 'sharp');
  near(errorToTarget(56.6, 57).cents, -40, 1e-9, 'flat');
});
test('errorToTarget: any octave folds to the nearest octave', () => {
  let e = errorToTarget(45.1, 57); // A2 +10¢ against target A3
  near(e.cents, 10, 1e-9, 'octave below');
  assert(e.octaves === -1, `octaves ${e.octaves}`);
  e = errorToTarget(69 - 0.3, 57); // A4 −30¢
  near(e.cents, -30, 1e-9, 'octave above');
  assert(e.octaves === 1, `octaves ${e.octaves}`);
  e = errorToTarget(52, 57); // E3 against A3: 5 semitones low stays low
  near(e.cents, -500, 1e-9, 'fourth below');
});
test('errorToTarget: exact octave mode does not fold', () => {
  const e = errorToTarget(45, 57, false);
  near(e.cents, -1200, 1e-9, 'octave below counts as far off');
  assert(e.octaves === 0, 'octaves');
});

function holdTracker(tol = 50, holdMs = 750) {
  return new HoldTracker({ toleranceCents: tol, holdMs, hysteresisCents: 5, drainRate: 2, hitPauseMs: 1000 });
}

test('HoldTracker: staying in the band for holdMs scores one hit', () => {
  const h = holdTracker();
  let r, hits = 0;
  for (let t = 0; t < 740; t += 20) { r = h.update(10, 20); if (r.justHit) hits++; }
  assert(hits === 0, `hit too early at ${r.progress}`);
  for (let t = 0; t < 60; t += 20) { r = h.update(10, 20); if (r.justHit) hits++; }
  assert(hits === 1 && r.phase === 'hit', `hits ${hits}, phase ${r.phase}`);
  near(h.lastAttempt.avgAbsCents, 10, 1e-9, 'avg error');
});
test('HoldTracker: outside the band never scores', () => {
  const h = holdTracker();
  let r;
  for (let i = 0; i < 200; i++) r = h.update(60, 20);
  assert(r.progress === 0 && r.phase === 'listening' && !r.inBand, JSON.stringify(r));
});
test('HoldTracker: leaving drains progress twice as fast', () => {
  const h = holdTracker(50, 1000);
  for (let i = 0; i < 25; i++) h.update(0, 20); // 500 ms in → 50%
  near(h.progress, 0.5, 1e-9, 'filled');
  for (let i = 0; i < 5; i++) h.update(120, 20); // 100 ms out → −20%
  near(h.progress, 0.3, 1e-9, 'drained');
  for (let i = 0; i < 5; i++) h.update(null, 20); // silence drains too
  near(h.progress, 0.1, 1e-9, 'silence');
});
test('HoldTracker: hysteresis stops edge flicker', () => {
  const h = holdTracker(50);
  assert(!h.update(52, 20).inBand, '52¢ should not enter');
  assert(h.update(49, 20).inBand, '49¢ enters');
  assert(h.update(54, 20).inBand, '54¢ stays in (within 5¢ hysteresis)');
  assert(!h.update(56, 20).inBand, '56¢ leaves');
});
test('HoldTracker: after the hit pause a new attempt starts', () => {
  const h = holdTracker(50, 100);
  for (let i = 0; i < 6; i++) h.update(0, 20);
  assert(h.phase === 'hit', h.phase);
  for (let i = 0; i < 51; i++) h.update(0, 20);
  assert(h.phase === 'listening' && h.progress < 0.5, `${h.phase} ${h.progress}`);
  assert(h.hits === 1, `hits ${h.hits}`);
});

// ---------- strictness.js ----------

test('Strictness presets match the spec table', () => {
  const want = { beginner: [100, 500], easy: [50, 750], medium: [25, 1000], strict: [10, 1000] };
  for (const [k, [tol, hold]] of Object.entries(want)) {
    const l = resolveStrictness(k);
    assert(l.toleranceCents === tol && l.holdMs === hold, `${k}: ±${l.toleranceCents}¢ ${l.holdMs} ms`);
  }
});
test('Strictness: custom values are clamped and snapped', () => {
  let l = resolveStrictness('custom', 33, 1234);
  assert(l.toleranceCents === 35 && l.holdMs === 1250, `${l.toleranceCents} ${l.holdMs}`);
  l = resolveStrictness('custom', 1, 99999);
  assert(l.toleranceCents === 5 && l.holdMs === 3000, `${l.toleranceCents} ${l.holdMs}`);
  l = resolveStrictness('custom', 'abc', NaN);
  assert(l.toleranceCents === 30 && l.holdMs === 1000, `${l.toleranceCents} ${l.holdMs}`);
});
test('Strictness: unknown key falls back to the default', () => {
  assert(resolveStrictness('nonsense').key === 'easy');
});
test('Strictness: description text', () => {
  assert(describeLevel(resolveStrictness('easy')) === '±50¢ · hold 0.75 s', describeLevel(resolveStrictness('easy')));
  assert(describeLevel(resolveStrictness('strict')) === '±10¢ · hold 1.0 s', describeLevel(resolveStrictness('strict')));
});

// ---------- tone.js (rendered offline, then analysed) ----------

const TONE_SR = 48000;

function slice(buf, atSec, n = 4096) {
  const start = Math.round(atSec * TONE_SR);
  return buf.subarray(start, start + n);
}
function detectAt(buf, atSec) {
  return new YinDetector(TONE_SR, opts).detect(slice(buf, atSec)).freq;
}
/** Largest sample-to-sample jump relative to the loudest sample: big values = clicks. */
function clickiness(buf) {
  let maxAmp = 0, maxJump = 0;
  for (let i = 1; i < buf.length; i++) {
    maxAmp = Math.max(maxAmp, Math.abs(buf[i]));
    maxJump = Math.max(maxJump, Math.abs(buf[i] - buf[i - 1]));
  }
  return { maxAmp, ratio: maxAmp ? maxJump / maxAmp : 0 };
}
function rms(b) { let s = 0; for (const v of b) s += v * v; return Math.sqrt(s / b.length); }

for (const timbre of Object.keys(TIMBRES)) {
  test(`Tone "${timbre}": right pitch, no clicks, no clipping, ends silent`, async () => {
    const ctx = new OfflineAudioContext(1, Math.round(TONE_SR * 2.4), TONE_SR);
    const player = new TonePlayer(() => ctx);
    player.play(57, { timbre, volume: 1, durationMs: 1600 }); // A3
    const buf = (await ctx.startRendering()).getChannelData(0);
    const f = detectAt(buf, 0.4);
    const err = centsOff(f, 220);
    assert(Math.abs(err) < 3, `detected ${f.toFixed(2)} Hz (${err.toFixed(1)}¢)`);
    const c = clickiness(buf);
    assert(c.maxAmp <= 1, `clipping: peak ${c.maxAmp.toFixed(3)}`);
    assert(c.ratio < 0.35, `click: jump ratio ${c.ratio.toFixed(3)}`);
    const tail = rms(buf.subarray(buf.length - 0.3 * TONE_SR));
    assert(tail < 1e-4, `not silent at the end (rms ${tail})`);
    return `${err >= 0 ? '+' : ''}${err.toFixed(2)}¢, peak ${c.maxAmp.toFixed(2)}, jump ratio ${c.ratio.toFixed(3)}`;
  });
}

test('Tone: playing a new note fades the old one without a click', async () => {
  const ctx = new OfflineAudioContext(1, Math.round(TONE_SR * 2.2), TONE_SR);
  const player = new TonePlayer(() => ctx);
  player.play(57, { timbre: 'soft', volume: 1 });
  ctx.suspend(0.5).then(() => { player.play(64, { timbre: 'soft', volume: 1 }); ctx.resume(); }); // E4
  const buf = (await ctx.startRendering()).getChannelData(0);
  const c = clickiness(buf.subarray(Math.round(0.45 * TONE_SR), Math.round(0.65 * TONE_SR)));
  assert(c.ratio < 0.35, `click at switch: ${c.ratio.toFixed(3)}`);
  const f = detectAt(buf, 1.0);
  near(centsOff(f, midiToFreq(64)), 0, 3, 'second note');
  return `jump ratio ${c.ratio.toFixed(3)}`;
});

test('Tone: continuous drone follows a note change and fades out', async () => {
  const ctx = new OfflineAudioContext(1, Math.round(TONE_SR * 2.0), TONE_SR);
  const player = new TonePlayer(() => ctx);
  player.startContinuous(57, { timbre: 'soft', volume: 1 });
  ctx.suspend(0.5).then(() => { player.setContinuousNote(60); ctx.resume(); }); // C4
  ctx.suspend(1.4).then(() => { player.stopContinuous(); ctx.resume(); });
  const buf = (await ctx.startRendering()).getChannelData(0);
  near(centsOff(detectAt(buf, 0.2), 220), 0, 3, 'A3 before');
  near(centsOff(detectAt(buf, 0.9), midiToFreq(60)), 0, 3, 'C4 after');
  assert(rms(buf.subarray(Math.round(1.7 * TONE_SR))) < 1e-4, 'still sounding after stop');
  assert(clickiness(buf).ratio < 0.35, 'click');
});

test('Tone: isOneShotSounding covers the tone plus the listen tail', async () => {
  const ctx = new OfflineAudioContext(1, TONE_SR * 3, TONE_SR);
  const player = new TonePlayer(() => ctx);
  const ms = player.play(57, { durationMs: 1000 });
  const expect = 1000 + TONE.releaseMs + TONE.listenTailMs;
  near(ms, expect, 40, 'reported duration');
  const checks = [];
  ctx.suspend(0.5).then(() => { checks.push(player.isOneShotSounding()); ctx.resume(); });
  ctx.suspend((expect + 100) / 1000).then(() => { checks.push(player.isOneShotSounding()); ctx.resume(); });
  await ctx.startRendering();
  assert(checks[0] === true && checks[1] === false, JSON.stringify(checks));
});

// ---------- report ----------

export function run() {
  return Promise.all(pending);
}
