import AVFoundation
import Foundation

/// Lock-protected ring buffer of the most recent microphone samples.
final class SampleRing: @unchecked Sendable {
    private var buffer: [Float]
    private var writeIndex = 0
    private var filled = 0
    private let lock = NSLock()

    init(capacity: Int) { buffer = [Float](repeating: 0, count: capacity) }

    func append(_ samples: UnsafePointer<Float>, count: Int) {
        lock.lock(); defer { lock.unlock() }
        let cap = buffer.count
        for i in 0..<count {
            buffer[writeIndex] = samples[i]
            writeIndex = (writeIndex + 1) % cap
        }
        filled = min(cap, filled + count)
    }

    func latest(_ count: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let n = min(count, filled)
        let cap = buffer.count
        var out = [Float](repeating: 0, count: n)
        var idx = (writeIndex - n + cap) % cap
        for i in 0..<n {
            out[i] = buffer[idx]
            idx = (idx + 1) % cap
        }
        return out
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        filled = 0
    }
}

enum AudioInputError: LocalizedError {
    case noInput
    var errorDescription: String? { "No microphone is available." }
}

/// Microphone capture plus a small reference-tone player.
final class AudioInput {
    let ring = SampleRing(capacity: 1 << 18)
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var playerFormat: AVAudioFormat?
    private(set) var sampleRate: Double = 48000
    private(set) var isRunning = false

    func start() throws {
        #if DEBUG
        // Debug-only: `-simulateNote "49:4"` feeds a synthetic piano note
        // (key 49, 4 cents sharp, re-struck every 6 s) instead of the microphone.
        // An optional third value adds a second string that many cents away: "49:0:2".
        if let spec = UserDefaults.standard.string(forKey: "simulateNote") {
            startSimulation(spec)
            isRunning = true
            return
        }
        #endif
        let session = AVAudioSession.sharedInstance()
        // .measurement turns off automatic gain and voice processing, which
        // would otherwise colour the spectrum.
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? session.setPreferredSampleRate(48000)
        try? session.setPreferredIOBufferDuration(0.01)
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioInputError.noInput }
        sampleRate = format.sampleRate

        input.removeTap(onBus: 0)
        let ring = self.ring
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            ring.append(data[0], count: Int(buffer.frameLength))
        }

        if player.engine == nil {
            engine.attach(player)
        }
        let out = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: out)
        playerFormat = out

        engine.prepare()
        try engine.start()
        isRunning = true
    }

    #if DEBUG
    private var simTimer: DispatchSourceTimer?

    /// Debug: in "follow" mode the simulated piano plays whatever key the app is waiting for.
    nonisolated(unsafe) static var simFollowKey = 49

    private func startSimulation(_ spec: String) {
        let follow = spec.hasPrefix("follow")
        let parts = spec.split(separator: ":").compactMap { Double($0) }
        let curve = TuningCurve.typical()
        let sr = 48000.0
        sampleRate = sr

        // follow:<cents> → every key that many cents off, with a little per-key variation.
        func voice(for key: Int) -> [(w: Double, a: Double)] {
            let cents = follow ? (parts.first ?? 0) + 3 * sin(Double(key) * 1.7) : (parts.count > 1 ? parts[1] : 0)
            let B = Inharmonicity.typical(key) * 1.3
            let f1 = curve.targetF1(key) * Cents.ratio(cents)
            let strings = !follow && parts.count > 2 ? [f1, f1 * Cents.ratio(parts[2])] : [f1]
            var partials: [(w: Double, a: Double)] = []
            for base in strings {
                for n in 1...20 {
                    let f = base * Inharmonicity.partialFactor(B, n)
                    if f > 10000 { break }
                    partials.append((2 * .pi * f / sr, (key < 30 && n == 1 ? 0.1 : 1) / pow(Double(n), key > 50 ? 1.8 : 0.9)))
                }
            }
            return partials
        }

        var key = follow ? Self.simFollowKey : Int(parts.first ?? 49)
        var partials = voice(for: key)
        var norm = partials.reduce(0) { $0 + $1.a }
        var i = 0
        var strikeAt = 0
        let chunk = 960
        let ring = self.ring
        var buffer = [Float](repeating: 0, count: chunk)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "sim"))
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler {
            if follow, Self.simFollowKey != key {
                key = Self.simFollowKey
                partials = voice(for: key)
                norm = partials.reduce(0) { $0 + $1.a }
                strikeAt = i  // re-strike for the new key
            }
            for j in 0..<chunk {
                let local = (i + j - strikeAt) % Int(6 * sr)
                let t = Double(local) / sr
                let silent = t < 0.5
                let tt = t - 0.5
                let env = silent ? 0 : min(1, tt / 0.004) * exp(-tt / 2.5)
                var s = 0.0
                if !silent { for p in partials { s += p.a * sin(p.w * Double(i + j)) } }
                buffer[j] = Float(0.2 * env * s / norm + 0.0005 * Double.random(in: -1...1))
            }
            i += chunk
            buffer.withUnsafeBufferPointer { ring.append($0.baseAddress!, count: chunk) }
        }
        simTimer = timer
        timer.resume()
    }
    #endif

    func stop() {
        #if DEBUG
        if let t = simTimer { t.cancel(); simTimer = nil; isRunning = false; ring.clear(); return }
        #endif
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        isRunning = false
        ring.clear()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Plays a soft piano-like reference tone at the given pitch.
    func playTone(f1: Double, inharmonicity B: Double, duration: Double = 2.2) {
        guard isRunning, let format = playerFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(duration * sampleRate)) else { return }
        let frames = Int(duration * sampleRate)
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = buffer.floatChannelData![0]
        var partials: [(w: Double, a: Double)] = []
        for n in 1...8 {
            let f = f1 * Inharmonicity.partialFactor(B, n)
            if f > sampleRate * 0.4 { break }
            // Small phones can't reproduce deep bass, so keep upper partials
            // strong enough for the pitch to be heard.
            partials.append((2 * .pi * f / sampleRate, 0.5 / pow(Double(n), 1.1)))
        }
        let norm = partials.reduce(0) { $0 + $1.a }
        for i in 0..<frames {
            let t = Double(i) / sampleRate
            let env = min(1, t / 0.01) * exp(-t / 0.9) * min(1, (duration - t) / 0.05)
            var s = 0.0
            for p in partials { s += p.a * sin(p.w * Double(i)) }
            data[i] = Float(0.6 * env * s / norm)
        }
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
    }
}
