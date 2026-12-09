import Foundation

/// Beating between strings of a unison, measured on one partial.
struct BeatReading: Equatable {
    /// Beats per second.
    let rate: Double
    /// Peak-to-peak loudness wobble caused by the beating, in dB.
    let depthDB: Double
    /// Which partial was analysed.
    let partial: Int
    let partialHz: Double

    /// How far apart the strings are, in cents.
    var centsApart: Double { 1200 * log2((partialHz + rate) / partialHz) }

    /// No audible beating: the loudness wobble is too small to hear.
    var isClean: Bool { depthDB < 1.5 }
}

/// Finds the beat rate of one partial by tracking its loudness over time and
/// looking for a regular wobble (0.25–12 beats per second).
enum BeatDetector {
    static let minRate = 0.25
    static let maxRate = 12.0

    static func measure(samples: ArraySlice<Float>, sampleRate: Double, frequency f: Double, partial: Int) -> BeatReading? {
        let block = Int(sampleRate * 0.02) // 50 envelope points per second
        let blocks = samples.count / block
        guard blocks >= 40, f > 0, f < sampleRate / 2 else { return nil }

        // Complex demodulation at the partial frequency, averaged per block.
        let w = 2 * Double.pi * f / sampleRate
        let cw = cos(w), sw = sin(w)
        var c = 1.0, s = 0.0
        var env = [Double](repeating: 0, count: blocks)
        let start = samples.startIndex + (samples.count - blocks * block)
        var idx = start
        for b in 0..<blocks {
            var re = 0.0, im = 0.0
            for _ in 0..<block {
                let x = Double(samples[idx])
                re += x * c
                im -= x * s
                let nc = c * cw - s * sw
                s = s * cw + c * sw
                c = nc
                idx += 1
            }
            // Renormalise the oscillator to stop drift.
            let mag = (c * c + s * s).squareRoot()
            c /= mag; s /= mag
            env[b] = (re * re + im * im).squareRoot() / Double(block)
        }
        let peak = env.max() ?? 0
        guard peak > 0 else { return nil }
        let logEnv = env.map { 20 * log10(max($0, peak * 1e-3)) }

        // Remove the note's natural decay (a straight line in dB).
        let n = Double(blocks)
        let meanX = (n - 1) / 2
        let meanY = logEnv.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for (i, y) in logEnv.enumerated() {
            let dx = Double(i) - meanX
            sxy += dx * (y - meanY); sxx += dx * dx
        }
        let slope = sxy / sxx
        let residual = logEnv.enumerated().map { $0.element - (meanY + slope * (Double($0.offset) - meanX)) }

        // Strongest regular wobble in the residual.
        let dt = Double(block) / sampleRate
        let window = (0..<blocks).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / (n - 1)) }
        let wsum = window.reduce(0, +)
        func amplitude(_ rate: Double) -> Double {
            var re = 0.0, im = 0.0
            for i in 0..<blocks {
                let ph = 2 * .pi * rate * Double(i) * dt
                let v = residual[i] * window[i]
                re += v * cos(ph); im -= v * sin(ph)
            }
            return 2 * (re * re + im * im).squareRoot() / wsum
        }
        let lowest = max(minRate, 0.6 / (n * dt))
        var bestRate = lowest, bestAmp = 0.0
        var r = lowest
        while r <= maxRate {
            let a = amplitude(r)
            if a > bestAmp { bestAmp = a; bestRate = r }
            r += 0.05
        }
        // Parabolic refinement.
        let a0 = amplitude(max(lowest, bestRate - 0.05)), a2 = amplitude(bestRate + 0.05)
        let den = a0 - 2 * bestAmp + a2
        if den < 0 { bestRate = max(lowest, bestRate + 0.05 * 0.5 * (a0 - a2) / den) }

        // Peak-to-peak depth; Hann amplitude estimate needs no extra scaling here.
        let rms = (residual.reduce(0) { $0 + $1 * $1 } / n).squareRoot()
        let depth = max(2 * bestAmp, 0)
        // If the "wobble" is mostly irregular noise, treat it as clean.
        let regular = rms > 0 ? (bestAmp / 1.4142) / rms : 0
        return BeatReading(rate: bestRate, depthDB: regular > 0.45 ? depth : min(depth, 1.0), partial: partial, partialHz: f)
    }
}
