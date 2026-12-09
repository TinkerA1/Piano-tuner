import Foundation

enum PianoKind: String, Codable, CaseIterable, Identifiable {
    case spinet, upright, babyGrand, grand
    var id: String { rawValue }

    var title: String {
        switch self {
        case .spinet: return "Spinet / console"
        case .upright: return "Upright"
        case .babyGrand: return "Baby grand"
        case .grand: return "Grand"
        }
    }

    /// Smaller pianos have shorter, stiffer strings (more inharmonicity).
    var inharmonicityScale: Double {
        switch self {
        case .spinet: return 1.5
        case .upright: return 1.0
        case .babyGrand: return 0.8
        case .grand: return 0.6
        }
    }
}

/// Progress through a guided tuning session (saved so it can be resumed).
struct GuidedSession: Codable, Equatable {
    enum Step: String, Codable { case tune, pinCheck, unison }

    var order: [Int] = GuidedPlan.order
    var index = 0
    var step: Step = .tune
    /// Which extra string is being matched during the unison step (2 or 3).
    var unisonString = 2
    var pitchRaise = false
    /// Extra cents per key applied during a pitch raise.
    var overpull: [Int: Double] = [:]
    var unisonsAsYouGo = true
    var checkPins = true
    var startedAt = Date()
    var finished = false

    var key: Int? { index < order.count ? order[index] : nil }
    var progress: Double { Double(index) / Double(order.count) }
}

/// A tuning curve frozen under a name, so the piano can be tuned to exactly
/// the same targets later (even after new measurements).
struct SavedTuning: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var date = Date()
    var a4: Double
    /// Cents from equal temperament per key, index 1...88.
    var cents: [Double]
    var styleTitle: String
    var temperamentName: String
}

struct TuningRecord: Codable, Equatable {
    var date: Date
    var notesTuned: Int
    var pitchRaise: Bool
}

/// Everything the app remembers about one piano.
struct PianoProfile: Codable, Equatable, Identifiable {
    struct TunedNote: Codable, Equatable {
        var cents: Double
        var date: Date
    }

    var id = UUID()
    var name = "My Piano"
    var kind: PianoKind = .upright
    var a4: Double = 440
    var style = TuningStyle.balanced
    var temperament = Temperament.equal
    /// Key the temperament is centred on (0 = C).
    var temperamentRoot = 0
    // Details
    var manufacturer = ""
    var model = ""
    var serialNumber = ""
    var notes = ""
    var createdAt = Date()
    /// Lowest and highest keys on this instrument (1 = A0, 88 = C8).
    var lowestKey = 1
    var highestKey = 88
    /// Keys whose stiffness readings are left out of the fitted curve.
    var excludedStiffness: Set<Int> = []
    var savedTunings: [SavedTuning] = []
    /// When set, the piano is tuned to this saved tuning instead of the calculated curve.
    var activeTuningID: UUID?
    /// Per-key inharmonicity readings (max `maxSamples` each).
    var inharmonicitySamples: [Int: [Double]] = [:]
    /// Keys confirmed in tune during the current tuning.
    var tuned: [Int: TunedNote] = [:]
    /// Pitch of each note found by the last measuring pass.
    var survey: [Int: SurveyNote] = [:]
    var surveyDate: Date?
    var session: GuidedSession?
    var history: [TuningRecord] = []
    /// Measured partial levels per key (dB below the strongest partial, index n-1).
    var partialLevels: [Int: [Double]] = [:]
    /// Construction details used to calculate overpull for a pitch raise.
    var raiseLayout = PitchRaiseLayout()

    static let maxSamples = 9
    static let minSamples = 3

    init(name: String = "My Piano", kind: PianoKind = .upright) {
        self.name = name
        self.kind = kind
    }

    /// Tolerant decoding so data saved by earlier versions still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "My Piano"
        kind = try c.decodeIfPresent(PianoKind.self, forKey: .kind) ?? .upright
        a4 = try c.decodeIfPresent(Double.self, forKey: .a4) ?? 440
        style = (try? c.decodeIfPresent(TuningStyle.self, forKey: .style)) ?? .balanced
        temperament = (try? c.decodeIfPresent(Temperament.self, forKey: .temperament)) ?? .equal
        temperamentRoot = try c.decodeIfPresent(Int.self, forKey: .temperamentRoot) ?? 0
        manufacturer = try c.decodeIfPresent(String.self, forKey: .manufacturer) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        serialNumber = try c.decodeIfPresent(String.self, forKey: .serialNumber) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lowestKey = try c.decodeIfPresent(Int.self, forKey: .lowestKey) ?? 1
        highestKey = try c.decodeIfPresent(Int.self, forKey: .highestKey) ?? 88
        excludedStiffness = try c.decodeIfPresent(Set<Int>.self, forKey: .excludedStiffness) ?? []
        savedTunings = (try? c.decodeIfPresent([SavedTuning].self, forKey: .savedTunings)) ?? []
        activeTuningID = try c.decodeIfPresent(UUID.self, forKey: .activeTuningID)
        inharmonicitySamples = try c.decodeIfPresent([Int: [Double]].self, forKey: .inharmonicitySamples) ?? [:]
        tuned = try c.decodeIfPresent([Int: TunedNote].self, forKey: .tuned) ?? [:]
        survey = try c.decodeIfPresent([Int: SurveyNote].self, forKey: .survey) ?? [:]
        surveyDate = try c.decodeIfPresent(Date.self, forKey: .surveyDate)
        session = try c.decodeIfPresent(GuidedSession.self, forKey: .session)
        history = try c.decodeIfPresent([TuningRecord].self, forKey: .history) ?? []
        partialLevels = try c.decodeIfPresent([Int: [Double]].self, forKey: .partialLevels) ?? [:]
        raiseLayout = try c.decodeIfPresent(PitchRaiseLayout.self, forKey: .raiseLayout) ?? PitchRaiseLayout()
    }

    /// Median measured inharmonicity of each sufficiently measured key.
    var measuredB: [Int: Double] {
        InharmonicityEstimator.perKey(samples: inharmonicitySamples, minimum: Self.minSamples)
    }

    var measuredKeys: Set<Int> { Set(measuredB.keys) }

    var keyRange: ClosedRange<Int> { max(1, lowestKey)...max(max(1, lowestKey), min(88, highestKey)) }

    var activeTuning: SavedTuning? { activeTuningID.flatMap { id in savedTunings.first { $0.id == id } } }

    /// Make and model, e.g. "Yamaha U1", or the piano type when not set.
    var subtitle: String {
        let mm = [manufacturer, model].filter { !$0.isEmpty }.joined(separator: " ")
        return mm.isEmpty ? kind.title : "\(mm) · \(kind.title)"
    }

    /// Stiffness for every key, leaving out readings the user excluded.
    var estimatedB: [Double] {
        InharmonicityEstimator.estimate(samples: inharmonicitySamples.filter { !excludedStiffness.contains($0.key) },
                                        typicalScale: kind.inharmonicityScale)
    }

    /// The calculated curve, ignoring any saved tuning.
    func calculatedCurve() -> TuningCurve {
        TuningCurve.compute(a4: a4, inharmonicity: estimatedB, style: style,
                            temperament: temperament, temperamentRoot: temperamentRoot,
                            partialLevels: partialLevels)
    }

    func makeCurve() -> TuningCurve {
        if let saved = activeTuning, saved.cents.count == 89 {
            return TuningCurve(a4: saved.a4, cents: saved.cents, inharmonicity: estimatedB)
        }
        return calculatedCurve()
    }

    /// The piano as a portable JSON document (Export / Import).
    func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var copy = self
        copy.session = nil
        return try encoder.encode(copy)
    }

    /// Adds a reading; returns true when the curve should be recomputed.
    mutating func addInharmonicity(_ B: Double, key: Int) -> Bool {
        var values = inharmonicitySamples[key, default: []]
        guard values.count < Self.maxSamples else { return false }
        values.append(B)
        inharmonicitySamples[key] = values
        return values.count == Self.minSamples || values.count == Self.maxSamples
    }
}

/// All of the user's pianos.
struct PianoLibrary: Codable, Equatable {
    var pianos: [PianoProfile]
    var selectedID: UUID
    /// Temperaments the user made (shared by all pianos).
    var customTemperaments: [Temperament] = []

    init(pianos: [PianoProfile], selectedID: UUID) {
        self.pianos = pianos
        self.selectedID = selectedID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pianos = try c.decode([PianoProfile].self, forKey: .pianos)
        selectedID = try c.decode(UUID.self, forKey: .selectedID)
        customTemperaments = (try? c.decodeIfPresent([Temperament].self, forKey: .customTemperaments)) ?? []
    }

    var current: PianoProfile {
        get { pianos.first { $0.id == selectedID } ?? pianos[0] }
        set {
            if let i = pianos.firstIndex(where: { $0.id == newValue.id }) { pianos[i] = newValue }
        }
    }

    private static let storageKey = "pianoLibrary.v2"
    private static let legacyKey = "pianoProfile.v1"

    static func load() -> PianoLibrary {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: storageKey),
           let lib = try? JSONDecoder().decode(PianoLibrary.self, from: data), !lib.pianos.isEmpty {
            return lib
        }
        // Migrate the single piano saved by version 1.
        var first = PianoProfile()
        if let data = defaults.data(forKey: legacyKey), let old = try? JSONDecoder().decode(PianoProfile.self, from: data) {
            first = old
        }
        return PianoLibrary(pianos: [first], selectedID: first.id)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
