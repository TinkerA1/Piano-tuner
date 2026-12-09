// One shared AudioContext for the whole app (mic analysis, reference tones, chime).
// Browsers only let audio start from a user gesture, so call getAudioContext()
// synchronously inside a click/tap handler the first time.

let ctx = null;

export function getAudioContext() {
  const Ctx = window.AudioContext || window.webkitAudioContext;
  if (!Ctx) return null;
  if (!ctx || ctx.state === 'closed') ctx = new Ctx({ latencyHint: 'interactive' });
  // Don't await: some browsers never settle this promise if they consider the
  // gesture expired, which would leave callers stuck.
  if (ctx.state !== 'running') ctx.resume().catch(() => {});
  return ctx;
}

/** The context if it already exists, without creating one. */
export function existingAudioContext() {
  return ctx;
}
