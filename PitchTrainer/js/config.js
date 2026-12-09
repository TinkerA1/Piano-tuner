// Tunable constants for audio input and pitch detection, kept in one place.
// Values marked [VERIFY] need tuning with real voices and microphones.

export const TUNING = {
  // --- Input ---
  // Samples per analysis frame. Larger = catches lower voices, but adds lag.
  // Chosen per sample rate so a frame is ~85 ms. [VERIFY latency feels OK]
  fftSizeFor: (sampleRate) => (sampleRate > 50000 ? 8192 : 4096),
  // Below this RMS level (dBFS) input counts as silence. Raise it if room noise
  // registers; lower it if quiet humming is missed. [VERIFY]
  silenceDb: -45,

  // --- Detector (YIN) ---
  minFreq: 60,     // Hz [VERIFY]
  maxFreq: 1100,   // Hz [VERIFY]
  yinThreshold: 0.15, // lower = stricter about what counts as a clear pitch
  // Samples in the YIN integration window. Longer = steadier low notes in noise,
  // CPU cost scales with it. Capped by the frame size minus the longest period.
  maxWindow: 3072,

  // --- Gating ---
  // Frames with confidence below this are ignored (0..1, 1 = perfect periodicity). [VERIFY]
  minConfidence: 0.9,
  // A new sound must hold a clear pitch this long before it's shown, so clicks,
  // coughs and short background sounds don't register.
  onsetMs: 100,
  // Keep showing the last pitch this long after the signal drops out, to avoid flicker.
  holdLastMs: 250,

  // --- Smoothing (on the MIDI-number scale, so it behaves the same at all pitches) ---
  medianSize: 7,        // frames in the median filter (removes one-off octave glitches)
  smoothingMs: 200,     // exponential smoothing time constant; higher = calmer but laggier [VERIFY]
  snapSemitones: 1.0,   // jumps bigger than this skip the easing and snap immediately

  // --- Readout display ---
  inTuneCents: 10,      // "Right on the note" within this many cents (display only)
  centsStep: 5,         // cents readout is rounded to this step so the number doesn't flicker
  textUpdateMs: 200,    // the cents text changes at most this often
};

// Strictness presets: tolerance window (± cents) and how long to stay inside it.
// [VERIFY with real singers: tight windows may be hard because of vibrato and mic noise]
export const STRICTNESS = {
  beginner: { label: 'Beginner', toleranceCents: 100, holdMs: 500, description: 'Get in the neighborhood' },
  easy: { label: 'Easy', toleranceCents: 50, holdMs: 750, description: 'Close enough to sound right' },
  medium: { label: 'Medium', toleranceCents: 25, holdMs: 1000, description: 'Solid accuracy' },
  strict: { label: 'Strict', toleranceCents: 10, holdMs: 1000, description: 'Precise, like tuner-level' },
};

export const STRICTNESS_ORDER = ['beginner', 'easy', 'medium', 'strict', 'custom'];

// "Custom" strictness: user-chosen tolerance and hold time, within these limits.
export const CUSTOM_STRICTNESS = {
  label: 'Custom',
  description: 'Your own tolerance and hold time',
  minTolerance: 5, maxTolerance: 150, toleranceStep: 5, defaultTolerance: 30,
  minHoldMs: 250, maxHoldMs: 3000, holdStepMs: 50, defaultHoldMs: 1000,
};

export const PRACTICE = {
  defaultStrictness: 'easy',
  defaultTargetMidi: 57,   // A3
  targetMinMidi: 36,       // C2  (temporary picker limits until range finder exists)
  targetMaxMidi: 83,       // B5
  // Once inside the band, you only count as leaving when this much further out,
  // so wobbling right on the edge doesn't flicker in and out.
  hysteresisCents: (tol) => Math.max(3, tol * 0.1),
  // Leaving the band drains hold progress this many times faster than it fills
  // (gentler than resetting to zero).
  drainRate: 2,
  hitPauseMs: 1600,        // celebrate this long before the next attempt starts
  chimeVolume: 0.12,
};

// Reference tone. [VERIFY loudness and the piano-like timbre on real speakers/headphones]
export const TONE = {
  defaultTimbre: 'soft',   // 'soft' (filtered triangle) | 'pure' (sine) | 'piano' (synthesized)
  defaultVolume: 0.6,      // slider value 0..1 (mapped to gain with a square curve)
  maxGain: 0.4,            // gain at volume 1
  continuousScale: 0.6,    // continuous drone plays this much quieter than a one-shot
  durationMs: 1600,        // length of a one-shot reference tone
  attackMs: 40,            // fade-in (no clicks)
  releaseMs: 180,          // fade-out (no clicks)
  // After a one-shot tone, keep ignoring the mic this long (speaker echo / room decay).
  listenTailMs: 250,
};

export const BALL = {
  // Hints say "way too high/low" beyond this many cents.
  rangeCents: 300,
  // The track zooms with strictness so the band stays visible: it shows
  // ± (tolerance × zoomFactor) cents, kept between these limits. Beyond it the ball
  // pins to the edge with an arrow.
  zoomFactor: 5,
  minRangeCents: 100,
  maxRangeCents: 300,
  easeMs: 60,              // extra visual easing on top of pitch smoothing (off with reduced motion)
  burstMs: 700,
};
