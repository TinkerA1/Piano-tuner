// Turns raw audio frames into a steady pitch reading:
// volume gate -> YIN detector -> confidence/range gate -> median + exponential smoothing,
// with a short hold so brief dropouts don't flicker. No DOM: testable.

import { YinDetector } from './pitch.js';
import { PitchSmoother } from './smoother.js';
import { freqToMidi } from '../music/notes.js';
import { rmsDb } from './mic.js';
import { TUNING } from '../config.js';

/**
 * Frame states:
 *  'silent'  – too quiet to analyse
 *  'unclear' – loud enough, but no confident pitch (breath, noise, consonants)
 *  'settling'– a clear pitch has just started; not shown until it lasts onsetMs
 *  'pitched' – a usable pitch; `midi` is the smoothed value (fractional MIDI number)
 */
export class PitchTracker {
  constructor(tuning = TUNING) {
    this.t = tuning;
    this.detector = null;
    this.sampleRate = 0;
    this.smoother = new PitchSmoother({
      medianSize: tuning.medianSize,
      smoothingMs: tuning.smoothingMs,
      snapSemitones: tuning.snapSemitones,
    });
    this.reset();
  }

  reset() {
    this.smoother.reset();
    this.lastTime = 0;
    this.lastPitchedTime = -Infinity;
    this.lastMidi = null;
    this.onsetStart = null;
    this.detectMs = 0;
  }

  /** @param buf Float32Array time-domain samples, @param now ms timestamp */
  process(buf, sampleRate, now) {
    if (!this.detector || sampleRate !== this.sampleRate) {
      this.sampleRate = sampleRate;
      this.detector = new YinDetector(sampleRate, {
        minFreq: this.t.minFreq,
        maxFreq: this.t.maxFreq,
        threshold: this.t.yinThreshold,
        maxWindow: this.t.maxWindow,
      });
    }
    const dt = this.lastTime ? now - this.lastTime : 0;
    this.lastTime = now;

    let db = rmsDb(buf);
    if (!Number.isFinite(db)) db = -Infinity;

    let raw = { freq: 0, confidence: 0 };
    let state = 'silent';
    if (db >= this.t.silenceDb) {
      const t0 = performance.now();
      raw = this.detector.detect(buf);
      const took = performance.now() - t0;
      this.detectMs = this.detectMs ? this.detectMs * 0.9 + took * 0.1 : took;
      const inRange = raw.freq >= this.t.minFreq && raw.freq <= this.t.maxFreq;
      state = inRange && raw.confidence >= this.t.minConfidence ? 'pitched' : 'unclear';
    }

    let midi = null;
    let held = false;
    if (state === 'pitched' && this.lastMidi === null) {
      // Onset: a new sound must stay clearly pitched for onsetMs before it's shown.
      if (this.onsetStart === null) {
        this.onsetStart = now;
        this.smoother.reset();
      }
      const value = this.smoother.push(freqToMidi(raw.freq), dt);
      if (now - this.onsetStart >= this.t.onsetMs) {
        midi = value;
        this.lastPitchedTime = now;
        this.lastMidi = midi;
        this.onsetStart = null;
      } else {
        state = 'settling';
      }
    } else if (state === 'pitched') {
      midi = this.smoother.push(freqToMidi(raw.freq), dt);
      this.lastPitchedTime = now;
      this.lastMidi = midi;
    } else if (this.lastMidi === null) {
      this.onsetStart = null; // onset interrupted: start over
    } else if (now - this.lastPitchedTime <= this.t.holdLastMs) {
      // Brief dropout: keep showing the last pitch.
      midi = this.lastMidi;
      held = true;
      state = 'pitched';
    } else {
      // Dropout lasted too long: start fresh next time so old pitch doesn't leak in.
      this.smoother.reset();
      this.lastMidi = null;
    }

    return { state, db, raw, midi, held, detectMs: this.detectMs };
  }
}
