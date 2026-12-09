// Resolve the active strictness level (a preset or the user's custom values). Pure: testable.

import { STRICTNESS, CUSTOM_STRICTNESS as C, PRACTICE } from '../config.js';

function clampStep(v, min, max, step, fallback) {
  if (typeof v !== 'number' || !Number.isFinite(v)) return fallback;
  const snapped = Math.round(v / step) * step;
  return Math.min(max, Math.max(min, snapped));
}

/** Valid custom tolerance (cents) from any input. */
export function cleanCustomTolerance(v) {
  return clampStep(v, C.minTolerance, C.maxTolerance, C.toleranceStep, C.defaultTolerance);
}

/** Valid custom hold time (ms) from any input. */
export function cleanCustomHoldMs(v) {
  return clampStep(v, C.minHoldMs, C.maxHoldMs, C.holdStepMs, C.defaultHoldMs);
}

/**
 * @returns {{key:string, label:string, description:string, toleranceCents:number, holdMs:number}}
 */
export function resolveStrictness(key, customTolerance, customHoldMs) {
  if (key === 'custom') {
    return {
      key,
      label: C.label,
      description: C.description,
      toleranceCents: cleanCustomTolerance(customTolerance),
      holdMs: cleanCustomHoldMs(customHoldMs),
    };
  }
  const k = STRICTNESS[key] ? key : PRACTICE.defaultStrictness;
  return { key: k, ...STRICTNESS[k] };
}

export function sameLevel(a, b) {
  return !!a && !!b && a.toleranceCents === b.toleranceCents && a.holdMs === b.holdMs;
}

/** e.g. "±50¢ · hold 0.75 s" */
export function describeLevel(level) {
  const s = level.holdMs / 1000;
  return `±${level.toleranceCents}¢ · hold ${Number.isInteger(s) ? s.toFixed(1) : String(s)} s`;
}
