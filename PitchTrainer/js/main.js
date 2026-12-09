// App wiring and state.
// Milestone 1: theme toggle, mic permission flow, level meter.
// Milestone 2: pitch detection, smoothing/gating, debug panel.
// Milestone 3: ball + track, target band, hold progress, hit feedback.
// Milestone 4: reference tone, single-note mode.
// Milestone 5: strictness levels (incl. custom), settings dialog.

import { Microphone, MicError, preflight, queryPermission } from './audio/mic.js';
import { PitchTracker } from './audio/tracker.js';
import { TonePlayer, TIMBRES, playChime } from './audio/tone.js';
import { getAudioContext, existingAudioContext } from './audio/context.js';
import { midiToDisplay, midiToFreq, midiToName, nearestNote, pitchClass, octaveOf } from './music/notes.js';
import { errorToTarget, HoldTracker } from './practice/scoring.js';
import {
  resolveStrictness, sameLevel, describeLevel, cleanCustomTolerance, cleanCustomHoldMs,
} from './practice/strictness.js';
import { BallView } from './ui/ball.js';
import { SettingsPanel } from './ui/settings.js';
import { TUNING, STRICTNESS, STRICTNESS_ORDER, CUSTOM_STRICTNESS, PRACTICE, BALL, TONE } from './config.js';
import { loadSettings, saveSettings, DEFAULT_SETTINGS } from './storage.js';

const $ = (sel) => document.querySelector(sel);

const els = {
  themeToggle: $('#theme-toggle'),
  settingsOpen: $('#settings-open'),
  settingsDialog: $('#settings-dialog'),
  strictnessOptions: $('#strictness-options'),
  strictnessDesc: $('#strictness-desc'),
  strictnessPending: $('#strictness-pending'),
  micStatus: $('#mic-status'),
  micStatusText: $('#mic-status .mic-status-text'),
  micToggle: $('#mic-toggle'),
  micToggleLabel: $('#mic-toggle .btn-label'),
  message: $('#mic-message'),
  meter: $('#level-meter'),
  meterValue: $('#meter-value'),
  meterHint: $('#meter-hint'),
  details: $('#mic-details'),
  practiceCard: $('.practice-card'),
  targetDown: $('#target-down'),
  targetUp: $('#target-up'),
  tnLetter: $('#target-note .tn-letter'),
  tnAcc: $('#target-note .tn-acc'),
  tnOct: $('#target-note .tn-oct'),
  targetHz: $('#target-hz'),
  canvas: $('#ball-canvas'),
  hint: $('#practice-hint'),
  hintIcon: $('#practice-hint .ph-icon'),
  hintText: $('#practice-hint .ph-text'),
  hearing: $('#hearing'),
  announce: $('#practice-announce'),
  statHits: $('#stat-hits'),
  statBand: $('#stat-band'),
  statAvg: $('#stat-avg'),
  pickNote: $('#pick-note'),
  pickOctave: $('#pick-octave'),
  playNote: $('#play-note'),
  debugPanel: $('#debug-panel'),
  dbg: {
    state: $('#dbg-state'),
    db: $('#dbg-db'),
    raw: $('#dbg-raw'),
    rawNote: $('#dbg-raw-note'),
    conf: $('#dbg-conf'),
    smooth: $('#dbg-smooth'),
    ms: $('#dbg-ms'),
    input: $('#dbg-input'),
    target: $('#dbg-target'),
    hold: $('#dbg-hold'),
    gates: $('#dbg-gates'),
  },
};

const settings = sanitizeSettings(loadSettings());

/**
 * Settings come from localStorage, which may hold values from an older version of the
 * app (or anything at all). Never trust them: fix anything invalid before use.
 */
function sanitizeSettings(s) {
  if (!['system', 'light', 'dark'].includes(s.theme)) s.theme = 'system';
  s.debug = s.debug === true;
  if (!STRICTNESS_ORDER.includes(s.strictness)) s.strictness = PRACTICE.defaultStrictness;
  s.customToleranceCents = cleanCustomTolerance(s.customToleranceCents);
  s.customHoldMs = cleanCustomHoldMs(s.customHoldMs);
  if (typeof s.chime !== 'boolean') s.chime = true;
  if (!Number.isInteger(s.targetMidi) || s.targetMidi < PRACTICE.targetMinMidi || s.targetMidi > PRACTICE.targetMaxMidi) {
    s.targetMidi = PRACTICE.defaultTargetMidi;
  }
  s.exactOctave = s.exactOctave === true;
  delete s.design; // design A was chosen; old key no longer used
  if (!TIMBRES[s.toneTimbre]) s.toneTimbre = TONE.defaultTimbre;
  if (typeof s.toneVolume !== 'number' || !(s.toneVolume >= 0 && s.toneVolume <= 1)) s.toneVolume = TONE.defaultVolume;
  if (typeof s.autoPlay !== 'boolean') s.autoPlay = true;
  s.continuousTone = s.continuousTone === true;
  return s;
}

const mic = new Microphone();
const tracker = new PitchTracker();
// The level actually used for scoring. A change chosen mid-attempt waits in
// pendingLevel and takes effect on the next note (spec §5).
let activeLevel = currentChoice();
let pendingLevel = null;

const hold = new HoldTracker(levelParams(activeLevel));
const ball = new BallView(els.canvas);
const tone = new TonePlayer(getAudioContext);

function currentChoice() {
  return resolveStrictness(settings.strictness, settings.customToleranceCents, settings.customHoldMs);
}

function levelParams(level) {
  return {
    toleranceCents: level.toleranceCents,
    holdMs: level.holdMs,
    hysteresisCents: PRACTICE.hysteresisCents(level.toleranceCents),
    drainRate: PRACTICE.drainRate,
    hitPauseMs: PRACTICE.hitPauseMs,
  };
}

// ---------- Theme ----------

const THEME_ORDER = ['system', 'light', 'dark'];
const THEME_INFO = {
  system: { icon: '◐', label: 'follow system' },
  light: { icon: '☀', label: 'light' },
  dark: { icon: '☾', label: 'dark' },
};

function applyTheme() {
  const t = settings.theme;
  if (t === 'light' || t === 'dark') document.documentElement.dataset.theme = t;
  else delete document.documentElement.dataset.theme;
  const info = THEME_INFO[t] || THEME_INFO.system;
  els.themeToggle.querySelector('.theme-icon').textContent = info.icon;
  els.themeToggle.setAttribute('aria-label', `Theme: ${info.label}. Click to change.`);
  els.themeToggle.title = `Theme: ${info.label}`;
  ball.refreshColors();
}

els.themeToggle.addEventListener('click', () => {
  const i = THEME_ORDER.indexOf(settings.theme);
  settings.theme = THEME_ORDER[(i + 1) % THEME_ORDER.length];
  saveSettings(settings);
  applyTheme();
});
window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => ball.refreshColors());

// ---------- Debug panel ----------

function applyDebug() {
  els.debugPanel.hidden = !settings.debug;
  els.dbg.gates.textContent =
    `vol ≥ ${TUNING.silenceDb} dB · conf ≥ ${TUNING.minConfidence} · ${TUNING.minFreq}–${TUNING.maxFreq} Hz`;
}

function toggleDebug() {
  settings.debug = !settings.debug;
  saveSettings(settings);
  applyDebug();
}

// Keyboard shortcuts: D = debug panel, P = play the reference note.
document.addEventListener('keydown', (e) => {
  if (e.metaKey || e.ctrlKey || e.altKey || e.repeat) return;
  if (settingsPanel && settingsPanel.isOpen) return;
  const tag = (e.target.tagName || '').toLowerCase();
  if (tag === 'input' || tag === 'textarea' || tag === 'select' || e.target.isContentEditable) return;
  const k = e.key.toLowerCase();
  if (k === 'd') toggleDebug();
  else if (k === 'p') playReference();
});

// ---------- Mic status + messages ----------

const ERROR_TEXT = {
  [MicError.INSECURE]: {
    title: 'This page needs a secure connection',
    body: 'Browsers only allow the microphone on https:// pages or on localhost. Open the app from a secure address and try again.',
  },
  [MicError.UNSUPPORTED]: {
    title: 'This browser can’t use the microphone here',
    body: 'Try a current version of Chrome, Safari, Firefox or Edge.',
  },
  [MicError.DENIED]: {
    title: 'Microphone access is blocked',
    body: 'No problem, you can turn it back on. Click the lock or site-settings icon next to the address bar, allow the microphone, then press Start again. On a phone, check your browser’s site settings too.',
  },
  [MicError.NO_DEVICE]: {
    title: 'No microphone found',
    body: 'Plug in a microphone or headset (or check that your built-in mic is enabled), then press Start again.',
  },
  [MicError.IN_USE]: {
    title: 'The microphone couldn’t start',
    body: 'Another app may be using it, or your system privacy settings may be blocking the browser. Close other apps that use the mic, check system settings, then try again.',
  },
  [MicError.ENDED]: {
    title: 'The microphone disconnected',
    body: 'It may have been unplugged or switched off. Reconnect it and press Start again.',
  },
  [MicError.UNKNOWN]: {
    title: 'Something went wrong starting the microphone',
    body: 'Please try again. If it keeps happening, reload the page.',
  },
  app: {
    title: 'The app didn’t load properly',
    body: 'Please reload the page. If this keeps happening, do a hard reload (Shift + reload button, or Cmd+Shift+R) to clear old cached files.',
  },
};

function showMessage(code, extra) {
  const t = ERROR_TEXT[code] || ERROR_TEXT[MicError.UNKNOWN];
  els.message.innerHTML = '';
  const h = document.createElement('strong');
  h.textContent = t.title;
  const p = document.createElement('p');
  p.textContent = t.body + (extra ? ` (${extra})` : '');
  els.message.append(h, p);
  els.message.hidden = false;
}

function clearMessage() {
  els.message.hidden = true;
  els.message.textContent = '';
}

/** state: 'off' | 'starting' | 'on' | 'error' */
function setMicState(state) {
  els.micStatus.dataset.state = state;
  els.micStatusText.textContent = {
    off: 'Mic off',
    starting: 'Starting…',
    on: 'Mic on',
    error: 'Mic problem',
  }[state];
  const on = state === 'on';
  els.micToggle.setAttribute('aria-pressed', String(on));
  els.micToggle.disabled = state === 'starting';
  els.micToggleLabel.textContent = on ? 'Stop microphone' : 'Start microphone';
  els.micToggle.classList.toggle('is-on', on);
}

// ---------- Level meter ----------

const METER = {
  minDb: -60,
  maxDb: 0,
  releasePerSec: 30,  // dB per second the bar falls (attack is instant)
  peakHoldMs: 800,
  peakFallPerSec: 20,
};

let displayDb = METER.minDb;
let peakDb = METER.minDb;
let peakHeldAt = 0;
let lastFrame = 0;
let rafId = 0;
let lastAriaUpdate = 0;
let lastMeterHint = '';

const dbToFrac = (db) =>
  Math.min(1, Math.max(0, (db - METER.minDb) / (METER.maxDb - METER.minDb)));

els.meter.style.setProperty('--threshold', dbToFrac(TUNING.silenceDb));

function setMeterHint(text) {
  if (text !== lastMeterHint) {
    els.meterHint.textContent = text;
    lastMeterHint = text;
  }
}

function renderMeter(db) {
  els.meter.style.setProperty('--level', dbToFrac(db));
  els.meter.style.setProperty('--peak', dbToFrac(peakDb));
  els.meter.dataset.active = String(db > TUNING.silenceDb);
}

function updateMeter(rawDb, now, dt) {
  const db = Math.max(METER.minDb, Math.min(METER.maxDb, Number.isFinite(rawDb) ? rawDb : METER.minDb));

  // Instant attack, smooth release.
  displayDb = db >= displayDb ? db : Math.max(db, displayDb - METER.releasePerSec * dt);

  if (displayDb >= peakDb) {
    peakDb = displayDb;
    peakHeldAt = now;
  } else if (now - peakHeldAt > METER.peakHoldMs) {
    peakDb = Math.max(displayDb, peakDb - METER.peakFallPerSec * dt);
  }

  renderMeter(displayDb);
  els.meterValue.textContent = `${Math.round(displayDb)} dB`;

  const heard = displayDb > TUNING.silenceDb;
  setMeterHint(
    displayDb > -6 ? 'Very loud. You can back off a little, or move away from the mic.'
      : heard ? 'I can hear you.'
      : 'Listening… hum or sing so the bar moves past the line.'
  );

  // Screen readers don't need 60 updates a second.
  if (now - lastAriaUpdate > 500) {
    lastAriaUpdate = now;
    const v = Math.round(displayDb);
    els.meter.setAttribute('aria-valuenow', String(v));
    els.meter.setAttribute('aria-valuetext', heard ? `${v} decibels, hearing you` : `${v} decibels, quiet`);
  }
}

function resetMeter() {
  displayDb = peakDb = METER.minDb;
  renderMeter(METER.minDb);
  els.meterValue.textContent = '–';
  els.meter.setAttribute('aria-valuenow', String(METER.minDb));
  els.meter.setAttribute('aria-valuetext', 'No input');
}

// ---------- Target ----------

function spokenNote(midi) {
  const d = midiToDisplay(midi);
  return `${d.letter}${d.accidental ? ' sharp' : ''} ${d.octave}`;
}

function applyTarget() {
  const t = settings.targetMidi;
  const d = midiToDisplay(t);
  els.tnLetter.textContent = d.letter;
  els.tnAcc.textContent = d.accidental;
  els.tnOct.textContent = d.octave;
  els.targetHz.textContent = `${Math.round(midiToFreq(t))} Hz`;
  els.targetDown.disabled = t <= PRACTICE.targetMinMidi;
  els.targetUp.disabled = t >= PRACTICE.targetMaxMidi;
  els.targetDown.setAttribute('aria-label', `Lower target note (now ${spokenNote(t)})`);
  els.targetUp.setAttribute('aria-label', `Raise target note (now ${spokenNote(t)})`);
  ball.setTargetLabel(`${d.letter}${d.accidental}`);
  els.pickNote.value = String(pitchClass(t));
  els.pickOctave.value = String(octaveOf(t));
  tone.setContinuousNote(t);
  hold.reset();
  applyPendingLevelIfIdle(); // a new note is a natural point to switch strictness
}

/** Change the target (from the steppers or pickers). Plays it if auto-play is on. */
function setTarget(midi) {
  const next = Math.max(PRACTICE.targetMinMidi, Math.min(PRACTICE.targetMaxMidi, midi));
  if (next === settings.targetMidi) { applyTarget(); return; }
  settings.targetMidi = next;
  saveSettings(settings);
  applyTarget();
  if (settings.autoPlay) playReference();
  if (!mic.running) ball.draw(performance.now());
}
els.targetDown.addEventListener('click', () => setTarget(settings.targetMidi - 1));
els.targetUp.addEventListener('click', () => setTarget(settings.targetMidi + 1));

const PICK_NAMES = ['C', 'C♯ / D♭', 'D', 'D♯ / E♭', 'E', 'F', 'F♯ / G♭', 'G', 'G♯ / A♭', 'A', 'A♯ / B♭', 'B'];

function buildPickers() {
  PICK_NAMES.forEach((name, pc) => els.pickNote.add(new Option(name, String(pc))));
  const lo = octaveOf(PRACTICE.targetMinMidi), hi = octaveOf(PRACTICE.targetMaxMidi);
  for (let o = lo; o <= hi; o++) els.pickOctave.add(new Option(String(o), String(o)));
  const fromPickers = () => setTarget((Number(els.pickOctave.value) + 1) * 12 + Number(els.pickNote.value));
  els.pickNote.addEventListener('change', fromPickers);
  els.pickOctave.addEventListener('change', fromPickers);
}

// ---------- Reference tone ----------

let playButtonTimer = 0;

/** Play the target note once. Listening pauses while it sounds (see frame()). */
function playReference() {
  const ms = tone.play(settings.targetMidi, { timbre: settings.toneTimbre, volume: settings.toneVolume });
  if (!ms) return;
  els.playNote.classList.add('is-playing');
  clearTimeout(playButtonTimer);
  playButtonTimer = setTimeout(() => els.playNote.classList.remove('is-playing'), ms);
}

els.playNote.addEventListener('click', playReference);

function syncContinuous() {
  if (settings.continuousTone && mic.running) {
    tone.startContinuous(settings.targetMidi, { timbre: settings.toneTimbre, volume: settings.toneVolume });
  } else {
    tone.stopContinuous();
  }
}

// ---------- Strictness ----------

function buildStrictnessControl() {
  for (const key of STRICTNESS_ORDER) {
    const label = key === 'custom' ? CUSTOM_STRICTNESS.label : STRICTNESS[key].label;
    const item = document.createElement('label');
    item.className = 'seg-item';
    item.innerHTML = `<input type="radio" name="strictness" value="${key}"><span>${label}</span>`;
    item.querySelector('input').addEventListener('change', (e) => {
      if (!e.target.checked) return;
      settings.strictness = key;
      saveSettings(settings);
      onStrictnessChoice();
    });
    els.strictnessOptions.append(item);
  }
}

/** Reflect the chosen level in the main-screen control and its description. */
function renderStrictnessControl() {
  els.strictnessOptions.querySelectorAll('input').forEach((r) => { r.checked = r.value === settings.strictness; });
  const choice = currentChoice();
  els.strictnessDesc.textContent = '';
  els.strictnessDesc.append(`${describeLevel(choice)} · ${choice.description}`);
  if (choice.key === 'custom') {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'link-button';
    b.textContent = 'Adjust';
    b.addEventListener('click', () => settingsPanel.open('[data-setting="customToleranceCents"]'));
    els.strictnessDesc.append(' ', b);
  }
}

/** Is someone partway through an attempt right now? */
function attemptInProgress() {
  return mic.running && (hold.phase === 'hit' || hold.progress > 0);
}

/** The user picked a different level (or changed custom values). */
function onStrictnessChoice() {
  renderStrictnessControl();
  const next = currentChoice();
  if (sameLevel(next, activeLevel)) {
    activeLevel = next; // same numbers (e.g. label only): nothing to wait for
    pendingLevel = null;
    renderActiveLevel();
  } else if (attemptInProgress()) {
    pendingLevel = next;
    els.strictnessPending.textContent = `${next.label} (${describeLevel(next)}) starts with the next note.`;
  } else {
    applyLevel(next);
  }
}

function applyLevel(level) {
  activeLevel = level;
  pendingLevel = null;
  hold.configure(levelParams(level));
  hold.reset();
  ball.setTolerance(level.toleranceCents);
  renderActiveLevel();
}

function renderActiveLevel() {
  els.statBand.textContent = `${activeLevel.label} · ${describeLevel(activeLevel)}`;
  els.strictnessPending.textContent = '';
}

/** Called between attempts: switch to a waiting level once nothing is in progress. */
function applyPendingLevelIfIdle() {
  if (pendingLevel && !attemptInProgress()) applyLevel(pendingLevel);
}

// ---------- Settings dialog ----------

let settingsPanel = null;

function onSettingChange(key, final) {
  switch (key) {
    case 'theme': applyTheme(); break;
    case 'debug': applyDebug(); break;
    case 'strictness':
    case 'customToleranceCents':
    case 'customHoldMs':
      onStrictnessChoice();
      break;
    case 'toneTimbre':
      if (tone.continuousOn) { tone.stopContinuous(); syncContinuous(); }
      playReference(); // let them hear the new sound
      break;
    case 'toneVolume':
      tone.setContinuousVolume(settings.toneVolume);
      if (final) playReference(); // preview the new level
      break;
    case 'continuousTone':
      if (settings.continuousTone && mic.running) getAudioContext(); // inside the gesture
      syncContinuous();
      break;
    default: break; // exactOctave, autoPlay, chime: read when used
  }
}

function resetSettings() {
  for (const k of Object.keys(settings)) delete settings[k];
  Object.assign(settings, sanitizeSettings(structuredClone(DEFAULT_SETTINGS)));
  saveSettings(settings);
  applyAll();
}

/** Push every setting into the UI and audio (used at start-up and after a reset). */
function applyAll() {
  applyTheme();
  applyDebug();
  renderStrictnessControl();
  applyLevel(currentChoice());
  applyTarget();
  syncContinuous();
}

// ---------- Practice feedback ----------

const HINTS = {
  off: { icon: '🎙', text: 'Start the microphone to begin.', dir: 'none' },
  quiet: { icon: '…', text: 'I can’t hear you. Sing or hum the target note.', dir: 'none' },
  unclear: { icon: '〰', text: 'I hear sound, but not a clear note. Try a steady “ooo” or “ahh”.', dir: 'none' },
  wayHigh: { icon: '⬇', text: 'Way too high, come down a lot.', dir: 'high' },
  high: { icon: '▼', text: 'Too high, come down.', dir: 'high' },
  low: { icon: '▲', text: 'Too low, go up.', dir: 'low' },
  wayLow: { icon: '⬆', text: 'Way too low, go up a lot.', dir: 'low' },
  in: { icon: '●', text: 'On target, hold it.', dir: 'in' },
  hit: { icon: '✓', text: 'Nice! You held it.', dir: 'hit' },
  listen: { icon: '🔊', text: 'Listen to the note…', dir: 'none' },
  yourTurn: { icon: '🎤', text: 'Your turn. Sing it back.', dir: 'none' },
};
const HINT_MIN_MS = 250;      // visual hint changes at most this often (except a hit)
const ANNOUNCE_STABLE_MS = 700;

let hintKey = '';
let hintChangedAt = 0;
let pendingAnnounce = null;
let pendingAnnounceAt = 0;
let lastAnnounced = '';
let lastHearingUpdate = 0;
let lastCents = 0;

function setHint(key, now, force = false) {
  if (key === hintKey) return;
  if (!force && now - hintChangedAt < HINT_MIN_MS) return;
  hintKey = key;
  hintChangedAt = now;
  const h = HINTS[key];
  els.hintIcon.textContent = h.icon;
  els.hintText.textContent = h.text;
  els.hint.dataset.dir = h.dir;
  pendingAnnounce = key;
  pendingAnnounceAt = now;
}

function announce(text) {
  els.announce.textContent = text;
  lastAnnounced = text;
}

function maybeAnnounce(now) {
  // Only announce a hint once it has been stable for a moment, so screen readers
  // aren't flooded while the ball wobbles near an edge.
  if (!pendingAnnounce || now - pendingAnnounceAt < ANNOUNCE_STABLE_MS) return;
  const text = HINTS[pendingAnnounce].text;
  pendingAnnounce = null;
  if (text !== lastAnnounced && hintKey !== 'hit') announce(text);
}

function updateHearing(frame, err, now) {
  if (now - lastHearingUpdate < 250) return;
  lastHearingUpdate = now;
  if (frame.state !== 'pitched') {
    els.hearing.innerHTML = '&nbsp;';
    return;
  }
  let text = `Hearing ${midiToName(Math.round(frame.midi)).replace('#', '♯')}`;
  if (err.octaves !== 0) {
    const n = Math.abs(err.octaves);
    text += ` · ${n === 1 ? 'an octave' : `${n} octaves`} ${err.octaves < 0 ? 'below' : 'above'} the written note, which counts`;
  }
  els.hearing.textContent = text;
}

function onHit(now) {
  const t = settings.targetMidi;
  if (settings.chime) playChime(existingAudioContext(), PRACTICE.chimeVolume);
  ball.burst(now);
  els.practiceCard.classList.remove('just-hit');
  void els.practiceCard.offsetWidth; // restart the CSS pulse
  els.practiceCard.classList.add('just-hit');
  els.statHits.textContent = String(hold.hits);
  const avg = hold.lastAttempt && hold.lastAttempt.avgAbsCents;
  els.statAvg.textContent = avg == null ? '–' : `${Math.round(avg)}¢`;
  announce(`Nice! You held ${spokenNote(t)}. ${hold.hits} ${hold.hits === 1 ? 'hit' : 'hits'}.`);
}

function updatePractice(frame, now, dtMs) {
  const pitched = frame.state === 'pitched';
  let err = pitched ? errorToTarget(frame.midi, settings.targetMidi, !settings.exactOctave) : null;
  if (err && !Number.isFinite(err.cents)) err = null; // never let NaN reach scoring or the ball
  const h = hold.update(err ? err.cents : null, dtMs);
  // While celebrating a hit, keep the ball where it scored instead of following the voice.
  if (err && h.phase !== 'hit') lastCents = err.cents;

  if (h.justHit) onHit(now);

  // Ball
  const mode = h.phase === 'hit' ? 'hit' : pitched ? 'active' : 'quiet';
  ball.setState({ mode, cents: lastCents, progress: h.progress, inBand: h.inBand });

  // Hint
  let key;
  if (h.phase === 'hit') key = 'hit';
  else if (frame.state === 'settling') key = hintKey; // a note is starting: don't flash a new hint
  else if (!pitched && frame.state === 'silent' && hintKey === 'yourTurn') key = 'yourTurn'; // still waiting for them
  else if (!pitched) key = frame.state === 'silent' ? 'quiet' : 'unclear';
  else if (h.inBand) key = 'in';
  else if (err.cents > BALL.rangeCents) key = 'wayHigh';
  else if (err.cents > 0) key = 'high';
  else if (err.cents < -BALL.rangeCents) key = 'wayLow';
  else key = 'low';
  setHint(key, now, key === 'hit');
  maybeAnnounce(now);

  if (err || !pitched) updateHearing(frame, err, now);
  els.practiceCard.dataset.state = mode;
  return { err, h };
}

function resetPracticeUI() {
  hold.reset();
  lastCents = 0;
  ball.setState({ mode: 'off', cents: 0, progress: 0, inBand: false });
  ball.draw(performance.now());
  hintKey = '';
  setHint('off', performance.now(), true);
  pendingAnnounce = null;
  els.hearing.innerHTML = '&nbsp;';
  els.practiceCard.dataset.state = 'off';
}

// ---------- Debug readout ----------

let lastDebugUpdate = 0;

function renderDebug(frame, practice, now, toneBlocking = false) {
  if (els.debugPanel.hidden || now - lastDebugUpdate < 80) return;
  lastDebugUpdate = now;
  const { dbg } = els;
  dbg.state.textContent = frame.state + (frame.held ? ' (held)' : '') + (toneBlocking ? ' · paused for tone' : '');
  dbg.db.textContent = Number.isFinite(frame.db) ? `${frame.db.toFixed(1)} dB` : '−∞ dB';
  if (frame.raw.freq > 0) {
    const nn = nearestNote(frame.raw.freq);
    dbg.raw.textContent = `${frame.raw.freq.toFixed(2)} Hz`;
    dbg.rawNote.textContent = `${midiToName(nn.midi)} ${nn.cents >= 0 ? '+' : ''}${nn.cents.toFixed(1)}¢`;
  } else {
    dbg.raw.textContent = '–';
    dbg.rawNote.textContent = '–';
  }
  dbg.conf.textContent = frame.raw.confidence ? frame.raw.confidence.toFixed(3) : '–';
  if (frame.midi !== null) {
    const n = Math.round(frame.midi);
    const c = (frame.midi - n) * 100;
    dbg.smooth.textContent = `${midiToFreq(frame.midi).toFixed(2)} Hz · ${midiToName(n)} ${c >= 0 ? '+' : ''}${c.toFixed(1)}¢`;
  } else {
    dbg.smooth.textContent = '–';
  }
  dbg.ms.textContent = frame.detectMs ? `${frame.detectMs.toFixed(2)} ms` : '–';
  dbg.input.textContent = `${mic.sampleRate} Hz · ${mic.buffer ? mic.buffer.length : 0} samples`;
  const { err, h } = practice;
  dbg.target.textContent = err
    ? `${err.cents >= 0 ? '+' : ''}${err.cents.toFixed(1)}¢${err.octaves ? ` (oct ${err.octaves > 0 ? '+' : ''}${err.octaves})` : ''}`
    : '–';
  dbg.hold.textContent = `${h.phase} · ${Math.round(h.progress * 100)}% · ${h.inBand ? 'in band' : 'out'}`;
}

function clearDebug() {
  for (const k of ['state', 'db', 'raw', 'rawNote', 'conf', 'smooth', 'ms', 'input', 'target', 'hold']) {
    els.dbg[k].textContent = k === 'state' ? 'mic off' : '–';
  }
}

// ---------- Main loop ----------

function frame(now) {
  rafId = requestAnimationFrame(frame);
  const buf = mic.read();
  if (!buf) return;

  const dtMs = lastFrame ? Math.min(100, now - lastFrame) : 0;
  lastFrame = now;

  const result = tracker.process(buf, mic.sampleRate, now);
  updateMeter(result.db, now, dtMs / 1000);

  // While a reference tone plays through speakers the mic hears it too, so ignore
  // the mic until it (and its echo) has finished. Headphone users who chose the
  // continuous tone are trusted not to have this problem.
  const blocking = tone.isOneShotSounding() && !settings.continuousTone;
  let practice;
  if (blocking) {
    practice = pausePractice(now, 'listen');
  } else if (toneWasBlocking) {
    tracker.reset(); // drop anything the smoother picked up from the tone
    practice = pausePractice(now, 'yourTurn');
  } else {
    practice = updatePractice(result, now, dtMs);
  }
  toneWasBlocking = blocking;
  applyPendingLevelIfIdle();

  ball.draw(now);
  renderDebug(result, practice, now, blocking);
}

let toneWasBlocking = false;

/** Listening is paused (reference tone playing): idle ball, hold progress kept as is. */
function pausePractice(now, key) {
  ball.setState({ mode: 'quiet', progress: hold.progress, inBand: false });
  els.hearing.innerHTML = '&nbsp;';
  setHint(key, now, true);
  maybeAnnounce(now);
  els.practiceCard.dataset.state = 'quiet';
  return { err: null, h: { phase: hold.phase, progress: hold.progress, inBand: false } };
}

// ---------- Start / stop ----------

async function startMic() {
  clearMessage();
  setMicState('starting');
  setMeterHint('Waiting for permission… your browser may ask to use the microphone.');
  try {
    await mic.start();
  } catch (err) {
    setMicState('error');
    showMessage(err.code || MicError.UNKNOWN, err.cause && err.cause.name);
    setMeterHint('Microphone is off.');
    if (!err.code || err.code === MicError.UNKNOWN) console.warn('Mic start failed:', err.cause || err);
    return;
  }
  setMicState('on');
  els.details.textContent = `${mic.deviceLabel || 'Microphone'} · ${mic.sampleRate.toLocaleString()} Hz`;
  els.details.hidden = false;
  tracker.reset();
  hold.reset();
  lastFrame = 0;
  hintKey = '';
  setHint('quiet', performance.now(), true);
  toneWasBlocking = false;
  syncContinuous();
  if (settings.autoPlay && !settings.continuousTone) playReference();
  rafId = requestAnimationFrame(frame);
}

function stopAll() {
  cancelAnimationFrame(rafId);
  lastFrame = 0;
  tone.stopContinuous();
  toneWasBlocking = false;
  resetMeter();
  setMeterHint('Microphone is off.');
  els.details.hidden = true;
  tracker.reset();
  clearDebug();
  resetPracticeUI();
}

function stopMic() {
  mic.stop();
  stopAll();
  setMicState('off');
}

mic.onEnded = (code) => {
  stopAll();
  setMicState('error');
  showMessage(code);
};

els.micToggle.addEventListener('click', () => {
  if (mic.running) stopMic();
  else startMic();
});

// ---------- Init ----------

async function init() {
  buildPickers();
  buildStrictnessControl();
  settingsPanel = new SettingsPanel({
    dialog: els.settingsDialog,
    settings,
    save: saveSettings,
    onChange: onSettingChange,
    onReset: resetSettings,
  });
  els.settingsOpen.addEventListener('click', () => settingsPanel.open());
  applyAll();
  setMicState('off');
  stopAll();

  // Show problems we can detect before the user even clicks.
  const pre = preflight();
  if (pre) {
    setMicState('error');
    showMessage(pre);
    els.micToggle.disabled = true;
    return;
  }
  if ((await queryPermission()) === 'denied') {
    showMessage(MicError.DENIED);
  }
}

init().catch((err) => {
  console.error('Pitch Trainer failed to start:', err);
  showMessage('app', err && err.message);
});
