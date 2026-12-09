import Foundation

/// A pattern of small offsets from equal temperament, one per note name.
struct Temperament: Codable, Equatable, Hashable, Identifiable {
    enum Category: String, Codable, CaseIterable {
        case equal, wellTempered, meantone, pythagorean, just, custom

        var title: String {
            switch self {
            case .equal: return "Equal"
            case .wellTempered: return "Well-tempered"
            case .meantone: return "Meantone"
            case .pythagorean: return "Pythagorean"
            case .just: return "Just"
            case .custom: return "My temperaments"
            }
        }
    }

    var id: String
    var name: String
    var category: Category
    var year: Int?
    var detail: String = ""
    /// Cents from equal temperament for C, C♯, D … B (in the temperament's own key of C).
    var offsets: [Double]

    var isEqual: Bool { offsets.allSatisfy { abs($0) < 0.005 } }

    static let noteNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "G♯", "A", "B♭", "B"]

    /// Pitch class of a piano key (0 = C … 9 = A).
    static func pitchClass(_ key: Int) -> Int { (key + 8) % 12 }

    /// Offsets transposed to `root` (0 = C) and shifted so A is 0, which keeps A4 at concert pitch.
    func offsets(root: Int) -> [Double] {
        let moved = (0..<12).map { offsets[(($0 - root) % 12 + 12) % 12] }
        let a = moved[9]
        return moved.map { $0 - a }
    }

    /// Cents to add to a piano key's target.
    func offset(key: Int, root: Int) -> Double { offsets(root: root)[Self.pitchClass(key)] }

    // MARK: Built-in temperaments

    private static let pythagoreanComma = 1200 * log2(531441.0 / 524288.0)   // 23.46
    private static let syntonicComma = 1200 * log2(81.0 / 80.0)              // 21.51
    private static let schisma = pythagoreanComma - syntonicComma            // 1.95
    private static let pureFifth = 1200 * log2(1.5)

    /// Builds offsets from a chain of 11 fifths starting on pitch class `start`;
    /// `narrowing[i]` is how many cents the i-th fifth is made narrower than pure.
    static func fifthChain(start: Int, narrowing: [Double]) -> [Double] {
        precondition(narrowing.count == 11)
        var pitch = [Double](repeating: 0, count: 12)
        var pc = start, cents = 0.0
        pitch[pc] = 0
        for n in narrowing {
            cents += pureFifth - n
            pc = (pc + 7) % 12
            pitch[pc] = cents
        }
        // Offset of each note from equal temperament, measured from the start note.
        var out = [Double](repeating: 0, count: 12)
        for p in 0..<12 {
            let steps = ((p - start) % 12 + 12) % 12
            let raw = pitch[p] - 100 * Double(steps)
            out[p] = raw - 1200 * (raw / 1200).rounded()
        }
        let c = out[0]
        return out.map { $0 - c }
    }

    private static func ratios(_ r: [Double]) -> [Double] {
        r.enumerated().map { 1200 * log2($0.element) - 100 * Double($0.offset) }
    }

    static let equal = Temperament(id: "equal", name: "Equal", category: .equal, year: nil,
                                   detail: "Every semitone the same size. The standard for modern pianos.",
                                   offsets: Array(repeating: 0, count: 12))

    static let builtIn: [Temperament] = {
        let P = pythagoreanComma, S = syntonicComma
        func meantone(_ id: String, _ name: String, _ fraction: Double, _ year: Int?, _ detail: String) -> Temperament {
            Temperament(id: id, name: name, category: .meantone, year: year, detail: detail,
                        offsets: fifthChain(start: 3, narrowing: Array(repeating: S * fraction, count: 11)))
        }
        return [
            equal,
            Temperament(id: "werckmeister3", name: "Werckmeister III", category: .wellTempered, year: 1691,
                        detail: "Four fifths narrowed by ¼ Pythagorean comma. Every key usable, each with its own colour.",
                        offsets: fifthChain(start: 0, narrowing: [P / 4, P / 4, P / 4, 0, 0, P / 4, 0, 0, 0, 0, 0])),
            Temperament(id: "kirnberger2", name: "Kirnberger II", category: .wellTempered, year: 1771,
                        detail: "Pure fifths except D–A and A–E (½ syntonic comma each). Pure C–E third.",
                        offsets: fifthChain(start: 0, narrowing: [0, 0, S / 2, S / 2, 0, 0, schisma, 0, 0, 0, 0])),
            Temperament(id: "kirnberger3", name: "Kirnberger III", category: .wellTempered, year: 1779,
                        detail: "C–G–D–A–E narrowed by ¼ syntonic comma; pure C–E third.",
                        offsets: fifthChain(start: 0, narrowing: [S / 4, S / 4, S / 4, S / 4, 0, 0, schisma, 0, 0, 0, 0])),
            Temperament(id: "vallotti", name: "Vallotti", category: .wellTempered, year: 1754,
                        detail: "F–C–G–D–A–E–B narrowed by ⅙ Pythagorean comma, the rest pure. Gentle and popular for early music.",
                        offsets: fifthChain(start: 5, narrowing: Array(repeating: P / 6, count: 6) + Array(repeating: 0, count: 5))),
            Temperament(id: "young2", name: "Young II", category: .wellTempered, year: 1800,
                        detail: "Vallotti's pattern moved up a fifth: C–G–D–A–E–B–F♯ narrowed by ⅙ Pythagorean comma.",
                        offsets: fifthChain(start: 0, narrowing: Array(repeating: P / 6, count: 6) + Array(repeating: 0, count: 5))),
            Temperament(id: "kellner", name: "Kellner (Bach)", category: .wellTempered, year: 1975,
                        detail: "Herbert Kellner's reading of Bach: five fifths narrowed by ⅕ Pythagorean comma.",
                        offsets: fifthChain(start: 0, narrowing: [P / 5, P / 5, P / 5, P / 5, 0, P / 5, 0, 0, 0, 0, 0])),
            Temperament(id: "lehman", name: "Lehman (Bach)", category: .wellTempered, year: 2005,
                        detail: "Bradley Lehman's reading of Bach's title-page drawing: ⅙ and ¹⁄₁₂ comma fifths.",
                        offsets: fifthChain(start: 5, narrowing: Array(repeating: P / 6, count: 5) + [0, 0, 0, P / 12, P / 12, P / 12])),
            meantone("meantone4", "¼-comma meantone", 1.0 / 4, 1523, "Pure major thirds in the common keys; a howling wolf fifth G♯–E♭."),
            meantone("meantone3", "⅓-comma meantone", 1.0 / 3, 1577, "Pure minor thirds; very narrow fifths."),
            meantone("meantone27", "²⁄₇-comma meantone", 2.0 / 7, 1558, "Zarlino's meantone, between ¼ and ⅓ comma."),
            meantone("meantone5", "⅕-comma meantone", 1.0 / 5, nil, "Milder than ¼ comma: thirds a little wide, fifths less narrow."),
            meantone("meantone6", "⅙-comma meantone", 1.0 / 6, 1755, "Silbermann's organ temperament; the mildest common meantone."),
            Temperament(id: "pythagorean", name: "Pythagorean", category: .pythagorean, year: nil,
                        detail: "Eleven pure fifths from E♭ to G♯. Very wide thirds; the wolf falls on G♯–E♭.",
                        offsets: fifthChain(start: 3, narrowing: Array(repeating: 0, count: 11))),
            Temperament(id: "just", name: "Just intonation (C)", category: .just, year: nil,
                        detail: "Pure intervals from C. Beautiful in C major, unusable in distant keys.",
                        offsets: ratios([1, 16.0 / 15, 9.0 / 8, 6.0 / 5, 5.0 / 4, 4.0 / 3, 45.0 / 32, 3.0 / 2, 8.0 / 5, 5.0 / 3, 9.0 / 5, 15.0 / 8])),
        ]
    }()

    static func builtIn(id: String) -> Temperament? { builtIn.first { $0.id == id } }
}
