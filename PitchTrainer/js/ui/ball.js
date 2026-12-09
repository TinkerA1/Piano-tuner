// Ball + track rendering on a 2D canvas.
// Vertical position = cents error to the target (up = too high). The target band's
// height equals the strictness tolerance. Colors come from CSS custom properties so
// light/dark themes just work.

import { BALL } from '../config.js';

const TAU = Math.PI * 2;

export class BallView {
  constructor(canvas) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.tolerance = 50;
    this.range = BALL.maxRangeCents; // ± cents shown on the track (set by setTolerance)
    this.targetLabel = '';
    this.state = { mode: 'off', cents: 0, progress: 0, inBand: false };
    this.displayCents = 0;
    this.lastDraw = 0;
    this.burstStart = -Infinity;
    this.colors = {};

    this.motionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
    this.reducedMotion = this.motionQuery.matches;
    this.motionQuery.addEventListener('change', (e) => { this.reducedMotion = e.matches; });

    this.resizeObserver = new ResizeObserver(() => this.resize());
    this.resizeObserver.observe(canvas);
    this.resize();
    this.refreshColors();
  }

  resize() {
    const rect = this.canvas.getBoundingClientRect();
    const dpr = window.devicePixelRatio || 1;
    this.w = Math.max(1, rect.width);
    this.h = Math.max(1, rect.height);
    this.canvas.width = Math.round(this.w * dpr);
    this.canvas.height = Math.round(this.h * dpr);
    this.ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    this.draw(performance.now());
  }

  /** Re-read theme colors (call after theme changes). */
  refreshColors() {
    const cs = getComputedStyle(this.canvas);
    const v = (name) => cs.getPropertyValue(name).trim();
    this.colors = {
      track: v('--track-bg'),
      grid: v('--track-grid'),
      bandFill: v('--band-fill'),
      bandEdge: v('--band-edge'),
      muted: v('--text-muted'),
      surface: v('--surface'),
      ballOut: v('--ball-out'),
      ballIn: v('--ball-in'),
      ballIdle: v('--ball-idle'),
      ringBg: v('--ring-bg'),
      font: cs.fontFamily,
    };
    this.draw(performance.now());
  }

  setTolerance(c) {
    this.tolerance = c;
    this.range = Math.min(BALL.maxRangeCents, Math.max(BALL.minRangeCents, c * BALL.zoomFactor));
    this.draw(performance.now());
  }
  setTargetLabel(t) { this.targetLabel = t; this.draw(performance.now()); }

  /**
   * @param {object} s
   * @param {'off'|'quiet'|'active'|'hit'} s.mode
   * @param {number} s.cents error to target (used when active/hit)
   * @param {number} s.progress hold progress 0..1
   * @param {boolean} s.inBand
   */
  setState(s) {
    this.state = { ...this.state, ...s };
    if (!Number.isFinite(this.state.cents)) this.state.cents = 0;
  }

  burst(now) { this.burstStart = now; }

  // ---------- geometry ----------

  geometry() {
    const pad = 30;
    const top = pad;
    const bottom = this.h - pad;
    const cy = (top + bottom) / 2;
    const half = (bottom - top) / 2;
    const cx = this.w / 2;
    const trackW = Math.min(140, this.w * 0.5);
    const r = Math.max(14, Math.min(22, this.h / 18));
    return { top, bottom, cy, half, cx, trackW, r };
  }

  yFor(cents, g) {
    const R = this.range;
    const c = Math.max(-R, Math.min(R, cents));
    // Keep the whole ball inside the track at the extremes.
    return g.cy - (c / R) * (g.half - g.r - 4);
  }

  // ---------- drawing ----------

  draw(now) {
    const { ctx } = this;
    const g = this.geometry();
    const dt = this.lastDraw ? Math.min(100, now - this.lastDraw) : 0;
    this.lastDraw = now;

    // Visual easing on top of pitch smoothing (skipped with reduced motion).
    const target = this.state.cents || 0;
    if (this.reducedMotion || !dt || !Number.isFinite(this.displayCents)) this.displayCents = target;
    else this.displayCents += (target - this.displayCents) * (1 - Math.exp(-dt / BALL.easeMs));

    ctx.clearRect(0, 0, this.w, this.h);
    this.drawTrack(g);
    this.drawBand(g);
    this.drawLabels(g);
    this.drawBall(g, now);
  }

  roundRect(x, y, w, h, r) {
    const { ctx } = this;
    ctx.beginPath();
    if (ctx.roundRect) ctx.roundRect(x, y, w, h, r);
    else ctx.rect(x, y, w, h);
  }

  drawTrack(g) {
    const { ctx, colors } = this;
    const x = g.cx - g.trackW / 2;
    ctx.fillStyle = colors.track;
    this.roundRect(x, g.top, g.trackW, g.bottom - g.top, g.trackW / 2.6);
    ctx.fill();

    // Grid lines: every semitone (100¢), or every 25¢ when zoomed in
    ctx.strokeStyle = colors.grid;
    ctx.lineWidth = 1;
    const step = this.range <= 150 ? 25 : 100;
    for (let c = -Math.floor(this.range / step) * step; c <= this.range; c += step) {
      if (c === 0 || Math.abs(c) >= this.range) continue;
      const y = Math.round(this.yFor(c, g)) + 0.5;
      ctx.beginPath();
      ctx.moveTo(x + 14, y);
      ctx.lineTo(x + g.trackW - 14, y);
      ctx.stroke();
    }
  }

  drawBand(g) {
    const { ctx, colors } = this;
    const yTop = this.yFor(this.tolerance, g);
    const yBot = this.yFor(-this.tolerance, g);
    const x = g.cx - g.trackW / 2;
    const h = Math.max(4, yBot - yTop);
    const y = (yTop + yBot) / 2 - h / 2;

    ctx.fillStyle = colors.bandFill;
    this.roundRect(x, y, g.trackW, h, Math.min(10, h / 2));
    ctx.fill();

    ctx.strokeStyle = colors.bandEdge;
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(x, y); ctx.lineTo(x + g.trackW, y);
    ctx.moveTo(x, y + h); ctx.lineTo(x + g.trackW, y + h);
    ctx.stroke();

    // Center line
    ctx.globalAlpha = 0.5;
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(x + 6, Math.round(g.cy) + 0.5);
    ctx.lineTo(x + g.trackW - 6, Math.round(g.cy) + 0.5);
    ctx.stroke();
    ctx.globalAlpha = 1;
  }

  drawLabels(g) {
    const { ctx, colors } = this;
    const right = g.cx + g.trackW / 2 + 12;
    const left = g.cx - g.trackW / 2 - 12;
    ctx.textBaseline = 'middle';

    if (this.targetLabel) {
      ctx.fillStyle = colors.bandEdge;
      ctx.font = `700 15px ${colors.font}`;
      ctx.textAlign = 'left';
      ctx.fillText(this.targetLabel, right, g.cy);
    }

    ctx.fillStyle = colors.muted;
    ctx.font = `500 12px ${colors.font}`;
    ctx.textAlign = 'right';
    ctx.fillText('▲ Higher', left, g.top + 14);
    ctx.fillText('▼ Lower', left, g.bottom - 14);
  }

  drawBall(g, now) {
    const { ctx, colors } = this;
    const { mode, progress, inBand } = this.state;
    const y = this.yFor(this.displayCents, g);
    const x = g.cx;
    const r = g.r;

    const idle = mode === 'off' || mode === 'quiet';
    const good = mode === 'hit' || (mode === 'active' && inBand);
    const color = idle ? colors.ballIdle : good ? colors.ballIn : colors.ballOut;

    ctx.save();
    if (idle) ctx.globalAlpha = mode === 'off' ? 0.35 : 0.55;

    if (good) {
      // Glow when inside the band
      ctx.shadowColor = colors.ballIn;
      ctx.shadowBlur = mode === 'hit' ? 28 : 18;
    } else if (!idle) {
      ctx.shadowColor = 'rgba(0,0,0,0.18)';
      ctx.shadowBlur = 8;
      ctx.shadowOffsetY = 2;
    }

    ctx.beginPath();
    ctx.arc(x, y, r, 0, TAU);
    ctx.fillStyle = color;
    ctx.fill();
    ctx.shadowBlur = 0;
    ctx.shadowOffsetY = 0;

    // Hold-progress ring
    if (!idle) {
      ctx.lineWidth = 4;
      ctx.strokeStyle = colors.ringBg;
      ctx.beginPath();
      ctx.arc(x, y, r + 7, 0, TAU);
      ctx.stroke();
      if (progress > 0) {
        ctx.strokeStyle = colors.ballIn;
        ctx.lineCap = 'round';
        ctx.beginPath();
        ctx.arc(x, y, r + 7, -Math.PI / 2, -Math.PI / 2 + TAU * progress);
        ctx.stroke();
      }
    }
    ctx.restore();

    // Check mark on a hit (shown with or without reduced motion)
    if (mode === 'hit') {
      ctx.save();
      ctx.strokeStyle = colors.surface;
      ctx.lineWidth = 3.5;
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.beginPath();
      ctx.moveTo(x - r * 0.4, y + r * 0.02);
      ctx.lineTo(x - r * 0.1, y + r * 0.32);
      ctx.lineTo(x + r * 0.42, y - r * 0.3);
      ctx.stroke();
      ctx.restore();
    }

    // Off-scale arrow: the ball is pinned at the edge; point the way it's off.
    if (mode === 'active' && Math.abs(this.state.cents) > this.range) {
      const up = this.state.cents > 0; // too high: ball pinned at top
      const ay = up ? y - r - 14 : y + r + 14;
      ctx.fillStyle = colors.ballOut;
      ctx.beginPath();
      if (up) { ctx.moveTo(x, ay - 7); ctx.lineTo(x - 8, ay + 5); ctx.lineTo(x + 8, ay + 5); }
      else { ctx.moveTo(x, ay + 7); ctx.lineTo(x - 8, ay - 5); ctx.lineTo(x + 8, ay - 5); }
      ctx.closePath();
      ctx.fill();
    }

    this.drawBurst(x, y, r, now);
  }

  drawBurst(x, y, r, now) {
    if (this.reducedMotion) return;
    const t = (now - this.burstStart) / BALL.burstMs;
    if (t < 0 || t >= 1) return;
    const { ctx, colors } = this;
    const ease = 1 - Math.pow(1 - t, 3);
    ctx.save();
    ctx.globalAlpha = 1 - t;
    // Expanding ring
    ctx.strokeStyle = colors.ballIn;
    ctx.lineWidth = 3 * (1 - t) + 1;
    ctx.beginPath();
    ctx.arc(x, y, r + 8 + ease * 42, 0, TAU);
    ctx.stroke();
    // Sparks
    ctx.fillStyle = colors.ballIn;
    const n = 12;
    for (let i = 0; i < n; i++) {
      const a = (i / n) * TAU + 0.26;
      const d = r + 10 + ease * (48 + (i % 3) * 10);
      ctx.beginPath();
      ctx.arc(x + Math.cos(a) * d, y + Math.sin(a) * d, 3.5 * (1 - t) + 0.5, 0, TAU);
      ctx.fill();
    }
    ctx.restore();
  }
}
