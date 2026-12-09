// YIN pitch detector (de Cheveigné & Kawahara, 2002). No DOM, no Web Audio: testable.
//
// Steps: difference function -> cumulative mean normalised difference (CMND) ->
// absolute threshold -> parabolic interpolation on the raw difference.

export const YIN_DEFAULTS = {
  minFreq: 60,
  maxFreq: 1100,
  threshold: 0.15,
  maxWindow: 2048,
};

export class YinDetector {
  constructor(sampleRate, opts = {}) {
    this.sampleRate = sampleRate;
    this.opts = { ...YIN_DEFAULTS, ...opts };
    // ~1 semitone of slack each side so notes right at the limits aren't pinned to the edge.
    this.tauMin = Math.max(2, Math.floor((sampleRate / this.opts.maxFreq) * 0.94));
    this.tauMax = Math.ceil((sampleRate / this.opts.minFreq) * 1.06);
    this.diff = new Float32Array(this.tauMax + 2);
    this.cmnd = new Float32Array(this.tauMax + 2);
  }

  /**
   * Analyse one frame of time-domain samples.
   * Returns { freq, confidence } where confidence is 0..1 (1 = perfectly periodic),
   * or { freq: 0, confidence: 0 } if no pitch in range could be found.
   */
  detect(buf) {
    const { diff, cmnd } = this;
    const tMax = Math.min(this.tauMax, Math.floor(buf.length / 2));
    const W = Math.min(this.opts.maxWindow, buf.length - tMax - 1);
    const tMin = this.tauMin;
    if (W <= 0 || tMax <= tMin + 1) return { freq: 0, confidence: 0 };

    // 1. Difference function d(tau) = sum (x[j] - x[j+tau])^2
    diff[0] = 0;
    for (let tau = 1; tau <= tMax + 1; tau++) {
      let s = 0;
      for (let j = 0; j < W; j++) {
        const dlt = buf[j] - buf[j + tau];
        s += dlt * dlt;
      }
      diff[tau] = s;
    }

    // 2. Cumulative mean normalised difference
    cmnd[0] = 1;
    let running = 0;
    for (let tau = 1; tau <= tMax + 1; tau++) {
      running += diff[tau];
      cmnd[tau] = running > 0 ? (diff[tau] * tau) / running : 1;
    }

    // 3. First dip below threshold; take the lowest point of that whole dip.
    // (Low notes have wide, shallow dips where noise ripples would stop a simple
    // "walk downhill" early, so scan until the curve climbs back above threshold.)
    let tau = -1;
    for (let t = tMin; t <= tMax; t++) {
      if (cmnd[t] < this.opts.threshold) {
        let best = t;
        while (t + 1 <= tMax && cmnd[t + 1] < this.opts.threshold) {
          t++;
          if (cmnd[t] < cmnd[best]) best = t;
        }
        tau = best;
        break;
      }
    }
    // No dip under threshold: fall back to the global minimum (will be low confidence)
    if (tau === -1) {
      let best = tMin;
      for (let t = tMin + 1; t <= tMax; t++) if (cmnd[t] < cmnd[best]) best = t;
      tau = best;
    }
    // A minimum pinned to the edge of the search range means the real pitch is outside it.
    if (tau <= tMin || tau >= tMax) return { freq: 0, confidence: 0 };

    const confidence = Math.max(0, Math.min(1, 1 - cmnd[tau]));

    // 4. Sub-sample refinement: least-squares parabola through the raw difference
    // around tau. The neighbourhood grows with the period, because low notes have
    // broad minima where 3 noisy points would bias the estimate. For short periods
    // (k = 1) this is exactly classic 3-point parabolic interpolation.
    const k = Math.max(1, Math.min(Math.round(tau / 40), tau - 1, tMax + 1 - tau));
    let sxx = 0, sx4 = 0, sy = 0, sxy = 0, sxxy = 0;
    for (let x = -k; x <= k; x++) {
      const y = diff[tau + x];
      const xx = x * x;
      sxx += xx; sx4 += xx * xx; sy += y; sxy += x * y; sxxy += xx * y;
    }
    const n = 2 * k + 1;
    const a = (sxxy - (sxx / n) * sy) / (sx4 - (sxx * sxx) / n);
    const b = sxy / sxx;
    let shift = a > 0 ? -b / (2 * a) : 0;
    if (!Number.isFinite(shift) || Math.abs(shift) > k) shift = 0;

    return { freq: this.sampleRate / (tau + shift), confidence };
  }
}

/** Convenience pure function (allocates a detector each call: use YinDetector in hot loops). */
export function detectPitch(buf, sampleRate, opts) {
  return new YinDetector(sampleRate, opts).detect(buf);
}
