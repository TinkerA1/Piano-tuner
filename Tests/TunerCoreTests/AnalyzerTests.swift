import XCTest
@testable import TunerCore

struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

enum Synth {
    static let sampleRate = 48000.0

    /// A piano-like inharmonic tone: `silence` seconds of noise, then the note.
    static func piano(key: Int, f1: Double, B: Double, duration: Double = 1.5, silence: Double = 0.2,
                      noiseDB: Double = -70, amplitude: Double = 0.3, seed: UInt64 = 1,
                      missingFundamental: Bool = false) -> [Float] {
        var rng = SplitMix(state: seed)
        let n = Int(duration * sampleRate)
        let start = Int(silence * sampleRate)
        var out = [Float](repeating: 0, count: n)
        let noise = pow(10, noiseDB / 20)
        for i in 0..<n { out[i] = Float(noise * Double.random(in: -1.7...1.7, using: &rng)) }

        var partials: [(f: Double, a: Double, ph: Double)] = []
        for p in 1...40 {
            let f = f1 * Inharmonicity.partialFactor(B, p)
            if f > 11000 { break }
            var a: Double
            if key <= 20 { a = p == 1 ? 0.06 : 1 / pow(Double(p), 0.7) }
            else if key <= 50 { a = 1 / Double(p) }
            else { a = 1 / pow(Double(p), 2) }
            if missingFundamental && p == 1 { a = 0 }
            partials.append((f, a, Double.random(in: 0..<(2 * .pi), using: &rng)))
        }
        let norm = partials.reduce(0) { $0 + $1.a }
        for i in start..<n {
            let t = Double(i - start) / sampleRate
            let env = exp(-t / 2.0) * min(1, t / 0.004)
            var s = 0.0
            for p in partials { s += p.a * sin(2 * .pi * p.f * t + p.ph) }
            out[i] += Float(amplitude * env * s / norm)
        }
        return out
    }
}

final class AnalyzerTests: XCTestCase {
    let curve = TuningCurve.typical()

    /// Replays the signal from the start in 80 ms frames, like the app does live,
    /// and returns the last frame's result.
    func run(_ signal: [Float], request: AnalysisRequest) -> AnalysisResult {
        let analyzer = PianoAnalyzer(sampleRate: Synth.sampleRate)
        var r = AnalysisResult()
        var end = 4800
        while end <= signal.count {
            r = analyzer.analyze(Array(signal[max(0, end - 144000)..<end]), request: request)
            end += 3840
        }
        return r
    }

    func testPureSineA440() {
        var rng = SplitMix(state: 7)
        let n = 72000
        let f = 440.0 * Cents.ratio(1.37)
        // 0.3 s of near-silence, then the tone.
        let x = (0..<n).map { i in Float((i < 14400 ? 0 : 0.3) * sin(2 * .pi * f * Double(i) / 48000) + 0.0003 * Double.random(in: -1...1, using: &rng)) }
        // A pure sine has no inharmonicity: use B = 0 for A4.
        var B = curve.inharmonicity; B[49] = 0
        let flat = TuningCurve.compute(a4: 440, inharmonicity: B, style: .balanced)
        let r = run(x, request: AnalysisRequest(curve: flat, lockedKey: 49, measuredB: [49: 0]))
        XCTAssertEqual(r.key, 49)
        XCTAssertEqual(r.cents ?? 99, 1.37, accuracy: 0.03)
    }

    func testAutoDetectionAndPrecisionAcrossKeyboard() {
        let keys = [1, 4, 9, 13, 16, 20, 25, 28, 33, 37, 40, 45, 49, 52, 56, 61, 64, 68, 73, 76, 80, 85, 88]
        var worst = 0.0
        for (idx, k) in keys.enumerated() {
            let detune = [-4.3, 2.1, 7.9, -0.6, 3.3][idx % 5]
            let B = curve.inharmonicity[k]
            let x = Synth.piano(key: k, f1: curve.targetF1(k) * Cents.ratio(detune), B: B, seed: UInt64(k))
            let r = run(x, request: AnalysisRequest(curve: curve, lockedKey: nil, measuredB: Dictionary(uniqueKeysWithValues: (1...88).map { ($0, curve.inharmonicity[$0]) })))
            XCTAssertEqual(r.key, k, "detected \(r.key.map(PianoKeys.name) ?? "nil") for \(PianoKeys.name(k))")
            guard let c = r.cents else { XCTFail("no reading for \(PianoKeys.name(k))"); continue }
            let err = abs(c - detune)
            worst = max(worst, err)
            XCTAssertLessThan(err, 0.2, "\(PianoKeys.name(k)): measured \(c) expected \(detune)")
            print(String(format: "%@  expected %+.2f  measured %+.3f  err %.3f  partials %d", PianoKeys.name(k), detune, c, err, r.partials.count))
        }
        print("worst error: \(worst) cents")
    }

    func testInharmonicityFit() {
        for k in [10, 30, 49, 64] {
            let trueB = curve.inharmonicity[k] * 1.6
            let x = Synth.piano(key: k, f1: curve.targetF1(k), B: trueB, seed: 99)
            let r = run(x, request: AnalysisRequest(curve: curve, lockedKey: k))
            guard let B = r.measuredB else { XCTFail("no B for \(k)"); continue }
            XCTAssertEqual(B / trueB, 1, accuracy: 0.1, "key \(k) B \(B) vs \(trueB)")
        }
    }

    func testUnknownInharmonicityStillAccurate() {
        // Piano has 2x the typical B and nothing measured yet.
        for k in [8, 30, 60] {
            let trueB = curve.inharmonicity[k] * 2
            let x = Synth.piano(key: k, f1: curve.targetF1(k) * Cents.ratio(2.5), B: trueB, seed: 5)
            let r = run(x, request: AnalysisRequest(curve: curve, lockedKey: nil))
            XCTAssertEqual(r.key, k)
            XCTAssertEqual(r.cents ?? 99, 2.5, accuracy: 0.6, "key \(k)")
        }
    }

    func testMissingFundamentalBass() {
        for k in [13, 25] {
            let x = Synth.piano(key: k, f1: curve.targetF1(k), B: curve.inharmonicity[k], seed: 3, missingFundamental: true)
            let r = run(x, request: AnalysisRequest(curve: curve, lockedKey: nil, measuredB: Dictionary(uniqueKeysWithValues: (1...88).map { ($0, curve.inharmonicity[$0]) })))
            XCTAssertEqual(r.key, k, "\(PianoKeys.name(k)) detected as \(r.key.map(PianoKeys.name) ?? "nil")")
            XCTAssertEqual(r.cents ?? 99, 0, accuracy: 0.2)
        }
    }

    func testNoisierSignal() {
        let k = 40
        let x = Synth.piano(key: k, f1: curve.targetF1(k) * Cents.ratio(-1.2), B: curve.inharmonicity[k], noiseDB: -45, amplitude: 0.1, seed: 11)
        let r = run(x, request: AnalysisRequest(curve: curve, lockedKey: nil, measuredB: Dictionary(uniqueKeysWithValues: (1...88).map { ($0, curve.inharmonicity[$0]) })))
        XCTAssertEqual(r.key, k)
        XCTAssertEqual(r.cents ?? 99, -1.2, accuracy: 0.3)
    }

    func testSilenceGivesNoReading() {
        let x = [Float](repeating: 0.00001, count: 60000)
        let r = run(x, request: AnalysisRequest(curve: curve, lockedKey: nil))
        XCTAssertFalse(r.hasSignal)
        XCTAssertNil(r.cents)
    }
}

final class CurveTests: XCTestCase {
    func testTypicalCurveShape() {
        for preset in StylePreset.presets {
            let style = TuningStyle(preset: preset)
            let c = TuningCurve.typical(style: style)
            XCTAssertEqual(c.cents[49], 0)
            XCTAssertEqual(c.targetF1(49), 440, accuracy: 1e-9)
            XCTAssertGreaterThan(c.cents[88], 8, "\(style)")
            XCTAssertLessThan(c.cents[88], 45, "\(style)")
            XCTAssertLessThan(c.cents[1], preset == .octavesPure || preset == .fifthsPure ? -1 : -8, "\(preset)")
            XCTAssertGreaterThan(c.cents[1], -45, "\(style)")
            for k in 50...88 { XCTAssertGreaterThanOrEqual(c.cents[k] + 0.01, c.cents[k - 12]) }
            print(preset, String(format: "A0 %.1f  A1 %.1f  A2 %.1f  A3 %.1f  A5 %.1f  A6 %.1f  A7 %.1f  C8 %.1f",
                                c.cents[1], c.cents[13], c.cents[25], c.cents[37], c.cents[61], c.cents[73], c.cents[85], c.cents[88]))
        }
        let g = TuningCurve.typical(style: TuningStyle(preset: .octavesPure)), b = TuningCurve.typical(style: .balanced),
            w = TuningCurve.typical(style: TuningStyle(preset: .twelfthsPure))
        XCTAssertLessThan(g.cents[88], b.cents[88] + 0.01)
        XCTAssertLessThan(b.cents[1], g.cents[1])
        XCTAssertGreaterThan(w.cents[88], b.cents[88])
    }

    func testCurveStaysSmoothWithOddMeasurements() {
        // One string far more inharmonic than its neighbours.
        var samples: [Int: [Double]] = [:]
        for k in [20, 49, 60] { samples[k] = Array(repeating: Inharmonicity.typical(k) * 1.2, count: 5) }
        samples[30] = Array(repeating: Inharmonicity.typical(30) * 4, count: 5)
        let B = InharmonicityEstimator.estimate(samples: samples)
        let c = TuningCurve.compute(a4: 440, inharmonicity: B, style: .balanced)
        var worst = 0.0
        for k in 2...87 { worst = max(worst, abs(c.cents[k + 1] - 2 * c.cents[k] + c.cents[k - 1])) }
        XCTAssertLessThan(worst, 1.0, "curve has a kink of \(worst) cents")
    }

    /// Beat of partial `lower` of key L against partial `upper` of key L+d, in cents.
    func deviation(_ c: TuningCurve, _ L: Int, _ d: Int, _ lower: Int, _ upper: Int) -> Double {
        Cents.between(c.targetPartial(L + d, upper), c.targetPartial(L, lower))
    }

    func testBalancedKeepsOctavesAndTwelfthsNearlyPure() {
        let c = TuningCurve.typical(style: .balanced)
        for L in stride(from: 28, through: 56, by: 4) {
            XCTAssertLessThan(abs(deviation(c, L, 12, 4, 2)), 1.5, "4:2 octave at \(PianoKeys.name(L))")
            XCTAssertLessThan(abs(deviation(c, L, 19, 3, 1)), 1.5, "twelfth at \(PianoKeys.name(L))")
            XCTAssertLessThan(abs(deviation(c, L, 12, 2, 1)), 2.0, "2:1 octave at \(PianoKeys.name(L))")
        }
        let g = TuningCurve.typical(style: TuningStyle(preset: .octavesPure))
        XCTAssertLessThan(abs(deviation(g, 49, 12, 2, 1)), abs(deviation(c, 49, 12, 2, 1)) + 0.05)
    }

    /// Each "pure" style keeps its own interval closest to beat-free in the middle of the keyboard.
    func testPureStylesFavourTheirInterval() {
        let cases: [(StylePreset, IntervalKind)] = [
            (.octavesPure, .init(lower: 2, upper: 1)), (.fifthsPure, .init(lower: 3, upper: 2)),
            (.twelfthsPure, .init(lower: 3, upper: 1)), (.nineteenthsPure, .init(lower: 6, upper: 1)),
        ]
        for (preset, interval) in cases {
            let own = TuningCurve.typical(style: TuningStyle(preset: preset))
            let others = StylePreset.presets.filter { $0 != preset }.map { TuningCurve.typical(style: TuningStyle(preset: $0)) }
            func meanAbs(_ c: TuningCurve) -> Double {
                let keys = Array(28...52)
                return keys.map { abs(c.deviation(lower: $0, interval)!.cents) }.reduce(0, +) / Double(keys.count)
            }
            let mine = meanAbs(own)
            print(preset, interval.id, String(format: "%.2f", mine), others.map { String(format: "%.2f", meanAbs($0)) })
            XCTAssertLessThan(mine, 1.0, "\(preset) \(interval.id) mean \(mine)")
            for o in others { XCTAssertLessThanOrEqual(mine, meanAbs(o) + 0.05, "\(preset)") }
        }
        // Wider styles stretch the top more.
        let order: [StylePreset] = [.octavesPure, .balanced, .twelfthsPure, .nineteenthsPure]
        let tops = order.map { TuningCurve.typical(style: TuningStyle(preset: $0)).cents[88] }
        XCTAssertEqual(tops, tops.sorted(), "\(tops)")
    }

    func testExtraStretchAndCustomWeights() {
        var s = TuningStyle.balanced
        s.trebleStretch = 2; s.bassStretch = 1
        let base = TuningCurve.typical(), c = TuningCurve.typical(style: s)
        XCTAssertEqual(c.cents[88] - base.cents[88], 2 * 24.0 / 12, accuracy: 1e-6)
        XCTAssertEqual(c.cents[1] - base.cents[1], -1 * 24.0 / 12, accuracy: 1e-6)
        XCTAssertEqual(c.cents[49], 0, accuracy: 1e-9)
        // A custom style copied from Balanced gives the same curve.
        var custom = TuningStyle(preset: .custom)
        custom.customWeights = StylePreset.balanced.allWeights
        XCTAssertEqual(TuningCurve.typical(style: custom).cents[88], base.cents[88], accuracy: 1e-9)
        // Restricting a weight's range fades it out beyond the range.
        let w = IntervalWeight(interval: .init(lower: 2, upper: 1), weight: 5, startKey: 30, endKey: 60, taper: 6)
        XCTAssertEqual(w.factor(40), 1); XCTAssertEqual(w.factor(27), 0.5, accuracy: 1e-9); XCTAssertEqual(w.factor(70), 0)
    }

    func testMeasuredPartialLevelsShiftTheCurve() {
        // A bass whose higher partials are much stronger than usual should stretch more.
        var levels: [Int: [Double]] = [:]
        for k in 1...30 { levels[k] = [-30, -20, -6, 0, -2, -4, -6, -8] }
        var B = [Double](repeating: 0, count: 89)
        for k in PianoKeys.range { B[k] = Inharmonicity.typical(k) }
        let base = TuningCurve.compute(a4: 440, inharmonicity: B, style: .balanced)
        let rich = TuningCurve.compute(a4: 440, inharmonicity: B, style: .balanced, partialLevels: levels)
        XCTAssertNotEqual(base.cents[5], rich.cents[5], accuracy: 0.05)
    }

    func testEstimatorScalesUnmeasuredKeys() {
        var samples: [Int: [Double]] = [:]
        for k in [40, 49, 60] { samples[k] = Array(repeating: Inharmonicity.typical(k) * 2, count: 5) }
        let B = InharmonicityEstimator.estimate(samples: samples)
        XCTAssertEqual(B[49] / Inharmonicity.typical(49), 2, accuracy: 1e-9)
        XCTAssertEqual(B[70] / Inharmonicity.typical(70), 2, accuracy: 1e-6)
    }
}

final class NoiseTests: XCTestCase {
    func testNoisyRoomWithHumThenNote() {
        let curve = TuningCurve.typical()
        var rng = SplitMix(state: 42)
        let sr = 48000.0
        let noiseSeconds = 3.0
        let k = 44 // E4
        let note = Synth.piano(key: k, f1: curve.targetF1(k) * Cents.ratio(-3), B: curve.inharmonicity[k], duration: 2.0, silence: 0, noiseDB: -200, amplitude: 0.15, seed: 8)
        let total = Int(noiseSeconds * sr) + note.count
        var x = [Float](repeating: 0, count: total)
        for i in 0..<total {
            let t = Double(i) / sr
            // Broadband noise plus 50 Hz mains hum with harmonics (sounds like G1 +35 cents).
            var s = 0.01 * Double.random(in: -1...1, using: &rng)
            for h in 1...6 { s += 0.006 / Double(h) * sin(2 * .pi * 50 * Double(h) * t) }
            x[i] = Float(s)
        }
        for i in 0..<note.count { x[Int(noiseSeconds * sr) + i] += note[i] }

        let a = PianoAnalyzer(sampleRate: sr)
        let request = AnalysisRequest(curve: curve, lockedKey: nil, measuredB: Dictionary(uniqueKeysWithValues: (1...88).map { ($0, curve.inharmonicity[$0]) }))
        var falseReadings = 0
        var last = AnalysisResult()
        var end = 72000
        while end <= total {
            let r = a.analyze(Array(x[(end - 72000)..<end]), request: request)
            if end <= Int(noiseSeconds * sr), r.cents != nil { falseReadings += 1 }
            if end > Int((noiseSeconds + 0.6) * sr), r.cents != nil { last = r }
            end += 3840
        }
        XCTAssertEqual(falseReadings, 0, "noise produced readings")
        XCTAssertEqual(last.key, k)
        XCTAssertEqual(last.cents ?? 99, -3, accuracy: 0.3)
    }
}
