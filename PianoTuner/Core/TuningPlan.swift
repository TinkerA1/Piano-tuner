import Foundation

// MARK: - Measuring pass

enum MeasureLength: String, Codable, CaseIterable, Identifiable {
    case quick, everyOther, full
    var id: String { rawValue }

    /// Highest key measured (C7). Above it the strings ring too briefly and show
    /// too few overtones for a reliable stiffness reading, so the fitted curve
    /// is used there (as Pianoscope does).
    static let highestKey = 76

    /// Quick measures every third key (26 notes, including A0, A4 and C7);
    /// every other note steps in whole tones (38 notes, including A4).
    var keys: [Int] { keys(in: PianoKeys.range) }

    func keys(in range: ClosedRange<Int>) -> [Int] {
        let top = min(range.upperBound, Self.highestKey)
        guard range.lowerBound <= top else { return [] }
        let r = range.lowerBound...top
        switch self {
        case .quick: return stride(from: 1, through: 88, by: 3).filter(r.contains)
        case .everyOther: return stride(from: 1, through: 88, by: 2).filter(r.contains)
        case .full: return Array(r)
        }
    }

    var title: String {
        switch self {
        case .quick: return "Quick"
        case .everyOther: return "Every other note"
        case .full: return "Full"
        }
    }

    var detail: String {
        switch self {
        case .quick: return "26 notes, A0–C7 · about 3 minutes"
        case .everyOther: return "38 notes, A0–C7 · about 4 minutes"
        case .full: return "76 notes, A0–C7 · about 8 minutes"
        }
    }
}

/// Pitch of one note as found during the measuring pass.
struct SurveyNote: Codable, Equatable {
    var f1: Double
    var date: Date
}

/// How the piano compares to its targets, built from a measuring pass.
struct SurveySummary: Equatable {
    /// Cents away from each measured key's target (negative = flat).
    let offsets: [Int: Double]
    let median: Double
    /// Typical spread around the median (half the 10th–90th percentile range).
    let spread: Double

    init?(survey: [Int: SurveyNote], curve: TuningCurve) {
        var offs: [Int: Double] = [:]
        for (k, note) in survey where PianoKeys.range.contains(k) {
            offs[k] = Cents.between(note.f1, curve.targetF1(k))
        }
        guard offs.count >= 3 else { return nil }
        offsets = offs
        let sorted = offs.values.sorted()
        median = InharmonicityEstimator.median(sorted)
        func pct(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(p * Double(sorted.count - 1)))] }
        spread = (pct(0.9) - pct(0.1)) / 2
    }

    /// Offset for any key, interpolating between measured keys.
    func offset(_ key: Int) -> Double {
        if let o = offsets[key] { return o }
        let keys = offsets.keys.sorted()
        guard let lo = keys.last(where: { $0 < key }) else { return offsets[keys.first!]! }
        guard let hi = keys.first(where: { $0 > key }) else { return offsets[lo]! }
        let t = Double(key - lo) / Double(hi - lo)
        return offsets[lo]! * (1 - t) + offsets[hi]! * t
    }

    enum Recommendation: Equatable {
        /// Close enough for a normal tuning.
        case fineTune
        /// Far off: tune in two passes, overpulling on the first.
        case pitchCorrection
        /// So far off that a technician should take a look.
        case technician
    }

    var recommendation: Recommendation {
        let m = abs(median)
        if m > 60 { return .technician }
        if m > 8 { return .pitchCorrection }
        return .fineTune
    }

    /// A4 that would match where the piano currently sits.
    func currentPitchA4(from a4: Double) -> Double {
        (a4 * Cents.ratio(median) * 10).rounded() / 10
    }
}

// MARK: - Overpull

/// Where the piano's construction changes how strings interact during a pitch raise.
struct PitchRaiseLayout: Codable, Equatable {
    /// Highest key whose strings cross the bass bridge (default A#2).
    var highestBassBridgeKey = 26
    /// Highest key with wound strings (default A#2).
    var highestWoundKey = 26
    /// Keys directly below each treble plate strut (none by default).
    var trebleStruts: [Int] = []
    /// Never overpull wound strings by more than this (cents).
    var woundLimit = 20.0
    /// Never overpull plain strings by more than this (cents).
    var plainLimit = 35.0
    /// Scales every overpull value (-0.5 = half as much, +0.5 = 50% more).
    var adjustment = 0.0
}

/// When a piano is far off pitch, raising later strings loads the bridge and
/// soundboard, dragging already-tuned strings back down. Tuning bottom to top,
/// each note is set past its target by the drop the remaining work will cause.
enum Overpull {
    /// How strongly the rest of a bridge section pulls an already-tuned note.
    static func coupling(bass: Bool) -> Double { bass ? 0.28 : 0.36 }
    /// Each string also settles back a little on its own.
    static let selfSettling = 0.1

    /// Extra cents to add to each key's target (index 1...88).
    static func amounts(for summary: SurveySummary, layout: PitchRaiseLayout = PitchRaiseLayout()) -> [Int: Double] {
        let off = (0...88).map { $0 == 0 ? 0 : summary.offset($0) }
        func section(_ k: Int) -> ClosedRange<Int> {
            k <= layout.highestBassBridgeKey ? 1...layout.highestBassBridgeKey : (layout.highestBassBridgeKey + 1)...88
        }
        var out: [Int: Double] = [:]
        for k in PianoKeys.range {
            let sec = section(k)
            let later = (k + 1 <= sec.upperBound) ? Array((k + 1)...sec.upperBound) : []
            // Signed average change still to come in this section, and how much of the section remains.
            let laterChange = later.isEmpty ? 0 : later.map { off[$0] }.reduce(0, +) / Double(later.count)
            let remaining = Double(later.count) / Double(sec.count)
            var drop = coupling(bass: sec.lowerBound == 1) * laterChange * remaining + selfSettling * off[k]
            // A plate strut stiffens the frame: notes just below it move less.
            if layout.trebleStruts.contains(where: { (($0 - 3)...$0).contains(k) }) { drop *= 0.6 }
            drop *= 1 + layout.adjustment
            let limit = k <= layout.highestWoundKey ? layout.woundLimit : layout.plainLimit
            let amount = max(-limit, min(limit, -drop))
            if abs(amount) >= 0.5 { out[k] = amount }
        }
        return out
    }
}

// MARK: - Guided tuning order

enum GuidedPlan {
    enum Phase: String, Codable {
        case middle, treble, bass
        var title: String {
            switch self {
            case .middle: return "Middle section"
            case .treble: return "Treble"
            case .bass: return "Bass"
            }
        }
    }

    /// A4 first, then the middle octave up from A3, the treble upwards, the bass downwards.
    static let order: [Int] = [49] + Array(37...48) + Array(50...88) + Array((1...36).reversed())

    /// A pitch raise must go strictly bottom to top so the overpull works as calculated.
    static let pitchRaiseOrder: [Int] = Array(1...88)

    static func phase(of key: Int) -> Phase {
        switch key {
        case 37...49: return .middle
        case 50...88: return .treble
        default: return .bass
        }
    }

    /// Typical number of strings per note (varies a little between pianos).
    static func strings(for key: Int) -> Int {
        switch key {
        case ...10: return 1
        case ...28: return 2
        default: return 3
        }
    }
}

// MARK: - Pin setting check

/// After a note is in tune, the user strikes it hard a few times. A well-set
/// pin keeps the note where it is; a pin that "springs back" drifts.
struct PinCheck: Equatable {
    enum Outcome: Equatable { case inProgress, passed, slipped(cents: Double) }

    var strikesNeeded = 3
    var tolerance = 1.0
    private(set) var strikes: [Double] = []

    var outcome: Outcome {
        guard let last = strikes.last else { return .inProgress }
        if abs(last) > tolerance + 0.5 { return .slipped(cents: last) }
        if strikes.count >= 2, abs(last - strikes[0]) > 1.0, abs(last) > tolerance { return .slipped(cents: last) }
        return strikes.count >= strikesNeeded ? .passed : .inProgress
    }

    @discardableResult
    mutating func record(_ cents: Double) -> Outcome {
        strikes.append(cents)
        return outcome
    }
}

// MARK: - Fixed read time ("freeze")

/// A note's pitch drifts by a few cents as it rings, depending on how hard it was
/// struck. Reading it at the same moment after every strike makes results repeatable.
struct StrikeReader {
    /// The reading taken at the read time of the most recent strike.
    private(set) var frozen: Double?
    private(set) var strikes = 0
    private var lastAge = Double.infinity
    private var window: [Double] = []

    /// Seconds after the strike when the note is read (longer in the bass,
    /// where the analysis needs more time to resolve the partials).
    static func readTime(_ key: Int) -> Double {
        switch key {
        case ...20: return 0.8
        case ...40: return 0.6
        case ...64: return 0.45
        default: return 0.3
        }
    }

    static let halfWindow = 0.15

    /// Feed one analysis frame. Returns true when a new strike began.
    @discardableResult
    mutating func feed(onsetAge: Double, cents: Double?, key: Int) -> Bool {
        var newStrike = false
        if onsetAge < 0.5 && onsetAge < lastAge - 0.05 {
            strikes += 1
            frozen = nil
            window = []
            newStrike = true
        }
        lastAge = onsetAge
        guard onsetAge.isFinite, frozen == nil else { return newStrike }
        let t = Self.readTime(key)
        if let c = cents, abs(onsetAge - t) <= Self.halfWindow { window.append(c) }
        if onsetAge > t + Self.halfWindow, !window.isEmpty {
            frozen = InharmonicityEstimator.median(window)
        }
        return newStrike
    }

    mutating func reset() { self = StrikeReader() }
}

// MARK: - Measurement sanity checks

enum MeasurementCheck {
    /// Why a treble note's stiffness can't be trusted, so skipping it (and
    /// letting the curve fill it in from its neighbours) is the better choice.
    enum SkipReason: Equatable {
        /// Too few clear stiffness readings before the note died away.
        case tooFewReadings
        /// The readings disagree with each other.
        case inconsistent
        /// Far from what the neighbouring strings suggest.
        case farFromNeighbours(ratio: Double)
        /// The pitch never settled.
        case unsteadyPitch
    }

    /// From A5 up, notes ring briefly with few overtones; there the app suggests
    /// skipping notes it can't measure reliably.
    static func suggestsSkips(_ key: Int) -> Bool { key >= 61 }

    /// Spread (median distance from the median, in log10 units) above which a
    /// note's stiffness readings are too inconsistent (about ±30%).
    static let maxStiffnessSpread = 0.12

    static func skipReason(key: Int, frameBs: [Double], otherB: [Int: Double], typicalScale: Double = 1) -> SkipReason? {
        guard frameBs.count >= 3 else { return .tooFewReadings }
        let logs = frameBs.map(log10)
        let med = InharmonicityEstimator.median(logs)
        let spread = InharmonicityEstimator.median(logs.map { abs($0 - med) })
        if spread > maxStiffnessSpread { return .inconsistent }
        let others = otherB.filter { $0.key != key }
        if others.count >= 4 {
            let expected = InharmonicityEstimator.estimate(samples: others.mapValues { [$0, $0, $0] }, typicalScale: typicalScale)[key]
            let ratio = pow(10, med) / expected
            if ratio > 1.6 || ratio < 0.6 { return .farFromNeighbours(ratio: ratio) }
        }
        return nil
    }

    enum Issue: Equatable {
        /// String stiffness far from what the neighbouring strings suggest.
        case unusualStiffness(ratio: Double)
        /// Much further out of tune than the neighbouring notes.
        case unusualPitch(cents: Double)
    }

    static func check(key: Int, B: Double?, offset: Double,
                      otherB: [Int: Double], otherOffsets: [Int: Double], typicalScale: Double = 1) -> Issue? {
        let others = otherB.filter { $0.key != key }
        // Near the end of the wound bass a big jump in stiffness is normal
        // (the first plain-wire string is several times stiffer), so only
        // flag strings there that are too soft.
        let breakZone = (21...40).contains(key)
        if let B, others.count >= 4 {
            let samples = others.mapValues { [$0, $0, $0] }
            let expected = InharmonicityEstimator.estimate(samples: samples, typicalScale: typicalScale)[key]
            let ratio = B / expected
            if (ratio > 2.2 && !breakZone) || ratio < 0.45 { return .unusualStiffness(ratio: ratio) }
        } else if let B {
            // Too few notes measured yet to compare with (the start of a pass):
            // compare with a typical piano instead, allowing a much wider range.
            let ratio = B / (Inharmonicity.typical(key) * typicalScale)
            if (ratio > 4 && !breakZone) || ratio < 0.25 { return .unusualStiffness(ratio: ratio) }
        }
        let near = otherOffsets.filter { $0.key != key && abs($0.key - key) <= 7 }
        if near.count >= 2 {
            let reference = InharmonicityEstimator.median(Array(near.values))
            if abs(offset - reference) > 15 { return .unusualPitch(cents: offset - reference) }
        }
        return nil
    }
}
