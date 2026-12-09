// Note <-> MIDI <-> frequency conversions and note-name parsing. Pure functions.

export const A4_HZ = 440;

const SHARP_NAMES = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
const LETTER_PC = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 };

/** MIDI number (may be fractional) for a frequency. */
export function freqToMidi(f) {
  return 69 + 12 * Math.log2(f / A4_HZ);
}

/** Frequency for a MIDI number (may be fractional). */
export function midiToFreq(midi) {
  return A4_HZ * Math.pow(2, (midi - 69) / 12);
}

/** Cents from target to sung. Positive = sharp (too high), negative = flat (too low). */
export function centsOff(fSung, fTarget) {
  return 1200 * Math.log2(fSung / fTarget);
}

/** Pitch class 0..11 (C = 0) of an integer MIDI note. */
export function pitchClass(midi) {
  return ((Math.round(midi) % 12) + 12) % 12;
}

/** Octave number in scientific pitch notation (MIDI 60 = C4). */
export function octaveOf(midi) {
  return Math.floor(Math.round(midi) / 12) - 1;
}

/** "C#4"-style name using ASCII sharps. */
export function midiToName(midi) {
  const m = Math.round(midi);
  return SHARP_NAMES[pitchClass(m)] + octaveOf(m);
}

/** Display name with a real sharp sign, split into parts for styling. */
export function midiToDisplay(midi) {
  const m = Math.round(midi);
  const name = SHARP_NAMES[pitchClass(m)];
  return { letter: name[0], accidental: name.length > 1 ? '♯' : '', octave: octaveOf(m) };
}

/**
 * Parse a note string like "C4", "c#4", "Bb3", "F♯2", "Eb-1". Returns the MIDI number,
 * or null if the text isn't a valid note. Octave is required.
 */
export function parseNote(text) {
  if (typeof text !== 'string') return null;
  const m = /^\s*([A-Ga-g])\s*(##|bb|#|b|♯|♭|x)?\s*(-?\d{1,2})\s*$/.exec(text);
  if (!m) return null;
  let pc = LETTER_PC[m[1].toUpperCase()];
  const acc = m[2] || '';
  if (acc === '#' || acc === '♯') pc += 1;
  else if (acc === 'b' || acc === '♭') pc -= 1;
  else if (acc === '##' || acc === 'x') pc += 2;
  else if (acc === 'bb') pc -= 2;
  const octave = parseInt(m[3], 10);
  const midi = (octave + 1) * 12 + pc;
  if (midi < 0 || midi > 127) return null;
  return midi;
}

/** Nearest equal-tempered note to a frequency, and how far off it is. */
export function nearestNote(f) {
  const exact = freqToMidi(f);
  const midi = Math.round(exact);
  return { midi, cents: (exact - midi) * 100 };
}
