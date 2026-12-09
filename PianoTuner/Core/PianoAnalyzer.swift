import Accelerate
import Foundation

struct PartialReading: Equatable {
    let n: Int
    let frequency: Double
    let snr: Float
    /// Deviation of this partial from its target, in cents.
    let cents: Double
}

struct AnalysisRequest {
    var curve: TuningCurve
    /// When set, measure this key instead of detecting the note automatically.
    var lockedKey: Int?
    /// Measured inharmonicity of individual keys (median of several readings).
    var measuredB: [Int: Double] = [:]
    /// Also measure beating between strings (unison helper).
    var measureBeats = false
}

struct AnalysisResult {
    var levelDB: Float = -120
    var hasSignal = false
    var key: Int?
    var f1: Double?
    /// Deviation of the key's pitch from its target, in cents.
    var cents: Double?
    /// Inharmonicity fitted from this frame alone (when enough partials).
    var measuredB: Double?
    var partials: [PartialReading] = []
    /// 0...1 confidence in the cents reading.
    var quality: Double = 0
    /// Log-frequency display spectrum, dB, from `displayMinHz` to `displayMaxHz`.
    var display: [Float] = []
    /// Seconds since the most recent key strike (infinity if none in the buffer).
    var onsetAge: Double = .infinity
    /// Beating between strings, when requested.
    var beat: BeatReading?
}

/// Detects which piano key is sounding and measures its pitch to a fraction
/// of a cent, accounting for string inharmonicity. Not thread-safe: keep one
/// instance on one queue.
final class PianoAnalyzer {
    static let displayMinHz = 25.0
    static let displayMaxHz = 8000.0
    static let displayPoints = 240

    let sampleRate: Double
    private let fft: SpectrumEngine
    var gateDB: Float = -64

    private var currentKey: Int?
    private var challenger: (key: Int, count: Int)?
    private var silentFrames = 0
    /// Slowly tracked background noise level, so a noisy room isn't mistaken for a note.
    private(set) var ambientDB: Float?
    private var trackingNote = false

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        fft = SpectrumEngine(sampleRate: sampleRate)
    }

    func reset() {
        trackingNote = false
        currentKey = nil
        challenger = nil
        silentFrames = 0
    }

    // MARK: - Main entry

    /// `samples` should hold the most recent ~1.5 s of audio.
    func analyze(_ samples: [Float], request: AnalysisRequest) -> AnalysisResult {
        var result = AnalysisResult()
        guard samples.count >= 4096 else { return result }

        result.levelDB = rmsDB(samples.suffix(2048))
        // Falls quickly, rises ~2 dB/s (only ~0.4 dB/s while a note is being
        // tracked): sustained room noise is learned within seconds, while a
        // decaying piano note stays above it.
        let ambient: Float
        let tracking = trackingNote
        if let a = ambientDB {
            ambient = result.levelDB < a ? 0.5 * (a + result.levelDB) : a + (tracking ? 0.03 : 0.16)
        } else {
            ambient = quietestBlockDB(samples)
        }
        ambientDB = ambient
        let sinceOnset = samplesSinceOnset(samples)
        if sinceOnset < samples.count { result.onsetAge = Double(sinceOnset) / sampleRate }
        let skip = Int(0.045 * sampleRate)
        let available = max(0, min(samples.count, sinceOnset - skip))

        // Detection spectrum (~0.34 s), also used for display.
        let detLen = max(4096, min(16384, available))
        var det = fft.spectrum(of: samples.suffix(detLen)[...], pad: 2)
        det.computeFloor(maxHz: maxAnalysisHz)
        result.display = displaySpectrum(det)

        guard result.levelDB > max(gateDB, ambient + (tracking ? 4 : 6)) else {
            trackingNote = false
            silentFrames += 1
            if silentFrames > 20 && request.lockedKey == nil { currentKey = nil; challenger = nil }
            return result
        }
        silentFrames = 0

        let peaks = det.peaks(minHz: 24, maxHz: maxAnalysisHz, minSNR: 12, limit: 80)

        let key: Int
        if let locked = request.lockedKey {
            key = locked
            currentKey = locked
        } else {
            guard let detected = detectKey(peaks: peaks, curve: request.curve, recentOnset: sinceOnset < Int(0.4 * sampleRate)) else {
                return result
            }
            key = detected
        }
        result.key = key
        result.hasSignal = true
        trackingNote = true

        measure(key: key, samples: samples, available: available, request: request, into: &result)
        // In auto mode a reading beyond half a semitone means the wrong note was picked.
        if request.lockedKey == nil, let c = result.cents, abs(c) > 50 {
            result.cents = nil
            result.f1 = nil
            result.partials = []
        }
        return result
    }

    private var maxAnalysisHz: Double { min(12000, sampleRate * 0.45) }

    // MARK: - Level & onset

    private func rmsDB(_ x: ArraySlice<Float>) -> Float {
        var ms: Float = 0
        x.withUnsafeBufferPointer { vDSP_measqv($0.baseAddress!, 1, &ms, vDSP_Length($0.count)) }
        return 10 * log10(ms + 1e-12)
    }

    private func quietestBlockDB(_ samples: [Float]) -> Float {
        var quietest: Float = 0
        var i = 0
        while i + 2048 <= samples.count {
            quietest = min(quietest, rmsDB(samples[i..<(i + 2048)]))
            i += 2048
        }
        return quietest
    }

    /// Number of samples since the most recent note attack (or the whole buffer).
    private func samplesSinceOnset(_ samples: [Float]) -> Int {
        let block = 512
        let blocks = samples.count / block
        guard blocks > 10 else { return samples.count }
        var energy = [Float](repeating: -120, count: blocks)
        let base = samples.count - blocks * block
        samples.withUnsafeBufferPointer { p in
            for b in 0..<blocks {
                var ms: Float = 0
                vDSP_measqv(p.baseAddress! + base + b * block, 1, &ms, vDSP_Length(block))
                energy[b] = 10 * log10(ms + 1e-12)
            }
        }
        var b = blocks - 1
        while b >= 8 {
            var prevMin: Float = .infinity
            for j in (b - 8)..<b { prevMin = min(prevMin, energy[j]) }
            if energy[b] > gateDB && energy[b] - prevMin > 10 {
                // Walk back to where the rise began.
                var start = b
                while start > 0 && energy[start - 1] - prevMin > 4 { start -= 1 }
                return (blocks - start) * block
            }
            b -= 1
        }
        return samples.count
    }

    // MARK: - Note detection

    private struct CandidateScore {
        var score: Double
        var matched: [Int: Float] // n -> snr
    }

    private func nearestPeak(_ peaks: [(frequency: Double, db: Float, snr: Float)], to f: Double) -> Int? {
        guard !peaks.isEmpty else { return nil }
        var lo = 0, hi = peaks.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if peaks[mid].frequency < f { lo = mid + 1 } else { hi = mid }
        }
        var best = lo
        if lo > 0 && abs(peaks[lo - 1].frequency - f) < abs(peaks[lo].frequency - f) { best = lo - 1 }
        return best
    }

    private func score(key: Int, peaks: [(frequency: Double, db: Float, snr: Float)], curve: TuningCurve) -> CandidateScore {
        let f1 = curve.targetF1(key)
        let B = curve.inharmonicity[key]
        var hits: [(n: Int, cents: Double, snr: Float)] = []
        var expected: [Int] = []
        for n in 1...16 {
            let f = f1 * Inharmonicity.partialFactor(B, n)
            if f > maxAnalysisHz { break }
            if n <= 8 && f > 60 && f < 6000 { expected.append(n) }
            guard let i = nearestPeak(peaks, to: f) else { continue }
            let c = Cents.between(peaks[i].frequency, f)
            if abs(c) <= Self.matchTolerance(n, base: 45) { hits.append((n, c, peaks[i].snr)) }
        }
        guard !hits.isEmpty else { return CandidateScore(score: -.infinity, matched: [:]) }
        // Align on the lowest partials: they are least affected by inharmonicity errors.
        let offset = InharmonicityEstimator.median(hits.prefix(3).map(\.cents))
        var matched: [Int: Float] = [:]
        var s = 0.0
        for h in hits where abs(h.cents - offset) <= Self.matchTolerance(h.n, base: 12) {
            matched[h.n] = h.snr
            s += Double(min(h.snr, 40))
        }
        for n in expected where matched[n] == nil { s -= 15 }
        return CandidateScore(score: s, matched: matched)
    }

    /// Cents tolerance for partial n: grows with n² because the piano's real
    /// inharmonicity may differ from the model, but never reaches the next partial.
    private static func matchTolerance(_ n: Int, base: Double) -> Double {
        let spacing = 1200 * log2(Double(n + 1) / Double(n))
        return min(base + 0.6 * Double(n * n), 0.4 * spacing)
    }

    /// True when every strong partial matched by `key` is a multiple of `ratio`,
    /// meaning the note is really `ratio` times higher.
    private func onlyMultiplesMatched(_ s: CandidateScore, ratio: Int) -> Bool {
        let strong = s.matched.filter { $0.value >= 15 }
        let multiples = strong.filter { $0.key % ratio == 0 }
        let others = strong.filter { $0.key % ratio != 0 }
        guard multiples.count >= 2 else { return false }
        if others.isEmpty { return true }
        // Faint in-between matches are usually other strings ringing along
        // (e.g. a 21 dB stray next to 68 dB partials) — they don't make this
        // candidate the real note.
        let topMultiple = multiples.values.max()!, topOther = others.values.max()!
        return topOther < topMultiple - 15 && others.count < multiples.count
    }

    /// A real piano note has several clear partials; noise rarely does.
    /// How many clear partials a real note of this pitch reliably shows. The
    /// high treble is close to a pure tone (overtones weak or above the mic's range).
    static func partialsNeeded(f1: Double) -> Int {
        switch f1 {
        case 1800...: return 1      // ≈ A6 and up
        case 900...: return 2       // ≈ A5 – G♯6
        default: return 3
        }
    }

    private func isConvincing(key: Int, _ s: CandidateScore, curve: TuningCurve,
                              peaks: [(frequency: Double, db: Float, snr: Float)], recentOnset: Bool) -> Bool {
        let needed = Self.partialsNeeded(f1: curve.targetF1(key))
        let strong = s.matched.values.filter { $0 >= 15 }.count
        let peak = s.matched.values.max() ?? 0
        guard peak >= 25, strong >= needed else { return false }
        if needed >= 3 { return s.score >= 45 }
        if needed == 2 { return s.score >= 35 }
        // A single tone is only trusted right after a strike (or for the note
        // already being followed) and when it's the loudest thing sounding —
        // undamped treble strings ring along but more quietly.
        guard recentOnset || key == currentKey else { return false }
        guard let n1 = s.matched[1], let loudest = peaks.map(\.snr).max(), n1 >= loudest - 3 else { return false }
        return s.score >= 25
    }

    /// True if `lower` (a subharmonic candidate) shows partials that `upper` cannot explain.
    private func lowerExplainsBetter(lower: Int, ratio: Int, peaks: [(frequency: Double, db: Float, snr: Float)], curve: TuningCurve) -> Bool {
        guard lower >= 1 else { return false }
        let s = score(key: lower, peaks: peaks, curve: curve)
        let f1 = curve.targetF1(lower)
        var extras = 0, found = 0
        for n in 1...15 where n % ratio != 0 {
            let f = f1 * Inharmonicity.partialFactor(curve.inharmonicity[lower], n)
            if f < 60 { continue }
            if f > maxAnalysisHz || extras >= 5 { break }
            extras += 1
            if let snr = s.matched[n], snr >= 15 { found += 1 }
        }
        return found >= 2 && Double(found) >= 0.5 * Double(extras)
    }

    private func detectKey(peaks: [(frequency: Double, db: Float, snr: Float)], curve: TuningCurve, recentOnset: Bool) -> Int? {
        guard !peaks.isEmpty else { return currentKey }
        var scores = [CandidateScore](repeating: CandidateScore(score: -.infinity, matched: [:]), count: 89)
        var best = 0
        for k in PianoKeys.range {
            scores[k] = score(key: k, peaks: peaks, curve: curve)
            if best == 0 || scores[k].score > scores[best].score { best = k }
        }
        guard best > 0, isConvincing(key: best, scores[best], curve: curve, peaks: peaks, recentOnset: recentOnset) else {
            return currentKey
        }
        // A candidate that only explains even (or every third) partial is the
        // octave (or twelfth) below the real note.
        for _ in 0..<3 {
            if best + 12 <= 88, onlyMultiplesMatched(scores[best], ratio: 2) { best += 12; continue }
            if best + 19 <= 88, onlyMultiplesMatched(scores[best], ratio: 3) { best += 19; continue }
            break
        }
        // Resolve the opposite error in favour of the lower note when it
        // explains extra partials.
        for _ in 0..<3 {
            if lowerExplainsBetter(lower: best - 12, ratio: 2, peaks: peaks, curve: curve) { best -= 12; continue }
            if lowerExplainsBetter(lower: best - 19, ratio: 3, peaks: peaks, curve: curve) { best -= 19; continue }
            break
        }

        // Short, nearly pure treble notes may only give one good frame after the
        // strike: accept them straight away (isConvincing already demanded a
        // recent strike and that the tone is the loudest thing sounding).
        if recentOnset && Self.partialsNeeded(f1: curve.targetF1(best)) == 1 {
            currentKey = best
            challenger = nil
            return best
        }

        // Hysteresis: don't jump between notes on a single noisy frame.
        guard let current = currentKey else {
            if challenger?.key == best { currentKey = best; challenger = nil }
            else { challenger = (best, 1) }
            return currentKey
        }
        if best == current { challenger = nil; return current }
        let currentScore = scores[current].score
        let bestScore = scores[best].score
        if challenger?.key == best { challenger!.count += 1 } else { challenger = (best, 1) }
        let needed = recentOnset ? 2 : 3
        // The note being followed only "explains" every 2nd (or 3rd) partial:
        // the new note is the octave (or twelfth) above it, so don't cling on.
        let currentIsSubharmonic = (best == current + 12 && onlyMultiplesMatched(scores[current], ratio: 2))
            || (best == current + 19 && onlyMultiplesMatched(scores[current], ratio: 3))
        if currentIsSubharmonic && challenger!.count >= 2 {
            currentKey = best
            challenger = nil
            return best
        }
        if challenger!.count >= needed && (bestScore > currentScore + 6 || currentScore < 15) {
            currentKey = best
            challenger = nil
        }
        return currentKey
    }

    // MARK: - Precise measurement

    private func windowLength(for f1: Double) -> Int {
        let seconds: Double
        switch f1 {
        case ..<70: seconds = 0.68
        case ..<160: seconds = 0.5
        case ..<450: seconds = 0.34
        case ..<1100: seconds = 0.25
        default: seconds = 0.17
        }
        return Int(seconds * sampleRate)
    }

    /// Lowest partial used to measure stiffness. In the bass and tenor the
    /// lowest partials are pulled off the stiff-string pattern by the bridge
    /// and soundboard; including them read the wound strings 10–30% too stiff
    /// (checked against Pianoscope on a real piano, which also skips them).
    static func lowestStiffnessPartial(key: Int) -> Int {
        switch key {
        case ...12: return 4   // A0–G♯1
        case ...29: return 3   // A1–C3
        case ...40: return 2   // C♯3–C4
        default: return 1
        }
    }

    /// Clear partials needed to measure a string's stiffness at this pitch.
    static func stiffnessPartialsNeeded(f1: Double) -> Int { f1 >= 700 ? 2 : f1 >= 350 ? 3 : 4 }

    /// Weighted least-squares fit of (f_n / n)² = f0² + f0² B n².
    /// Returns the fundamental's actual frequency and B.
    static func fitStiffness(_ pts: [(n: Int, f: Double, snr: Float)]) -> (f1: Double, B: Double)? {
        guard pts.count >= 2 else { return nil }
        var sw = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
        for p in pts {
            let w = Double(min(p.snr, 50))
            let x = Double(p.n * p.n)
            let y = pow(p.f / Double(p.n), 2)
            sw += w; sx += w * x; sy += w * y; sxx += w * x * x; sxy += w * x * y
        }
        let den = sw * sxx - sx * sx
        guard den > 0 else { return nil }
        let b = (sw * sxy - sx * sy) / den
        let a = (sy - b * sx) / sw
        guard a > 0 else { return nil }
        let B = b / a
        guard B > 1e-6 && B < 0.05 else { return nil }
        return (a.squareRoot() * (1 + B).squareRoot(), B)
    }

    private func partialPreference(key: Int, n: Int) -> Double {
        switch key {
        case ...20: return n == 1 ? 0.2 : (n <= 8 ? 1 : 0.5)
        case ...40: return n == 1 ? 0.6 : (n <= 6 ? 1 : 0.4)
        case ...64: return n == 1 ? 1 : (n <= 4 ? 0.8 : 0.3)
        default: return n == 1 ? 1 : (n == 2 ? 0.5 : 0.2)
        }
    }

    private func measure(key: Int, samples: [Float], available: Int, request: AnalysisRequest, into result: inout AnalysisResult) {
        let curve = request.curve
        let f1Target = curve.targetF1(key)
        let curveB = curve.inharmonicity[key]
        let length = min(samples.count, max(3072, min(windowLength(for: f1Target), available)))
        var spec = fft.spectrum(of: samples.suffix(length)[...], pad: 4)
        spec.computeFloor(maxHz: maxAnalysisHz)
        let binTol = 1.5 * spec.binHz * Double(spec.pad)
        let nMax = key <= 20 ? 16 : key <= 40 ? 12 : key <= 64 ? 8 : 6

        // Pass 1: coarse offset from wide search windows. When the key is known
        // (locked), search wider so badly out-of-tune notes are still found.
        let coarseCents = request.lockedKey == nil ? 55.0 : 90.0
        var coarse: [(n: Int, cents: Double, snr: Float)] = []
        for n in 1...nMax {
            let f = f1Target * Inharmonicity.partialFactor(curveB, n)
            if f > maxAnalysisHz { break }
            let span = max(f * (Cents.ratio(coarseCents) - 1), binTol)
            guard let i = spec.strongestPeak(from: f - span, to: f + span), spec.snr(at: i) >= 12 else { continue }
            coarse.append((n, Cents.between(spec.refine(i).frequency, f), spec.snr(at: i)))
        }
        guard !coarse.isEmpty else { return }
        // Anchor on the strongest of the two lowest partials: higher partials run
        // sharp when the string is stiffer than assumed, and averaging them in
        // pushed the narrow search window off the fundamental.
        let offset: Double
        // (Bass fundamentals are weak, so there the low partials up to ~150 Hz count too.)
        let lowest = max(2, Int((150 / f1Target).rounded(.up)))
        if let anchor = coarse.filter({ $0.n <= lowest }).max(by: { $0.snr < $1.snr }), anchor.snr >= 20 {
            offset = anchor.cents
        } else {
            offset = InharmonicityEstimator.median(coarse.map(\.cents))
        }
        let guess = f1Target * Cents.ratio(offset)

        // Pass 2: precise partial frequencies in narrow windows. Each window is
        // centred using the stiffness fitted from the partials found so far, so
        // strings much stiffer (or softer) than assumed are still followed.
        // (With the assumed stiffness alone, a string twice as stiff as typical
        // had its 4th partial outside the window, biasing readings to the model.)
        var found: [(n: Int, f: Double, snr: Float)] = []
        var predF1 = guess, predB = curveB
        let minFitPoints = f1Target >= 500 ? 2 : 3
        for n in 1...nMax {
            let f = predF1 * Inharmonicity.partialFactor(predB, n)
            if f > maxAnalysisHz { break }
            // Room for unknown stiffness, but never reaching the neighbouring partial.
            let spacing = 1200 * log2(Double(n + 1) / Double(n))
            let spanCents = min(8 + 0.25 * Double(n * n), 0.4 * spacing)
            let span = max(f * (Cents.ratio(spanCents) - 1), binTol)
            guard let i = spec.strongestPeak(from: f - span, to: f + span) else { continue }
            let snr = spec.snr(at: i)
            guard snr >= 12 else { continue }
            let freq = spec.refine(i).frequency
            // One peak can only be one partial.
            if let last = found.last, abs(Cents.between(freq, last.f)) < 0.3 * spacing { continue }
            found.append((n, freq, snr))
            let fitPoints = found.filter { $0.snr >= 18 }
            if fitPoints.count >= minFitPoints, let fit = Self.fitStiffness(fitPoints) {
                predF1 = fit.f1; predB = fit.B
            }
        }
        guard !found.isEmpty else { return }
        // In the treble the fundamental dominates; readings from overtones alone
        // (sympathetic strings, unison partners) were off by up to 40 cents.
        if f1Target >= 1100, !found.contains(where: { $0.n == 1 }) { return }

        // Per-frame inharmonicity fit. The treble has few partials, but they
        // are far apart and clean, so two or three are enough there.
        var frameB: Double?
        let minN = Self.lowestStiffnessPartial(key: key)
        let strong = found.filter { $0.snr >= 18 && $0.n >= minN }
        let needed = Self.stiffnessPartialsNeeded(f1: f1Target)
        if strong.count >= needed, let maxN = strong.map(\.n).max(), maxN >= needed,
           let fit = Self.fitStiffness(strong) {
            frameB = fit.B
        }
        result.measuredB = frameB

        // Inharmonicity used to translate partials back to f1. A single frame's
        // fit from only a few partials swings widely (treble readings jumped by
        // up to 20 cents with it), so it is trusted only when well supported;
        // otherwise the piano's smoothed curve is steadier.
        let B: Double
        if let known = request.measuredB[key] { B = known }
        else if let fb = frameB, strong.count >= 5 { B = fb }
        else { B = curveB }

        var implied: [(n: Int, logF: Double, w: Double, snr: Float, f: Double)] = []
        for p in found {
            let f1 = p.f / Inharmonicity.partialFactor(B, p.n)
            let snrW = min(1, max(0.05, Double(p.snr - 10) / 30))
            implied.append((p.n, log(f1), snrW * partialPreference(key: key, n: p.n), p.snr, p.f))
        }
        // Reject outliers against the weighted median.
        let sorted = implied.sorted { $0.logF < $1.logF }
        let total = sorted.reduce(0) { $0 + $1.w }
        var acc = 0.0
        var medianLog = sorted[0].logF
        for s in sorted { acc += s.w; if acc >= total / 2 { medianLog = s.logF; break } }
        let kept = implied.filter { abs($0.logF - medianLog) * 1731.234 <= 4 + 0.1 * Double($0.n * $0.n) }
        guard !kept.isEmpty else { return }
        let wsum = kept.reduce(0) { $0 + $1.w }
        let logF1 = kept.reduce(0) { $0 + $1.w * $1.logF } / wsum
        let f1 = exp(logF1)

        result.f1 = f1
        result.cents = Cents.between(f1, f1Target)
        result.quality = min(1, wsum / 2.0)
        // Beats: use the highest of partials 1–4 that is still strong, since
        // partial n beats n times faster (easier to see, and what tuners hear).
        let beatCandidates = found.filter { $0.n <= 4 && $0.f < 4000 }
        let strongestSNR = beatCandidates.map(\.snr).max() ?? 0
        if request.measureBeats, available >= Int(0.8 * sampleRate),
           let p = beatCandidates.filter({ $0.snr >= strongestSNR - 15 && $0.snr >= 20 }).max(by: { $0.n < $1.n }) {
            result.beat = BeatDetector.measure(samples: samples.suffix(min(available, Int(3 * sampleRate)))[...],
                                               sampleRate: sampleRate, frequency: p.f, partial: p.n)
        }
        result.partials = found.map { p in
            PartialReading(n: p.n, frequency: p.f, snr: p.snr,
                           cents: Cents.between(p.f, curve.targetPartial(key, p.n)))
        }
    }

    // MARK: - Display

    private func displaySpectrum(_ s: Spectrum) -> [Float] {
        let n = Self.displayPoints
        let lo = log(Self.displayMinHz), hi = log(Self.displayMaxHz)
        var out = [Float](repeating: -120, count: n)
        for i in 0..<n {
            let f0 = exp(lo + (hi - lo) * Double(i) / Double(n))
            let f1 = exp(lo + (hi - lo) * Double(i + 1) / Double(n))
            let a = min(s.count - 1, max(1, Int(f0 / s.binHz)))
            let b = min(s.count - 1, max(a, Int(f1 / s.binHz)))
            var m: Float = -120
            for j in a...b { m = max(m, s.db[j]) }
            out[i] = m
        }
        return out
    }
}

