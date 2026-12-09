// Pitch smoothing on the MIDI scale: median filter (kills one-frame glitches such as
// octave errors) followed by frame-rate-independent exponential smoothing.

export const SMOOTHER_DEFAULTS = {
  medianSize: 5,
  smoothingMs: 70,
  snapSemitones: 1.0,
};

function median(values) {
  const s = values.slice().sort((a, b) => a - b);
  const mid = s.length >> 1;
  return s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

export class PitchSmoother {
  constructor(opts = {}) {
    this.opts = { ...SMOOTHER_DEFAULTS, ...opts };
    this.reset();
  }

  reset() {
    this.history = [];
    this.value = null;
  }

  /** Add a MIDI-scale pitch observed dtMs after the previous one; returns the smoothed value. */
  push(midi, dtMs) {
    const { medianSize, smoothingMs, snapSemitones } = this.opts;
    this.history.push(midi);
    if (this.history.length > medianSize) this.history.shift();
    const m = median(this.history);

    if (this.value === null || Math.abs(m - this.value) > snapSemitones || smoothingMs <= 0) {
      this.value = m;
    } else {
      const alpha = 1 - Math.exp(-Math.max(0, dtMs) / smoothingMs);
      this.value += alpha * (m - this.value);
    }
    return this.value;
  }
}
