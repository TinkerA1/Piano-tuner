// Microphone access + AnalyserNode setup.
// The mic is never connected to the speakers, and audio never leaves the page.

import { TUNING } from '../config.js';
import { getAudioContext } from './context.js';

/** Error codes the UI knows how to explain. */
export const MicError = {
  INSECURE: 'insecure',        // page not on https or localhost
  UNSUPPORTED: 'unsupported',  // browser lacks getUserMedia / Web Audio
  DENIED: 'denied',            // user or browser blocked permission
  NO_DEVICE: 'no-device',      // no microphone found
  IN_USE: 'in-use',            // hardware busy or OS-level block
  ENDED: 'ended',              // mic unplugged / track stopped while running
  UNKNOWN: 'unknown',
};

export class MicAccessError extends Error {
  constructor(code, cause) {
    super(code);
    this.code = code;
    this.cause = cause;
  }
}

/** Checks we can do before asking for permission. Returns an error code or null. */
export function preflight() {
  if (!window.isSecureContext) return MicError.INSECURE;
  if (!navigator.mediaDevices || typeof navigator.mediaDevices.getUserMedia !== 'function') {
    return MicError.UNSUPPORTED;
  }
  if (!(window.AudioContext || window.webkitAudioContext)) return MicError.UNSUPPORTED;
  return null;
}

/** Best-effort read of the stored permission state ('granted' | 'denied' | 'prompt' | null). */
export async function queryPermission() {
  try {
    const status = await navigator.permissions.query({ name: 'microphone' });
    return status.state;
  } catch {
    return null; // Not supported in every browser (e.g. some Firefox versions).
  }
}

function mapGetUserMediaError(err) {
  switch (err && err.name) {
    case 'NotAllowedError':
    case 'SecurityError':
    case 'PermissionDeniedError':
      return MicError.DENIED;
    case 'NotFoundError':
    case 'DevicesNotFoundError':
    case 'OverconstrainedError':
      return MicError.NO_DEVICE;
    case 'NotReadableError':
    case 'TrackStartError':
    case 'AbortError':
      return MicError.IN_USE;
    default:
      return MicError.UNKNOWN;
  }
}

export class Microphone {
  constructor() {
    this.ctx = null;
    this.stream = null;
    this.source = null;
    this.analyser = null;
    this.buffer = null;
    this.onEnded = null; // callback(code) when the mic disappears mid-session
  }

  get running() {
    return !!this.stream;
  }

  get sampleRate() {
    return this.ctx ? this.ctx.sampleRate : 0;
  }

  /** Must be called from a user gesture (click/tap) so Safari lets audio start. */
  async start() {
    const pre = preflight();
    if (pre) throw new MicAccessError(pre);

    // Create/resume the shared AudioContext synchronously inside the gesture.
    this.ctx = getAudioContext();

    let stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({
        audio: {
          // Browser voice processing distorts pitch and level; turn it off.
          echoCancellation: false,
          noiseSuppression: false,
          autoGainControl: false,
        },
        video: false,
      });
    } catch (err) {
      throw new MicAccessError(mapGetUserMediaError(err), err);
    }
    // getUserMedia's permission prompt can outlast the click's gesture window; try again.
    if (this.ctx.state !== 'running') this.ctx.resume().catch(() => {});

    this.stream = stream;
    this.source = this.ctx.createMediaStreamSource(stream);
    this.analyser = this.ctx.createAnalyser();
    this.analyser.fftSize = TUNING.fftSizeFor(this.ctx.sampleRate);
    this.analyser.smoothingTimeConstant = 0;
    this.source.connect(this.analyser); // deliberately NOT connected to destination
    this.buffer = new Float32Array(this.analyser.fftSize);

    const [track] = stream.getAudioTracks();
    this.deviceLabel = track ? track.label : '';
    if (track) {
      track.addEventListener('ended', () => {
        this.stop();
        if (this.onEnded) this.onEnded(MicError.ENDED);
      });
    }
  }

  stop() {
    if (this.stream) this.stream.getTracks().forEach((t) => t.stop());
    if (this.source) this.source.disconnect();
    this.stream = null;
    this.source = null;
    this.analyser = null;
    // The shared AudioContext stays running: reference tones still use it with the mic off.
  }

  /** Fills and returns the latest time-domain buffer, or null if not running. */
  read() {
    if (!this.analyser) return null;
    this.analyser.getFloatTimeDomainData(this.buffer);
    return this.buffer;
  }
}

/** RMS level of a buffer in dBFS (−Infinity for pure silence). */
export function rmsDb(buf) {
  let sum = 0;
  for (let i = 0; i < buf.length; i++) sum += buf[i] * buf[i];
  const rms = Math.sqrt(sum / buf.length);
  return 20 * Math.log10(rms);
}
