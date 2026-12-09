import Foundation

/// A pair of partials the tuning curve can keep beat-free: partial `lower` of
/// the bottom note against partial `upper` of the top note (e.g. 4:2 octave).
struct IntervalKind: Codable, Hashable, Identifiable {
    var lower: Int
    var upper: Int

    var id: String { "\(lower):\(upper)" }

    /// Semitones between the two notes (2:1 → 12, 3:1 → 19).
    var semitones: Int { Int((12 * log2(Double(lower) / Double(upper))).rounded()) }

    var family: String {
        switch semitones {
        case 5: return "Fourth"
        case 7: return "Fifth"
        case 12: return "Octave"
        case 19: return "Twelfth"
        case 24: return "Double octave"
        case 31: return "Nineteenth"
        case 36: return "Triple octave"
        default: return "\(semitones) semitones"
        }
    }

    var title: String { "\(family) \(lower):\(upper)" }

    /// Every interval a tuning style can weight, narrowest first.
    static let all: [IntervalKind] = [
        .init(lower: 4, upper: 3), .init(lower: 8, upper: 6),
        .init(lower: 3, upper: 2), .init(lower: 6, upper: 4),
        .init(lower: 2, upper: 1), .init(lower: 4, upper: 2), .init(lower: 6, upper: 3), .init(lower: 8, upper: 4), .init(lower: 10, upper: 5),
        .init(lower: 3, upper: 1), .init(lower: 6, upper: 2), .init(lower: 9, upper: 3),
        .init(lower: 4, upper: 1), .init(lower: 8, upper: 2),
        .init(lower: 6, upper: 1),
        .init(lower: 8, upper: 1),
    ]

    /// Interval families in display order, each with its partial pairs.
    static var families: [(name: String, kinds: [IntervalKind])] {
        var out: [(String, [IntervalKind])] = []
        for k in all {
            if let i = out.firstIndex(where: { $0.0 == k.family }) { out[i].1.append(k) } else { out.append((k.family, [k])) }
        }
        return out
    }
}

/// How strongly one interval counts in the curve, and over which keys.
struct IntervalWeight: Codable, Equatable, Identifiable {
    var interval: IntervalKind
    /// 0 (ignored) to 10 (keep it as pure as possible).
    var weight: Double
    /// Range of lower notes where the full weight applies.
    var startKey = 1
    var endKey = 88
    /// Semitones over which the weight fades out beyond the range.
    var taper = 6

    var id: String { interval.id }

    /// 0...1 multiplier for an interval starting on `key`.
    func factor(_ key: Int) -> Double {
        let dist = key < startKey ? startKey - key : (key > endKey ? key - endKey : 0)
        if dist == 0 { return 1 }
        guard taper > 0 else { return 0 }
        return max(0, 1 - Double(dist) / Double(taper))
    }
}

/// The ready-made tuning styles.
enum StylePreset: String, Codable, CaseIterable, Identifiable {
    case balanced, octavesPure, fifthsPure, twelfthsPure, nineteenthsPure, custom

    var id: String { rawValue }

    static var presets: [StylePreset] { allCases.filter { $0 != .custom } }

    var title: String {
        switch self {
        case .balanced: return "Balanced"
        case .octavesPure: return "Octaves Pure"
        case .fifthsPure: return "Fifths Pure"
        case .twelfthsPure: return "Twelfths Pure"
        case .nineteenthsPure: return "Nineteenths Pure"
        case .custom: return "Custom"
        }
    }

    var explanation: String {
        switch self {
        case .balanced: return "Balances clean octaves, twelfths and double octaves across the keyboard. Recommended for most pianos."
        case .octavesPure: return "Keeps simple 2:1 octaves beat-free. The least stretch; good for small pianos and playing with other instruments."
        case .fifthsPure: return "Keeps fifths nearly beat-free, with octaves a little wide. A warm, open sound in the middle of the keyboard."
        case .twelfthsPure: return "Keeps twelfths (octave plus a fifth) beat-free. Wider octaves and a brighter treble; popular for grands."
        case .nineteenthsPure: return "Keeps nineteenths (two octaves plus a fifth) beat-free. The widest stretch, for a big concert sound."
        case .custom: return "Your own weighting of each interval, set below."
        }
    }

    /// Interval weights for the preset (custom starts from Balanced).
    var weights: [IntervalWeight] {
        func w(_ l: Int, _ u: Int, _ weight: Double) -> IntervalWeight { IntervalWeight(interval: .init(lower: l, upper: u), weight: weight) }
        switch self {
        case .balanced, .custom:
            return [w(2, 1, 6), w(4, 2, 8), w(6, 3, 4), w(3, 1, 8), w(6, 2, 3), w(4, 1, 5), w(8, 2, 3)]
        case .octavesPure:
            return [w(2, 1, 10), w(4, 2, 2.5), w(4, 1, 3), w(3, 1, 1.5)]
        case .fifthsPure:
            return [w(3, 2, 10), w(6, 4, 3), w(2, 1, 1), w(4, 2, 1.5), w(3, 1, 1)]
        case .twelfthsPure:
            return [w(3, 1, 10), w(6, 2, 3), w(2, 1, 1.5), w(4, 2, 3), w(4, 1, 2)]
        case .nineteenthsPure:
            return [w(6, 1, 10), w(3, 1, 3), w(4, 2, 2), w(2, 1, 1), w(4, 1, 2)]
        }
    }

    /// Every interval, with this preset's weights (0 for the ones it ignores).
    var allWeights: [IntervalWeight] {
        let own = weights
        return IntervalKind.all.map { k in own.first { $0.interval == k } ?? IntervalWeight(interval: k, weight: 0) }
    }
}

/// How the curve is stretched: which intervals are kept clean, plus optional
/// extra stretch at the ends of the keyboard.
struct TuningStyle: Codable, Equatable {
    var preset: StylePreset = .balanced
    /// Interval weights used when `preset` is `.custom`.
    var customWeights: [IntervalWeight] = StylePreset.balanced.allWeights
    /// Extra cents per octave below `bassStart` (positive lowers the bass further).
    var bassStretch = 0.0
    var bassStart = 25          // A2
    /// Extra cents per octave above `trebleStart` (positive raises the treble further).
    var trebleStretch = 0.0
    var trebleStart = 64        // C6

    init(preset: StylePreset = .balanced) { self.preset = preset }

    static let balanced = TuningStyle(preset: .balanced)

    var weights: [IntervalWeight] { preset == .custom ? customWeights : preset.weights }

    var title: String {
        var t = preset.title
        if bassStretch != 0 || trebleStretch != 0 { t += " + stretch" }
        return t
    }

    /// Extra cents added to a key by the bass and treble stretch.
    func extraStretch(_ key: Int) -> Double {
        if key < bassStart { return -bassStretch * Double(bassStart - key) / 12 }
        if key > trebleStart { return trebleStretch * Double(key - trebleStart) / 12 }
        return 0
    }

    private enum CodingKeys: String, CodingKey { case preset, customWeights, bassStretch, bassStart, trebleStretch, trebleStart }

    init(from decoder: Decoder) throws {
        // Earlier versions stored a plain style name ("gentle", "balanced", "concert").
        if let single = try? decoder.singleValueContainer(), let old = try? single.decode(String.self) {
            switch old {
            case "gentle": preset = .octavesPure
            case "concert": preset = .twelfthsPure
            default: preset = StylePreset(rawValue: old) ?? .balanced
            }
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = try c.decodeIfPresent(StylePreset.self, forKey: .preset) ?? .balanced
        customWeights = try c.decodeIfPresent([IntervalWeight].self, forKey: .customWeights) ?? StylePreset.balanced.allWeights
        bassStretch = try c.decodeIfPresent(Double.self, forKey: .bassStretch) ?? 0
        bassStart = try c.decodeIfPresent(Int.self, forKey: .bassStart) ?? 25
        trebleStretch = try c.decodeIfPresent(Double.self, forKey: .trebleStretch) ?? 0
        trebleStart = try c.decodeIfPresent(Int.self, forKey: .trebleStart) ?? 64
    }
}
