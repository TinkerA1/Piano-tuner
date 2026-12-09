// Scoring against a target note. Pure logic, no DOM: testable.

/**
 * How far the sung pitch is from the target, in cents (+ = too high).
 * With anyOctave, the target's nearest octave to the singer is used, so a low and a
 * high voice can both succeed on the same note name. `octaves` says which octave
 * of the target was used (−1 = one octave below the target as written).
 */
export function errorToTarget(sungMidi, targetMidi, anyOctave = true) {
  const diff = sungMidi - targetMidi;
  const octaves = anyOctave ? Math.round(diff / 12) : 0;
  return { cents: (diff - 12 * octaves) * 100, octaves };
}

/**
 * Tracks holding a pitch inside the tolerance band long enough to score a hit.
 * Phases: 'listening' (working on it) and 'hit' (celebrating, then auto-resets).
 */
export class HoldTracker {
  /**
   * @param {object} o
   * @param {number} o.toleranceCents ± cents counted as on target
   * @param {number} o.holdMs time inside the band needed for a hit
   * @param {number} [o.hysteresisCents] extra margin before counting as having left the band
   * @param {number} [o.drainRate] how much faster progress drains than it fills
   * @param {number} [o.hitPauseMs] how long the 'hit' phase lasts
   */
  constructor(o) {
    this.configure(o);
    this.hits = 0;
    this.reset();
  }

  configure({ toleranceCents, holdMs, hysteresisCents = 0, drainRate = 2, hitPauseMs = 1500 }) {
    this.tol = toleranceCents;
    this.holdMs = holdMs;
    this.hyst = hysteresisCents;
    this.drainRate = drainRate;
    this.hitPauseMs = hitPauseMs;
  }

  /** Start a fresh attempt (keeps the hit count). */
  reset() {
    this.phase = 'listening';
    this.progress = 0;
    this.inBand = false;
    this.hitElapsed = 0;
    this.absCentsSum = 0;
    this.pitchedFrames = 0;
    this.lastAttempt = null;
  }

  /**
   * @param {number|null} cents error to target, or null when no usable pitch
   * @param {number} dtMs time since the previous update
   * @returns {{phase:string, inBand:boolean, progress:number, justHit:boolean, avgAbsCents:number|null}}
   */
  update(cents, dtMs) {
    let justHit = false;

    if (this.phase === 'hit') {
      this.hitElapsed += dtMs;
      if (this.hitElapsed >= this.hitPauseMs) {
        const last = this.lastAttempt;
        this.reset();
        this.lastAttempt = last;
      }
    } else {
      if (cents === null) {
        this.inBand = false;
      } else {
        const limit = this.inBand ? this.tol + this.hyst : this.tol;
        this.inBand = Math.abs(cents) <= limit;
        this.absCentsSum += Math.abs(cents);
        this.pitchedFrames++;
      }
      const step = dtMs / this.holdMs;
      this.progress = this.inBand
        ? Math.min(1, this.progress + step)
        : Math.max(0, this.progress - step * this.drainRate);

      if (this.progress >= 1) {
        this.phase = 'hit';
        this.hitElapsed = 0;
        this.hits++;
        justHit = true;
        this.lastAttempt = { avgAbsCents: this.avgAbsCents() };
      }
    }

    return {
      phase: this.phase,
      inBand: this.phase === 'hit' ? true : this.inBand,
      progress: this.phase === 'hit' ? 1 : this.progress,
      justHit,
      avgAbsCents: this.avgAbsCents(),
    };
  }

  avgAbsCents() {
    return this.pitchedFrames ? this.absCentsSum / this.pitchedFrames : null;
  }
}
