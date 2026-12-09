import Accelerate
import Foundation

/// A magnitude spectrum in dB (0 dB ≈ full-scale sine) with helpers for
/// finding and precisely locating peaks.
struct Spectrum {
    let db: [Float]
    let binHz: Double
    /// Bins per bin of the un-padded transform (zero-padding factor).
    let pad: Int
    /// Local noise floor (dB) per bin, filled lazily by `computeFloor`.
    private(set) var floor: [Float] = []

    var count: Int { db.count }

    func bin(for frequency: Double) -> Int { Int((frequency / binHz).rounded()) }

    /// Block-median noise floor up to `maxHz`.
    mutating func computeFloor(maxHz: Double) {
        let n = min(db.count, bin(for: maxHz) + 1)
        var fl = [Float](repeating: -140, count: db.count)
        let block = max(16 * pad, Int(120.0 / binHz))
        var start = 1
        var scratch = [Float]()
        scratch.reserveCapacity(block)
        while start < n {
            let end = min(n, start + block)
            scratch.removeAll(keepingCapacity: true)
            scratch.append(contentsOf: db[start..<end])
            scratch.sort()
            let med = scratch[scratch.count / 2]
            for i in start..<end { fl[i] = med }
            start = end
        }
        if n < db.count { for i in n..<db.count { fl[i] = fl[max(1, n - 1)] } }
        floor = fl
    }

    func snr(at i: Int) -> Float { floor.isEmpty ? db[i] + 140 : db[i] - floor[i] }

    /// Log-parabolic interpolation of a local maximum at bin i.
    func refine(_ i: Int) -> (frequency: Double, db: Float) {
        guard i > 0, i < db.count - 1 else { return (Double(i) * binHz, db[i]) }
        let a = Double(db[i - 1]), b = Double(db[i]), c = Double(db[i + 1])
        let denom = a - 2 * b + c
        guard denom < 0 else { return (Double(i) * binHz, db[i]) }
        let p = 0.5 * (a - c) / denom
        let peak = b - 0.25 * (a - c) * p
        return ((Double(i) + p) * binHz, Float(peak))
    }

    /// Strongest local maximum within [lo, hi] Hz that is not on the range edge.
    func strongestPeak(from lo: Double, to hi: Double) -> Int? {
        let a = max(2, Int((lo / binHz).rounded(.down)))
        let b = min(db.count - 3, Int((hi / binHz).rounded(.up)))
        guard b > a else { return nil }
        var best = -1
        var bestDB: Float = -.infinity
        for i in a...b where db[i] > bestDB {
            bestDB = db[i]; best = i
        }
        guard best > a, best < b else {
            // Maximum sits on the edge: only accept it if it is a true local max.
            if best >= 1, best < db.count - 1, db[best] > db[best - 1], db[best] > db[best + 1] { return best }
            return nil
        }
        return best
    }

    /// All local maxima at least `minSNR` dB above the floor.
    func peaks(minHz: Double, maxHz: Double, minSNR: Float, limit: Int) -> [(frequency: Double, db: Float, snr: Float)] {
        let a = max(2 * pad, bin(for: minHz))
        let b = min(db.count - 2 * pad - 1, bin(for: maxHz))
        guard b > a else { return [] }
        let reach = 2 * pad
        var out: [(Double, Float, Float)] = []
        var i = a
        while i <= b {
            let v = db[i]
            if snr(at: i) >= minSNR {
                var isMax = true
                var j = i - reach
                while j <= i + reach {
                    if j != i && (db[j] > v || (db[j] == v && j < i)) { isMax = false; break }
                    j += 1
                }
                if isMax {
                    let r = refine(i)
                    out.append((r.frequency, r.db, snr(at: i)))
                    i += reach
                    continue
                }
            }
            i += 1
        }
        if out.count > limit {
            out.sort { $0.2 > $1.2 }
            out = Array(out.prefix(limit))
            out.sort { $0.0 < $1.0 }
        }
        return out.map { (frequency: $0.0, db: $0.1, snr: $0.2) }
    }
}

/// Reusable FFT engine (not thread-safe; use one per analysis queue).
final class SpectrumEngine {
    let sampleRate: Double
    let maxLog2n: vDSP_Length
    private let setup: FFTSetup
    private var buffer: [Float]
    private var realp: [Float]
    private var imagp: [Float]
    private var power: [Float]
    private var windows: [Int: [Float]] = [:]

    init(sampleRate: Double, maxSize: Int = 1 << 17) {
        self.sampleRate = sampleRate
        let log2n = vDSP_Length(log2(Double(maxSize)).rounded(.up))
        maxLog2n = log2n
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        let n = 1 << Int(log2n)
        buffer = [Float](repeating: 0, count: n)
        realp = [Float](repeating: 0, count: n / 2)
        imagp = [Float](repeating: 0, count: n / 2)
        power = [Float](repeating: 0, count: n / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    private func hann(_ length: Int) -> [Float] {
        if let w = windows[length] { return w }
        var w = [Float](repeating: 0, count: length)
        vDSP_hann_window(&w, vDSP_Length(length), Int32(vDSP_HANN_DENORM))
        if windows.count > 16 { windows.removeAll() }
        windows[length] = w
        return w
    }

    /// Hann-windowed, zero-padded magnitude spectrum of `samples`.
    func spectrum(of samples: ArraySlice<Float>, pad: Int) -> Spectrum {
        let length = samples.count
        var log2n = vDSP_Length(log2(Double(max(length, 64))).rounded(.up))
        log2n += vDSP_Length(log2(Double(pad)).rounded())
        log2n = min(log2n, maxLog2n)
        let n = 1 << Int(log2n)
        let used = min(length, n)
        let slice = samples.suffix(used)

        // Remove DC, apply window.
        var mean: Float = 0
        let window = hann(used)
        buffer.withUnsafeMutableBufferPointer { buf in
            slice.withUnsafeBufferPointer { src in
                vDSP_meanv(src.baseAddress!, 1, &mean, vDSP_Length(used))
                var negMean = -mean
                vDSP_vsadd(src.baseAddress!, 1, &negMean, buf.baseAddress!, 1, vDSP_Length(used))
            }
            window.withUnsafeBufferPointer { w in
                vDSP_vmul(buf.baseAddress!, 1, w.baseAddress!, 1, buf.baseAddress!, 1, vDSP_Length(used))
            }
            if n > used { vDSP_vclr(buf.baseAddress! + used, 1, vDSP_Length(n - used)) }
        }

        let half = n / 2
        var db = [Float](repeating: 0, count: half)
        realp.withUnsafeMutableBufferPointer { rp in
            imagp.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                buffer.withUnsafeBufferPointer { buf in
                    buf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cplx in
                        vDSP_ctoz(cplx, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                power.withUnsafeMutableBufferPointer { pw in
                    vDSP_zvmags(&split, 1, pw.baseAddress!, 1, vDSP_Length(half))
                    pw[0] = 0
                    // Normalise so a full-scale sine reads ~0 dB: |Z| = A * L / 2.
                    let norm = Float(used) / 2
                    var scale = 1 / (norm * norm)
                    vDSP_vsmul(pw.baseAddress!, 1, &scale, pw.baseAddress!, 1, vDSP_Length(half))
                    var tiny: Float = 1e-14
                    vDSP_vsadd(pw.baseAddress!, 1, &tiny, pw.baseAddress!, 1, vDSP_Length(half))
                    var one: Float = 1
                    db.withUnsafeMutableBufferPointer { d in
                        vDSP_vdbcon(pw.baseAddress!, 1, &one, d.baseAddress!, 1, vDSP_Length(half), 0)
                    }
                }
            }
        }
        let effectivePad = max(1, n / max(1, used))
        return Spectrum(db: db, binHz: sampleRate / Double(n), pad: effectivePad)
    }
}
