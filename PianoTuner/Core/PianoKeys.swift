import Foundation

/// Piano keys are numbered 1...88: key 1 = A0, key 49 = A4, key 88 = C8.
enum PianoKeys {
    static let count = 88
    static let range = 1...88
    static let a4 = 49

    private static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    static func midi(_ key: Int) -> Int { key + 20 }

    /// Equal-tempered frequency of the key's fundamental.
    static func etFrequency(_ key: Int, a4: Double) -> Double {
        a4 * pow(2.0, Double(key - a4Key) / 12.0)
    }

    private static let a4Key = 49

    static func letter(_ key: Int) -> String { names[midi(key) % 12] }
    static func octave(_ key: Int) -> Int { midi(key) / 12 - 1 }
    static func name(_ key: Int) -> String { "\(letter(key))\(octave(key))" }

    static func isBlack(_ key: Int) -> Bool {
        [1, 3, 6, 8, 10].contains(midi(key) % 12)
    }

    /// Nearest key for an arbitrary frequency (ignores stretch).
    static func nearestKey(to frequency: Double, a4: Double) -> Int {
        let k = 49.0 + 12.0 * log2(frequency / a4)
        return min(88, max(1, Int(k.rounded())))
    }
}

enum Cents {
    static func between(_ f: Double, _ ref: Double) -> Double { 1200.0 * log2(f / ref) }
    static func ratio(_ cents: Double) -> Double { pow(2.0, cents / 1200.0) }
}

/// Inharmonic string model: partial n sits at n * f0 * sqrt(1 + B n²).
/// We describe pitch by f1 (the actual first partial), so partial n is
/// f1 * n * sqrt(1 + B n²) / sqrt(1 + B).
enum Inharmonicity {
    static func partialFactor(_ B: Double, _ n: Int) -> Double {
        let nn = Double(n * n)
        return Double(n) * (1.0 + B * nn).squareRoot() / (1.0 + B).squareRoot()
    }

    /// Typical inharmonicity of a piano string when nothing has been measured
    /// yet. Two straight lines in log10(B): falling through the wound bass,
    /// rising through the plain-wire treble.
    static func typical(_ key: Int) -> Double {
        let k = Double(key)
        let bass = -3.35 - (k - 1.0) * 0.026
        let treble = -3.40 + (k - 49.0) * 0.034
        return pow(10.0, max(bass, treble))
    }
}
