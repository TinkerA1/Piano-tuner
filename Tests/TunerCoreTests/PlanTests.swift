import XCTest
@testable import TunerCore

final class BeatTests: XCTestCase {
    /// Two strings of a unison, `centsApart` from each other.
    func unison(key: Int, centsApart: Double, secondLevel: Double = 1) -> [Float] {
        let curve = TuningCurve.typical()
        let f = curve.targetF1(key), B = curve.inharmonicity[key]
        let a = Synth.piano(key: key, f1: f, B: B, duration: 3.2, silence: 0.2, seed: 1)
        let b = Synth.piano(key: key, f1: f * Cents.ratio(centsApart), B: B, duration: 3.2, silence: 0.2, noiseDB: -200, amplitude: 0.3 * secondLevel, seed: 2)
        return zip(a, b).map { $0 + $1 }
    }

    func analyzeBeats(_ x: [Float], key: Int) -> AnalysisResult {
        let a = PianoAnalyzer(sampleRate: 48000)
        let req = AnalysisRequest(curve: TuningCurve.typical(), lockedKey: key, measureBeats: true)
        return a.analyze(x, request: req)
    }

    func testBeatRateMatchesStringDifference() {
        for (key, cents) in [(49, 2.0), (40, 4.0), (30, 3.0), (60, 1.5)] {
            let r = analyzeBeats(unison(key: key, centsApart: cents), key: key)
            guard let beat = r.beat else { XCTFail("no beat for key \(key)"); continue }
            let expected = beat.partialHz * (Cents.ratio(cents) - 1)
            XCTAssertEqual(beat.rate, expected, accuracy: max(0.15, expected * 0.1), "key \(key) partial \(beat.partial)")
            XCTAssertEqual(beat.centsApart, cents, accuracy: 0.4)
            XCTAssertFalse(beat.isClean, "key \(key) depth \(beat.depthDB)")
            print("key \(key): \(cents)¢ → \(beat.rate) beats/s on partial \(beat.partial), depth \(beat.depthDB) dB")
        }
    }

    func testUnequalStringsStillBeat() {
        let r = analyzeBeats(unison(key: 45, centsApart: 3, secondLevel: 0.4), key: 45)
        XCTAssertFalse(r.beat?.isClean ?? true)
    }

    func testMatchedStringsAreClean() {
        for key in [30, 49, 64] {
            let r = analyzeBeats(unison(key: key, centsApart: 0.02), key: key)
            XCTAssertTrue(r.beat?.isClean ?? false, "key \(key): \(String(describing: r.beat))")
        }
    }

    func testSingleStringIsClean() {
        let x = Synth.piano(key: 49, f1: 440, B: TuningCurve.typical().inharmonicity[49], duration: 3.2, seed: 4)
        XCTAssertTrue(analyzeBeats(x, key: 49).beat?.isClean ?? false)
    }
}

final class PlanTests: XCTestCase {
    let curve = TuningCurve.typical()

    func survey(_ offset: (Int) -> Double, keys: [Int]) -> [Int: SurveyNote] {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, SurveyNote(f1: curve.targetF1($0) * Cents.ratio(offset($0)), date: Date())) })
    }

    func testQuickPlanCoversKeyboard() {
        let keys = MeasureLength.quick.keys
        XCTAssertTrue(keys.contains(49) && keys.contains(1) && keys.contains(76))
        XCTAssertEqual(keys.count, 26)
        XCTAssertEqual(MeasureLength.everyOther.keys.count, 38)
        XCTAssertTrue(MeasureLength.everyOther.keys.contains(49))
        XCTAssertEqual(MeasureLength.full.keys(in: 1...70).last, 70)
        XCTAssertEqual(MeasureLength.full.keys.count, 76)
        XCTAssertEqual(MeasureLength.full.keys.last, 76)
    }

    func testRecommendations() {
        let close = SurveySummary(survey: survey({ _ in 2 }, keys: MeasureLength.quick.keys), curve: curve)!
        XCTAssertEqual(close.recommendation, .fineTune)
        let flat = SurveySummary(survey: survey({ _ in -30 }, keys: MeasureLength.quick.keys), curve: curve)!
        XCTAssertEqual(flat.recommendation, .pitchCorrection)
        XCTAssertEqual(flat.median, -30, accuracy: 1e-6)
        XCTAssertEqual(flat.currentPitchA4(from: 440), 432.4, accuracy: 0.05)
        let wreck = SurveySummary(survey: survey({ _ in -120 }, keys: MeasureLength.quick.keys), curve: curve)!
        XCTAssertEqual(wreck.recommendation, .technician)
    }

    func testInterpolationAndOverpull() {
        let s = SurveySummary(survey: survey({ $0 < 49 ? -20 : -40 }, keys: [1, 40, 49, 58, 88]), curve: curve)!
        XCTAssertEqual(s.offset(40), -20, accuracy: 1e-6)
        XCTAssertEqual(s.offset(44), -20 + (-40 + 20) * 4.0 / 9.0, accuracy: 1e-6)
        XCTAssertEqual(s.offset(53), -40, accuracy: 1e-6)
        let fine = SurveySummary(survey: survey({ _ in 1 }, keys: [1, 49, 88]), curve: curve)!
        XCTAssertTrue(Overpull.amounts(for: fine).isEmpty)
    }

    func testOverpullFollowsBottomUpPhysics() {
        let flat = SurveySummary(survey: survey({ _ in -30 }, keys: MeasureLength.quick.keys), curve: curve)!
        let layout = PitchRaiseLayout()
        let o = Overpull.amounts(for: flat, layout: layout)
        // Everything flat → every note is tuned sharp of its target.
        for k in PianoKeys.range { XCTAssertGreaterThan(o[k] ?? 0, 0, "key \(k)") }
        // Early notes in a section get more overpull than late ones.
        XCTAssertGreaterThan(o[27]!, o[60]!)
        XCTAssertGreaterThan(o[60]!, o[88]!)
        XCTAssertGreaterThan(o[1]!, o[26]!)
        // Safety limits hold even for a very flat piano.
        let wreck = SurveySummary(survey: survey({ _ in -150 }, keys: MeasureLength.quick.keys), curve: curve)!
        let big = Overpull.amounts(for: wreck, layout: layout)
        for k in 1...26 { XCTAssertLessThanOrEqual(big[k]!, 20.0001) }
        for k in 27...88 { XCTAssertLessThanOrEqual(big[k]!, 35.0001) }
        // Notes just below a plate strut are overpulled less.
        var strut = layout; strut.trebleStruts = [52]
        let withStrut = Overpull.amounts(for: flat, layout: strut)
        XCTAssertLessThan(withStrut[51]!, o[51]!)
        XCTAssertEqual(withStrut[60]!, o[60]!, accuracy: 1e-9)
        // A sharp piano is pulled below target instead.
        let sharp = SurveySummary(survey: survey({ _ in 25 }, keys: MeasureLength.quick.keys), curve: curve)!
        XCTAssertLessThan(Overpull.amounts(for: sharp)[30]!, 0)
    }

    func testStrikeReaderFreezesAtReadTime() {
        var r = StrikeReader()
        let key = 49, t = StrikeReader.readTime(key)
        // Pitch drifts from +3 down to 0 as the note rings; read time picks one moment.
        var age = 0.05
        r.feed(onsetAge: age, cents: nil, key: key)
        XCTAssertEqual(r.strikes, 1)
        while age < 2 {
            age += 0.08
            r.feed(onsetAge: age, cents: 3 - 1.5 * age, key: key)
        }
        XCTAssertEqual(r.frozen ?? 99, 3 - 1.5 * t, accuracy: 0.15)
        // A new strike clears it.
        r.feed(onsetAge: 0.04, cents: nil, key: key)
        XCTAssertEqual(r.strikes, 2)
        XCTAssertNil(r.frozen)
    }

    func testOutlierCheck() {
        var B: [Int: Double] = [:]
        for k in [20, 30, 40, 50, 60] { B[k] = Inharmonicity.typical(k) }
        XCTAssertNil(MeasurementCheck.check(key: 45, B: Inharmonicity.typical(45) * 1.2, offset: -5, otherB: B, otherOffsets: [43: -4, 47: -6]))
        if case .unusualStiffness = MeasurementCheck.check(key: 45, B: Inharmonicity.typical(45) * 4, offset: -5, otherB: B, otherOffsets: [:]) {} else { XCTFail("stiffness outlier missed") }
        if case .unusualPitch(let c) = MeasurementCheck.check(key: 45, B: nil, offset: -40, otherB: [:], otherOffsets: [43: -4, 47: -6, 49: -5]) {
            XCTAssertEqual(c, -35, accuracy: 1)
        } else { XCTFail("pitch outlier missed") }
    }

    func testGuidedOrder() {
        let order = GuidedPlan.order
        XCTAssertEqual(order.count, 88)
        XCTAssertEqual(Set(order).count, 88)
        XCTAssertEqual(order.first, 49)
        XCTAssertEqual(Array(order[1...3]), [37, 38, 39])
        XCTAssertEqual(order.last, 1)
        XCTAssertEqual(GuidedPlan.pitchRaiseOrder, Array(1...88))
        XCTAssertEqual(GuidedPlan.strings(for: 5), 1)
        XCTAssertEqual(GuidedPlan.strings(for: 20), 2)
        XCTAssertEqual(GuidedPlan.strings(for: 49), 3)
    }

    func testPinCheck() {
        var good = PinCheck()
        XCTAssertEqual(good.record(0.2), .inProgress)
        XCTAssertEqual(good.record(-0.4), .inProgress)
        XCTAssertEqual(good.record(0.1), .passed)
        var slipped = PinCheck()
        slipped.record(0.3)
        XCTAssertEqual(slipped.record(-2.4), .slipped(cents: -2.4))
        var drifting = PinCheck()
        drifting.record(-0.1)
        XCTAssertEqual(drifting.record(-1.3), .slipped(cents: -1.3))
    }
}

final class SkipSuggestionTests: XCTestCase {
    func testSkipReasons() {
        let k = 70
        let t = Inharmonicity.typical(k)
        var neighbours: [Int: Double] = [:]
        for n in [60, 63, 66, 69, 72] { neighbours[n] = Inharmonicity.typical(n) }
        XCTAssertFalse(MeasurementCheck.suggestsSkips(60))
        XCTAssertTrue(MeasurementCheck.suggestsSkips(61))
        // Consistent and in line with the neighbours: no suggestion.
        XCTAssertNil(MeasurementCheck.skipReason(key: k, frameBs: [t, t * 1.05, t * 0.97, t * 1.02], otherB: neighbours))
        XCTAssertEqual(MeasurementCheck.skipReason(key: k, frameBs: [t, t], otherB: neighbours), .tooFewReadings)
        XCTAssertEqual(MeasurementCheck.skipReason(key: k, frameBs: [t, t * 3, t / 3, t * 2.5, t / 2.5], otherB: neighbours), .inconsistent)
        if case .farFromNeighbours(let r)? = MeasurementCheck.skipReason(key: k, frameBs: [t / 2, t / 2, t / 2.1], otherB: neighbours) {
            XCTAssertEqual(r, 0.5, accuracy: 0.05)
        } else { XCTFail("expected farFromNeighbours") }
    }
}

final class StiffnessOutlierTests: XCTestCase {
    /// A misread note (like B0 read 40× too stiff) is left out of the fit
    /// instead of dragging its neighbours up.
    func testEstimateIgnoresWildNote() {
        var s: [Int: [Double]] = [:]
        for k in 1...12 { s[k] = Array(repeating: Inharmonicity.typical(k), count: 5) }
        let clean = InharmonicityEstimator.estimate(samples: s)
        s[3] = Array(repeating: Inharmonicity.typical(3) * 40, count: 5)
        let est = InharmonicityEstimator.estimate(samples: s)
        for k in [1, 2, 3, 4, 5] { XCTAssertEqual(est[k] / clean[k], 1, accuracy: 0.03, "key \(k)") }
    }

    /// Early in a pass (fewer than 4 notes to compare with) a wildly-off
    /// reading is still caught, against a typical piano.
    func testEarlyBassCheckedAgainstTypical() {
        let others = [1: Inharmonicity.typical(1), 2: Inharmonicity.typical(2)]
        if case .unusualStiffness? = MeasurementCheck.check(key: 3, B: Inharmonicity.typical(3) * 40, offset: 0, otherB: others, otherOffsets: [:]) {} else {
            XCTFail("expected unusual stiffness")
        }
        XCTAssertNil(MeasurementCheck.check(key: 3, B: Inharmonicity.typical(3) * 1.5, offset: 0, otherB: others, otherOffsets: [:]))
    }
}
