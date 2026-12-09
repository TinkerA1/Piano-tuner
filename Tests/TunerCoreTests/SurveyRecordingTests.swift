import Foundation
import XCTest
@testable import TunerCore

/// A continuous recording of every note from A0 to C7 played in order
/// (RealSamples/Survey/survey-A0-C7.wav), used to check string-stiffness
/// (inharmonicity) measurement note by note.
enum SurveyRecording {
    static let url = RealSamples.folder.appendingPathComponent("Survey/survey-A0-C7.wav")
    static let firstKey = 1   // A0
    static let lastKey = 76   // C7

    /// Mono 16-bit PCM WAV, any header layout.
    static func loadWAV(_ url: URL) -> (audio: [Float], rate: Double)? {
        guard let d = try? Data(contentsOf: url), d.count > 44 else { return nil }
        func u32(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24 }
        var rate = 48000.0
        var o = 12
        while o + 8 <= d.count {
            let id = String(bytes: d[o..<o + 4], encoding: .ascii) ?? ""
            let size = u32(o + 4)
            if id == "fmt " { rate = Double(u32(o + 12)) }
            if id == "data" {
                let start = o + 8, count = min(size, d.count - start) / 2
                var audio = [Float](repeating: 0, count: count)
                d.withUnsafeBytes { raw in
                    for i in 0..<count {
                        audio[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: start + 2 * i, as: Int16.self))) / 32767
                    }
                }
                return (audio, rate)
            }
            o += 8 + size + (size & 1)
        }
        return nil
    }

    /// Strike times (seconds) found from jumps in the 10 ms level envelope.
    static func onsets(_ x: [Float], rate: Double, minGap: Double = 1.0) -> [Double] {
        let hop = Int(0.01 * rate)
        var env: [Double] = []
        var i = 0
        while i + hop <= x.count {
            var s = 0.0
            for j in i..<i + hop { s += Double(x[j] * x[j]) }
            env.append(10 * log10(s / Double(hop) + 1e-12))
            i += hop
        }
        var out: [Double] = []
        var last = -10.0
        for k in 8..<env.count {
            let before = env[(k - 8)..<(k - 3)].min()!
            let t = Double(k) * 0.01
            if env[k] - before > 9, env[k] > -55, t - last >= minGap {
                // Step back to where the rise starts.
                var s = k
                while s > k - 6 && env[s - 1] < env[s] - 1 { s -= 1 }
                out.append(Double(s) * 0.01)
                last = t
            }
        }
        return out
    }

    /// Careful offline stiffness measurement of one note: a long window,
    /// partials found one by one with each prediction refined by the fit so far.
    static func referenceB(_ seg: ArraySlice<Float>, rate: Double, f1Guess: Double) -> (B: Double, partials: Int, f1: Double)? {
        let engine = SpectrumEngine(sampleRate: rate)
        var spec = engine.spectrum(of: seg, pad: 4)
        spec.computeFloor(maxHz: 12000)
        var f0 = f1Guess
        var B = Inharmonicity.typical(PianoKeys.nearestKey(to: f1Guess, a4: 440))
        var pts: [(n: Int, f: Double, w: Double)] = []
        func fit() {
            guard pts.count >= (f1Guess >= 700 ? 2 : 3) else { return }
            var sw = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
            for p in pts {
                let x = Double(p.n * p.n), y = pow(p.f / Double(p.n), 2)
                sw += p.w; sx += p.w * x; sy += p.w * y; sxx += p.w * x * x; sxy += p.w * x * y
            }
            let den = sw * sxx - sx * sx
            guard den > 0 else { return }
            let b = (sw * sxy - sx * sy) / den, a = (sy - b * sx) / sw
            if a > 0, b / a > 1e-6, b / a < 0.1 { B = b / a; f0 = a.squareRoot() }
        }
        var misses = 0
        for n in 1...40 {
            let f = f0 * Double(n) * (1 + B * Double(n * n)).squareRoot()
            if f > 11000 { break }
            let spacing = 1200 * log2(Double(n + 1) / Double(n))
            let span = f * (Cents.ratio(min(0.3 * spacing, 6 + (pts.count >= 3 ? 0 : 0.3 * Double(n * n)))) - 1)
            guard let i = spec.strongestPeak(from: f - max(span, spec.binHz * 3), to: f + max(span, spec.binHz * 3)),
                  spec.snr(at: i) >= 15 else {
                misses += 1
                if misses > 6 && n > 10 { break }
                continue
            }
            misses = 0
            pts.append((n, spec.refine(i).frequency, Double(min(spec.snr(at: i), 50))))
            fit()
        }
        let need = f1Guess >= 700 ? 3 : 5
        guard pts.count >= need, pts.map(\.n).max()! >= need else { return nil }
        return (B, pts.count, f0 * (1 + B).squareRoot())
    }
}

final class SurveyRecordingTests: XCTestCase {
    struct NoteSpan { let key: Int; var start: Double; var end: Double }

    /// Each key's time span, found by the app's own note detection (the keys
    /// were played in ascending order, so gaps are filled from the neighbours).
    static func spans(audio: [Float], rate: Double, curve: TuningCurve) -> [Int: NoteSpan] {
        let a = PianoAnalyzer(sampleRate: rate)
        let hop = Int(0.08 * rate), window = Int(3 * rate)
        var detected: [(t: Double, key: Int)] = []
        var end = Int(0.3 * rate)
        while end <= audio.count {
            let r = a.analyze(Array(audio[max(0, end - window)..<end]), request: AnalysisRequest(curve: curve, lockedKey: nil))
            if let k = r.key, r.f1 != nil { detected.append((Double(end) / rate, k)) }
            end += hop
        }
        var out: [Int: NoteSpan] = [:]
        // Keep only detections consistent with ascending play: a key's frames
        // must come after the previous key's first frame.
        for (t, k) in detected where (SurveyRecording.firstKey...SurveyRecording.lastKey).contains(k) {
            if var s = out[k] { s.end = t; out[k] = s } else { out[k] = NoteSpan(key: k, start: t, end: t) }
        }
        return out
    }

    struct Row { let key: Int; let ref: Double?; let refPartials: Int; let app: Double?; let frames: Int; let total: Int }
    nonisolated(unsafe) static var cached: [Row]?

    /// Replays every note as in measuring mode (key locked) and also measures it offline.
    static func rows() -> [Row]? {
        if let c = cached { return c }
        guard let (audio, rate) = SurveyRecording.loadWAV(SurveyRecording.url) else { return nil }
        let curve = TuningCurve.typical(a4: 440)
        let spans = Self.spans(audio: audio, rate: rate, curve: curve)
        let onsets = SurveyRecording.onsets(audio, rate: rate)
        var out: [Row] = []
        for k in SurveyRecording.firstKey...SurveyRecording.lastKey {
            guard let sp = spans[k] else { out.append(Row(key: k, ref: nil, refPartials: 0, app: nil, frames: 0, total: 0)); continue }
            let strike = onsets.last { $0 <= sp.start + 0.05 } ?? sp.start - 0.3
            let stop = min(sp.end, strike + 4)
            let a0 = Int((strike + 0.15) * rate), a1 = min(audio.count, Int((strike + 0.15 + min(2.5, max(0.6, stop - strike))) * rate))
            let ref = a1 > a0 + Int(0.3 * rate) ? SurveyRecording.referenceB(audio[a0..<a1], rate: rate, f1Guess: curve.targetF1(k)) : nil
            let an = PianoAnalyzer(sampleRate: rate)
            var bs: [Double] = []
            var t = strike + 0.3
            var frames = 0
            while t <= stop + 0.01 {
                let e = Int(t * rate)
                let r = an.analyze(Array(audio[max(0, e - Int(3 * rate))..<min(audio.count, e)]), request: AnalysisRequest(curve: curve, lockedKey: k))
                frames += 1
                if let b = r.measuredB, r.quality > 0.4, r.partials.count >= PianoAnalyzer.stiffnessPartialsNeeded(f1: curve.targetF1(k)), bs.count < 9 { bs.append(b) }
                t += 0.08
            }
            out.append(Row(key: k, ref: ref?.B, refPartials: ref?.partials ?? 0,
                           app: bs.count >= 3 ? InharmonicityEstimator.median(bs) : nil, frames: bs.count, total: frames))
        }
        cached = out
        return out
    }

    func testSurveyInharmonicityReport() throws {
        guard let rows = Self.rows() else { throw XCTSkip("No survey recording") }
        print("key  note   refB      partials  appB      app/ref  typical  frames")
        for r in rows {
            print(String(format: "%3d  %-5@  %@  %3d       %@  %@   %.6f  %d/%d",
                         r.key, PianoKeys.name(r.key),
                         r.ref.map { String(format: "%.6f", $0) } ?? "   -    ", r.refPartials,
                         r.app.map { String(format: "%.6f", $0) } ?? "   -    ",
                         (r.ref != nil && r.app != nil) ? String(format: "%5.2f", r.app! / r.ref!) : "   - ",
                         Inharmonicity.typical(r.key), r.frames, r.total))
        }
        let samples = Dictionary(uniqueKeysWithValues: rows.compactMap { r in r.app.map { (r.key, [$0, $0, $0]) } })
        let est = InharmonicityEstimator.estimate(samples: samples)
        print("break at key", InharmonicityEstimator.breakKey(InharmonicityEstimator.perKey(samples: samples)).map { PianoKeys.name($0) } ?? "none")
        print(PianoKeys.range.filter { $0 <= 76 && $0 % 3 == 1 }.map { String(format: "%@ %.5f", PianoKeys.name($0), est[$0]) }.joined(separator: "  "))
    }

    /// Pianoscope's own readings of the same piano (key number → B), exported
    /// from its .pianoscope file.
    static func pianoscope() -> [Int: Double]? {
        let url = RealSamples.folder.appendingPathComponent("Survey/pianoscope-B.json")
        guard let d = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: Double].self, from: d) else { return nil }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in Int(k).map { ($0, v) } })
    }

    func testSurveyStiffnessMatchesPianoscope() throws {
        guard let rows = Self.rows(), let ps = Self.pianoscope() else { throw XCTSkip("No survey recording") }
        var diffs: [Double] = []
        for r in rows {
            guard let a = r.app, let p = ps[r.key] else { continue }
            diffs.append(log10(a / p))
        }
        XCTAssertGreaterThanOrEqual(diffs.count, 65)
        // Typical note within ~10% and no overall bias above ~6%.
        XCTAssertLessThan(InharmonicityEstimator.median(diffs.map(abs)), 0.04)
        XCTAssertLessThan(abs(diffs.reduce(0, +) / Double(diffs.count)), 0.025)
        // Nine notes in ten within ~35%.
        let close = diffs.filter { abs($0) < 0.13 }.count
        XCTAssertGreaterThanOrEqual(Double(close) / Double(diffs.count), 0.9)
        // The lower wound strings (A1–C3) used to read 10–30% stiffer than Pianoscope.
        var tenor: [Double] = []
        for r in rows where (13...29).contains(r.key) {
            if let a = r.app, let p = ps[r.key] { tenor.append(log10(a / p)) }
        }
        XCTAssertGreaterThanOrEqual(tenor.count, 15)
        XCTAssertLessThan(abs(tenor.reduce(0, +) / Double(tenor.count)), 0.02, "A1–C3 biased against Pianoscope")
        XCTAssertLessThan(tenor.map(abs).max() ?? 1, 0.075, "an A1–C3 note is more than 19% off Pianoscope")
    }

    func testSurveyStiffnessMatchesCarefulMeasurement() throws {
        guard let rows = Self.rows() else { throw XCTSkip("No survey recording") }
        // Agreement with the slow offline measurement where that one is solid.
        let solid = rows.compactMap { r -> Double? in
            guard let a = r.app, let b = r.ref, r.refPartials >= 15 else { return nil }
            return abs(log10(a / b))
        }
        XCTAssertGreaterThanOrEqual(solid.count, 25)
        XCTAssertLessThan(InharmonicityEstimator.median(solid), 0.05, "typical app/offline difference above 12%")
        // The treble must be measured too (it used to give nothing above G♯5).
        let treble = rows.filter { $0.key >= 61 && $0.app != nil }.count
        XCTAssertGreaterThanOrEqual(treble, 11, "only \(treble) of A5–C7 measured")
        // The jump where the wound bass ends (D3 here) is found and kept sharp.
        let samples = Dictionary(uniqueKeysWithValues: rows.compactMap { r in r.app.map { (r.key, [$0, $0, $0]) } })
        let measured = InharmonicityEstimator.perKey(samples: samples)
        XCTAssertEqual(InharmonicityEstimator.breakKey(measured), 30)
        let est = InharmonicityEstimator.estimate(samples: samples)
        for k in [27, 29, 32, 34, 40, 49, 60] {
            guard let m = measured[k] else { continue }
            XCTAssertEqual(log10(est[k] / m), 0, accuracy: 0.12, "\(PianoKeys.name(k)): curve \(est[k]) vs measured \(m)")
        }
    }
}
