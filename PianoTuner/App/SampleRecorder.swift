import Foundation

/// Everything the app knew at the moment a sample was recorded.
struct SampleInfo: Codable {
    struct Partial: Codable {
        let n: Int
        let frequency: Double
        let snr: Double
        let cents: Double
    }

    var recordedAt: Date
    var appVersion: String
    var pianoName: String
    var pianoKind: String
    var a4: Double
    var style: String
    var sampleRate: Double
    var seconds: Double
    var mode: String
    var tool: String
    var key: Int
    var note: String
    var detectedKey: Int?
    var liveCents: Double?
    var steadyCents: Double?
    var steadyReadingsEnabled: Bool
    var measuredF1: Double?
    var targetF1: Double
    var curveCentsFromET: Double
    var curveInharmonicity: Double
    var frameInharmonicity: Double?
    var quality: Double
    var levelDB: Double
    var onsetAgeSeconds: Double?
    var beatsPerSecond: Double?
    var beatDepthDB: Double?
    var partials: [Partial]
}

/// Saves recent microphone audio as a WAV file plus a JSON file of the app's readings,
/// in Documents/Samples (visible in the Files app).
enum SampleStore {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Samples", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func save(samples: [Float], sampleRate: Double, info: SampleInfo) throws -> [URL] {
        let stamp = ISO8601DateFormatter.string(from: info.recordedAt, timeZone: .current,
                                                formatOptions: [.withFullDate, .withTime])
            .replacingOccurrences(of: ":", with: "")
        let base = "\(stamp)-\(info.note.replacingOccurrences(of: "♯", with: "s"))"
        let wav = folder.appendingPathComponent(base + ".wav")
        let json = folder.appendingPathComponent(base + ".json")
        try wavData(samples, sampleRate: sampleRate).write(to: wav)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(info).write(to: json)
        return [wav, json]
    }

    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Number of recordings and total bytes on disk.
    static func stats() -> (count: Int, bytes: Int) {
        let urls = files()
        let bytes = urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return (urls.filter { $0.pathExtension == "wav" }.count, bytes)
    }

    static func deleteAll() {
        for url in files() { try? FileManager.default.removeItem(at: url) }
    }

    /// 16-bit mono PCM WAV.
    static func wavData(_ samples: [Float], sampleRate: Double) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let rate = UInt32(sampleRate.rounded())
        let dataBytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        d.reserveCapacity(d.count + samples.count * 2)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * 32767)
            withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) }
        }
        return d
    }
}
