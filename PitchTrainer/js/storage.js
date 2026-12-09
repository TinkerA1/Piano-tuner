// Small localStorage wrapper. Every access is guarded: storage can be
// unavailable (private mode, blocked site data) and the app must still work.

const PREFIX = 'pitchTrainer.';

export function load(key, fallback) {
  try {
    const raw = localStorage.getItem(PREFIX + key);
    return raw == null ? fallback : JSON.parse(raw);
  } catch {
    return fallback;
  }
}

export function save(key, value) {
  try {
    localStorage.setItem(PREFIX + key, JSON.stringify(value));
    return true;
  } catch {
    return false;
  }
}

export function remove(key) {
  try {
    localStorage.removeItem(PREFIX + key);
  } catch { /* ignore */ }
}

// Settings are one object, merged over defaults so new keys appear automatically.
export const DEFAULT_SETTINGS = {
  theme: 'system', // 'system' | 'light' | 'dark'
  debug: false,    // show the detector debug panel
  targetMidi: 57,  // A3
  strictness: 'easy',
  exactOctave: false, // false = any octave of the target counts
  toneTimbre: 'soft',
  toneVolume: 0.6,     // 0..1
  autoPlay: true,      // play the reference when the note changes / mic starts
  continuousTone: false, // keep the reference playing while singing (headphones)
  customToleranceCents: 30, // used when strictness is 'custom'
  customHoldMs: 1000,
  chime: true,         // play a chime on a hit
};

export function loadSettings() {
  const stored = load('settings', {});
  return { ...DEFAULT_SETTINGS, ...(stored && typeof stored === 'object' ? stored : {}) };
}

export function saveSettings(settings) {
  return save('settings', settings);
}
