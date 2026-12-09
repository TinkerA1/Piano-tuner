import Foundation
import XCTest
@testable import TunerCore

/// Real piano recordings made with the app's Record sample feature
/// (RealSamples/*.wav + *.json). Each is replayed frame by frame the way the
/// app analyses live audio.
enum RealSamples {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("RealSamples")

    struct Sample {
        let name: String
        let note: String
        let key: Int
        let audio: [Float]
        let sampleRate: Double
        let targetF1: Double
        let phoneF1: Double?
        let a4: Double
    }

    static func keyFor(note: String) -> Int? {
        PianoKeys.range.first { PianoKeys.name($0).replacingOccurrences(of: "♯", with: "s") == note }
    }

    static func load() -> [Sample] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { wav in
            let json = wav.deletingPathExtension().appendingPathExtension("json")
            guard let data = try? Data(contentsOf: wav),
                  let meta = (try? JSONSerialization.jsonObject(with: Data(contentsOf: json))) as? [String: Any],
                  let note = meta["note"] as? String, let key = keyFor(note: note) else { return nil }
            // 16-bit mono PCM after the 44-byte header written by SampleStore.
            let pcm = data.dropFirst(44)
            var audio = [Float](repeating: 0, count: pcm.count / 2)
            pcm.withUnsafeBytes { raw in
                for i in 0..<audio.count {
                    let v = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                    audio[i] = Float(v) / 32767
                }
            }
            return Sample(name: wav.deletingPathExtension().lastPathComponent, note: note, key: key, audio: audio,
                          sampleRate: meta["sampleRate"] as? Double ?? 48000,
                          targetF1: meta["targetF1"] as? Double ?? 0, phoneF1: meta["measuredF1"] as? Double,
                          a4: meta["a4"] as? Double ?? 440)
        }
    }

    struct Replay {
        var frames = 0
        var detectedFrames = 0
        var wrongKeys: [Int: Int] = [:]
        var firstDetection: Double?
        var f1s: [Double] = []
        var frozenCents: Double?
        var peakLevel: Float = -200
    }

    /// Replays a recording through the analyzer at the app's 80 ms frame rate.
    static func replay(_ s: Sample, curve: TuningCurve, locked: Bool = false) -> Replay {
        let a = PianoAnalyzer(sampleRate: s.sampleRate)
        var reader = StrikeReader()
        var out = Replay()
        let hop = Int(0.08 * s.sampleRate), window = Int(3 * s.sampleRate)
        var end = Int(0.3 * s.sampleRate)
        while end <= s.audio.count {
            let frame = Array(s.audio[max(0, end - window)..<end])
            let r = a.analyze(frame, request: AnalysisRequest(curve: curve, lockedKey: locked ? s.key : nil))
            out.frames += 1
            out.peakLevel = max(out.peakLevel, r.levelDB)
            if let k = r.key {
                if k == s.key {
                    out.detectedFrames += 1
                    if out.firstDetection == nil { out.firstDetection = Double(end) / s.sampleRate }
                    if let f = r.f1, r.cents != nil { out.f1s.append(f) }
                } else {
                    out.wrongKeys[k, default: 0] += 1
                }
            }
            let cents = (r.key == s.key) ? r.f1.map { Cents.between($0, s.targetF1) } : nil
            reader.feed(onsetAge: r.onsetAge, cents: cents, key: s.key)
            if let f = reader.frozen { out.frozenCents = f }
            end += hop
        }
        return out
    }
}

final class RealSampleTests: XCTestCase {
    /// What some recordings really contain (the app was showing a different note when they were saved).
    static let actualNote: [String: String] = [
        "2026-11-14T104013-A4": "A5",      // A5 played while the app was stuck on A4 (octave bug, fixed)
        "2026-11-14T104403-A5": "noise",   // background noise only
    ]
    /// Unisons with audibly beating strings: pitch readings legitimately wander.
    static let beatingUnisons: Set<String> = ["2026-11-14T104354-A5"]

    func testRealRecordingsStayAccurate() throws {
        let samples = RealSamples.load()
        try XCTSkipIf(samples.isEmpty, "No recordings in RealSamples/")
        let curve = TuningCurve.typical(a4: samples[0].a4)
        for s in samples {
            let actual = Self.actualNote[s.name] ?? s.note
            if actual == "noise" {
                let r = RealSamples.replay(s, curve: curve)
                XCTAssertEqual(r.detectedFrames + r.wrongKeys.values.reduce(0, +), 0, "\(s.name): noise produced a note")
                continue
            }
            let key = RealSamples.keyFor(note: actual)!
            let sample = RealSamples.Sample(name: s.name, note: actual, key: key, audio: s.audio, sampleRate: s.sampleRate,
                                            targetF1: s.targetF1, phoneF1: s.phoneF1, a4: s.a4)
            let r = RealSamples.replay(sample, curve: curve)
            XCTAssertGreaterThanOrEqual(r.detectedFrames, 3, "\(s.name): \(actual) detected in only \(r.detectedFrames) frames")
            XCTAssertLessThanOrEqual(r.wrongKeys.values.reduce(0, +), 2, "\(s.name): wrong notes \(r.wrongKeys)")
            // Accuracy against what the phone measured on the same note.
            guard actual == s.note, !Self.beatingUnisons.contains(s.name), let phone = s.phoneF1, !r.f1s.isEmpty else { continue }
            let median = r.f1s.sorted()[r.f1s.count / 2]
            XCTAssertEqual(Cents.between(median, phone), 0, accuracy: 1.5, "\(s.name): replay vs phone")
        }
    }

    func testReplayReport() throws {
        let samples = RealSamples.load()
        try XCTSkipIf(samples.isEmpty, "No recordings in RealSamples/")
        let curve = TuningCurve.typical(a4: samples[0].a4)
        print("note  file                    peak dB  detected  first(s)  wrong        replay¢  phone¢  steady¢")
        for s in samples {
            let r = RealSamples.replay(s, curve: curve)
            let med = r.f1s.isEmpty ? nil : r.f1s.sorted()[r.f1s.count / 2]
            func c(_ f: Double?) -> String { f.map { String(format: "%+7.2f", Cents.between($0, s.targetF1)) } ?? "      -" }
            let wrong = r.wrongKeys.sorted { $0.value > $1.value }.prefix(2).map { "\(PianoKeys.name($0.key))×\($0.value)" }.joined(separator: " ")
            print(String(format: "%-5@ %@  %6.1f  %3d/%-3d  %8@  %-12@ %@ %@ %@",
                         s.note, String(s.name.prefix(22)), r.peakLevel, r.detectedFrames, r.frames,
                         r.firstDetection.map { String(format: "%.2f", $0) } ?? "-", wrong,
                         c(med), c(s.phoneF1), r.frozenCents.map { String(format: "%+7.2f", $0) } ?? "      -"))
        }
    }
}
