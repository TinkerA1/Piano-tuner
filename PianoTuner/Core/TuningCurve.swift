import Foundation

/// Target pitch for every key, expressed as cents away from equal temperament.
struct TuningCurve: Equatable {
    let a4: Double
    /// Index 1...88; index 0 unused.
    let cents: [Double]
    /// Inharmonicity used for each key, index 1...88.
    let inharmonicity: [Double]

    func targetF1(_ key: Int) -> Double {
        PianoKeys.etFrequency(key, a4: a4) * Cents.ratio(cents[key])
    }

    /// Target frequency of partial n of the key.
    func targetPartial(_ key: Int, _ n: Int) -> Double {
        targetF1(key) * Inharmonicity.partialFactor(inharmonicity[key], n)
    }

    /// Width in cents (beyond a pure 2:1 ratio of first partials) of an octave
    /// where partial 2m of the lower key matches partial m of the upper key.
    static func octaveWidth(lowerB: Double, upperB: Double, m: Int) -> Double {
        let low = Inharmonicity.partialFactor(lowerB, 2 * m) / Double(2 * m)
        let up = Inharmonicity.partialFactor(upperB, m) / Double(m)
        return 1200.0 * log2(low / up)
    }

    /// How clearly a beat at this frequency is heard (peaks around 800 Hz).
    static func audibility(_ f: Double) -> Double {
        let x = log2(f / 800) / 1.8
        return exp(-0.5 * x * x)
    }

    /// Typical level of partial n (dB below the strongest) when not measured.
    static func typicalLevel(key: Int, partial n: Int) -> Double {
        let slope = key < 30 ? 1.5 : (key < 60 ? 3.0 : 6.0)
        var db = -slope * Double(n - 1)
        if n == 1 && key < 20 { db -= 12 }
        return db
    }

    /// Computes the target for every key by balancing the beat rates of the
    /// style's intervals across the whole keyboard (weighted least squares),
    /// while keeping the curve smooth (equal temperament locally).
    ///
    /// `partialLevels[key][n-1]` are measured partial levels in dB relative to
    /// the strongest partial; missing values use a typical piano spectrum.
    static func compute(a4: Double, inharmonicity B: [Double], style: TuningStyle,
                        temperament: Temperament = .equal, temperamentRoot: Int = 0,
                        partialLevels: [Int: [Double]] = [:]) -> TuningCurve {
        precondition(B.count == 89)
        let n = 88
        var M = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        var v = [Double](repeating: 0, count: n)

        func level(_ key: Int, _ p: Int) -> Double {
            if let levels = partialLevels[key], p - 1 < levels.count { return max(-60, levels[p - 1]) }
            return typicalLevel(key: key, partial: p)
        }
        func cents(_ x: Double) -> Double { 1200 * log2(x) }

        // Interval terms: (c[U] - c[L] - target)² weighted.
        for term in style.weights where term.weight > 0 {
            let semis = term.interval.semitones, lower = term.interval.lower, upper = term.interval.upper
            for L in 1...(88 - semis) {
                let U = L + semis
                let f = PianoKeys.etFrequency(L, a4: a4) * Double(lower)
                guard f < 8000 else { continue }
                let strength = pow(10, (level(L, lower) + level(U, upper)) / 80)
                let w = term.weight / 10 * term.factor(L) * audibility(f) * strength
                guard w > 1e-6 else { continue }
                let target = cents(Inharmonicity.partialFactor(B[L], lower))
                    - cents(Inharmonicity.partialFactor(B[U], upper)) - 100 * Double(semis)
                let i = L - 1, j = U - 1
                M[i][i] += w; M[j][j] += w; M[i][j] -= w; M[j][i] -= w
                v[j] += w * target; v[i] -= w * target
            }
        }
        // Smoothness: second differences keep neighbouring notes evenly tempered.
        let smooth = 2.0
        for k in 1..<(n - 1) {
            let idx = [k - 1, k, k + 1], coef = [1.0, -2.0, 1.0]
            for a in 0..<3 { for b in 0..<3 { M[idx[a]][idx[b]] += smooth * coef[a] * coef[b] } }
        }
        // Anchor A4 at exactly 0.
        M[48][48] += 1e7

        let solution = solve(M, v)
        var c = [Double](repeating: 0, count: 89)
        let temper = temperament.offsets(root: temperamentRoot)
        for k in 1...88 {
            c[k] = solution[k - 1] - solution[48] + style.extraStretch(k) + temper[Temperament.pitchClass(k)]
        }
        return TuningCurve(a4: a4, cents: c, inharmonicity: B)
    }

    /// Gaussian elimination with partial pivoting (the system is small and well-conditioned).
    private static func solve(_ A0: [[Double]], _ b0: [Double]) -> [Double] {
        var A = A0, b = b0
        let n = b.count
        for col in 0..<n {
            var pivot = col
            for r in (col + 1)..<n where abs(A[r][col]) > abs(A[pivot][col]) { pivot = r }
            if pivot != col { A.swapAt(col, pivot); b.swapAt(col, pivot) }
            let d = A[col][col]
            guard abs(d) > 1e-12 else { continue }
            for r in (col + 1)..<n {
                let f = A[r][col] / d
                if f == 0 { continue }
                for k in col..<n { A[r][k] -= f * A[col][k] }
                b[r] -= f * b[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for k in (r + 1)..<n { s -= A[r][k] * x[k] }
            x[r] = abs(A[r][r]) > 1e-12 ? s / A[r][r] : 0
        }
        return x
    }

    static func typical(a4: Double = 440, style: TuningStyle = .balanced) -> TuningCurve {
        var B = [Double](repeating: 0, count: 89)
        for k in PianoKeys.range { B[k] = Inharmonicity.typical(k) }
        return compute(a4: a4, inharmonicity: B, style: style)
    }
}

/// Combines measured inharmonicity with the typical model for unmeasured keys.
enum InharmonicityEstimator {
    /// Median of each key's readings (keys with enough readings only).
    static func perKey(samples: [Int: [Double]], minimum: Int = 3) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for (k, values) in samples where values.count >= minimum && PianoKeys.range.contains(k) {
            out[k] = median(values)
        }
        return out
    }

    /// A measured note more than this far (log10, about 2.5×) from its
    /// neighbours' median is treated as a misreading.
    static let outlierLimit = 0.4

    /// A smooth inharmonicity estimate for every key (index 1...88).
    /// Measurements scale the typical model through a Gaussian-weighted
    /// average of log ratios, so one odd string can't put kinks in the curve.
    /// `typicalScale` adjusts the starting estimate for the piano's size
    /// (small pianos have stiffer strings).
    static func estimate(samples: [Int: [Double]], typicalScale: Double = 1) -> [Double] {
        let measured = perKey(samples: samples)
        let split = breakKey(measured)
        func side(_ k: Int) -> Bool { split.map { k >= $0 } ?? true }
        let all: [(key: Int, r: Double)] = measured.map {
            ($0.key, max(-1, min(1, log10($0.value / (Inharmonicity.typical($0.key) * typicalScale)))))
        }
        // Leave out a note that is wildly off from the notes around it (a
        // misread string), so it can't drag its neighbours along.
        let ratios = all.filter { m in
            let near = all.filter { $0.key != m.key && abs($0.key - m.key) <= 5 && side($0.key) == side(m.key) }.map(\.r)
            return near.count < 2 || abs(m.r - median(near)) <= outlierLimit
        }
        let sigma = 3.5, priorWeight = 0.3
        var B = [Double](repeating: 0, count: 89)
        for k in PianoKeys.range {
            // Strings on the other side of the bass/treble break are a different
            // kind of wire, so they don't inform this key.
            let same = ratios.filter { side($0.key) == side(k) }
            let pool = same.isEmpty ? ratios : same
            let overall = pool.isEmpty ? 0 : median(pool.map(\.r))
            var num = priorWeight * overall, den = priorWeight
            for m in pool {
                let d = Double(k - m.key) / sigma
                let w = exp(-0.5 * d * d)
                num += w * m.r
                den += w
            }
            B[k] = Inharmonicity.typical(k) * typicalScale * pow(10, num / den)
        }
        return B
    }

    /// First key of the plain-wire section, when the measurements show the
    /// jump in stiffness where the wound bass strings end (between keys 20 and 40).
    static func breakKey(_ measured: [Int: Double]) -> Int? {
        let keys = measured.keys.filter { (16...44).contains($0) }.sorted()
        guard keys.count >= 2 else { return nil }
        var best: (key: Int, jump: Double)?
        for (a, b) in zip(keys, keys.dropFirst()) where b - a <= 4 && (21...40).contains(b) {
            let jump = log10(measured[b]! / measured[a]!)
            if jump > 0.25, jump > (best?.jump ?? 0) { best = (b, jump) }
        }
        return best?.key
    }

    static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        let n = s.count
        if n == 0 { return 0 }
        return n % 2 == 1 ? s[n / 2] : 0.5 * (s[n / 2 - 1] + s[n / 2])
    }
}

// MARK: - Interval deviations

extension TuningCurve {
    /// How far an interval starting on `lower` is from beat-free: partial
    /// `interval.upper` of the top note minus partial `interval.lower` of the
    /// bottom note, in cents (positive = wide) and beats per second.
    /// `extra` adds per-key offsets (e.g. how far tuned notes ended up from target).
    func deviation(lower L: Int, _ interval: IntervalKind, extra: [Int: Double] = [:]) -> (cents: Double, beats: Double)? {
        let U = L + interval.semitones
        guard PianoKeys.range.contains(L), PianoKeys.range.contains(U) else { return nil }
        let fl = targetPartial(L, interval.lower) * Cents.ratio(extra[L] ?? 0)
        let fu = targetPartial(U, interval.upper) * Cents.ratio(extra[U] ?? 0)
        return (Cents.between(fu, fl), fu - fl)
    }
}
