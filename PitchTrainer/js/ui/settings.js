// Settings dialog. Controls are plain HTML with data attributes:
//   data-setting="key"          bind this input to settings[key]
//   data-type="number"          store the value as a number
//   data-value-for="key"        show the formatted current value of settings[key]
//   data-show-if="key=value"    only visible when the condition holds (also "key!=value")
//   data-warn-if="key"          gets .is-warning while settings[key] is truthy
// Changes apply immediately (no Save button); the app reacts via onChange(key, final).

import { STRICTNESS, STRICTNESS_ORDER, CUSTOM_STRICTNESS as C } from '../config.js';
import { TIMBRES } from '../audio/tone.js';

const FORMAT = {
  customToleranceCents: (v) => `±${v}¢`,
  customHoldMs: (v) => `${(v / 1000).toFixed(2).replace(/0$/, '')} s`,
  toneVolume: (v) => `${Math.round(v * 100)}%`,
};

export class SettingsPanel {
  /**
   * @param {object} o
   * @param {HTMLDialogElement} o.dialog
   * @param {object} o.settings     the live settings object (mutated in place)
   * @param {(s:object) => void} o.save
   * @param {(key:string, final:boolean) => void} o.onChange
   * @param {() => void} o.onReset
   */
  constructor({ dialog, settings, save, onChange, onReset }) {
    this.dialog = dialog;
    this.settings = settings;
    this.save = save;
    this.onChange = onChange;
    this.inputs = [...dialog.querySelectorAll('[data-setting]')];

    this.buildOptions();
    for (const el of this.inputs) this.bind(el);

    dialog.querySelectorAll('[data-close]').forEach((b) => b.addEventListener('click', () => this.close()));
    // Click on the backdrop (outside the panel) closes it.
    dialog.addEventListener('click', (e) => { if (e.target === dialog) this.close(); });
    dialog.addEventListener('close', () => { if (this.returnFocus) this.returnFocus.focus(); });

    dialog.querySelector('#settings-reset').addEventListener('click', () => {
      // eslint-disable-next-line no-alert
      if (window.confirm('Reset all settings to their defaults? (This does not affect anything else.)')) {
        onReset();
        this.sync();
      }
    });
  }

  buildOptions() {
    const strictSel = this.dialog.querySelector('#set-strictness');
    for (const key of STRICTNESS_ORDER) {
      const s = key === 'custom' ? C : STRICTNESS[key];
      const extra = key === 'custom' ? '' : ` (±${s.toleranceCents}¢)`;
      strictSel.add(new Option(`${s.label}${extra}`, key));
    }
    const timbreSel = this.dialog.querySelector('#set-timbre');
    for (const [key, label] of Object.entries(TIMBRES)) timbreSel.add(new Option(label, key));

    const tol = this.dialog.querySelector('[data-setting="customToleranceCents"]');
    Object.assign(tol, { min: C.minTolerance, max: C.maxTolerance, step: C.toleranceStep });
    const hold = this.dialog.querySelector('[data-setting="customHoldMs"]');
    Object.assign(hold, { min: C.minHoldMs, max: C.maxHoldMs, step: C.holdStepMs });
  }

  bind(el) {
    const key = el.dataset.setting;
    const read = () => {
      if (el.type === 'checkbox') return el.checked;
      if (el.dataset.type === 'number') return Number(el.value);
      return el.value;
    };

    if (el.type === 'range') {
      el.addEventListener('input', () => {
        this.settings[key] = read();
        this.updateDerived();
        this.onChange(key, false);
      });
      el.addEventListener('change', () => {
        this.save(this.settings);
        this.onChange(key, true);
      });
      return;
    }

    el.addEventListener('change', () => {
      if (el.type === 'radio' && !el.checked) return;
      this.settings[key] = read();
      this.save(this.settings);
      this.updateDerived();
      this.onChange(key, true);
    });
  }

  /** Copy the current settings into every control. */
  sync() {
    for (const el of this.inputs) {
      const v = this.settings[el.dataset.setting];
      if (el.type === 'checkbox') el.checked = !!v;
      else if (el.type === 'radio') el.checked = el.value === v;
      else el.value = String(v);
    }
    this.updateDerived();
  }

  /** Value labels, conditional visibility and warnings. */
  updateDerived() {
    const s = this.settings;
    this.dialog.querySelectorAll('[data-value-for]').forEach((el) => {
      const key = el.dataset.valueFor;
      el.textContent = FORMAT[key] ? FORMAT[key](s[key]) : String(s[key]);
    });
    this.dialog.querySelectorAll('[data-show-if]').forEach((el) => {
      const m = /^(\w+)(!?=)(.*)$/.exec(el.dataset.showIf);
      if (!m) return;
      const eq = String(s[m[1]]) === m[3];
      el.hidden = m[2] === '=' ? !eq : eq;
    });
    this.dialog.querySelectorAll('[data-warn-if]').forEach((el) => {
      el.classList.toggle('is-warning', !!s[el.dataset.warnIf]);
    });
  }

  /** Open the dialog, optionally focusing a specific control. */
  open(focusSelector) {
    this.returnFocus = document.activeElement;
    this.sync();
    this.dialog.showModal();
    if (focusSelector) {
      const el = this.dialog.querySelector(focusSelector);
      if (el) el.focus();
    }
  }

  close() {
    if (this.dialog.open) this.dialog.close();
  }

  get isOpen() {
    return this.dialog.open;
  }
}
