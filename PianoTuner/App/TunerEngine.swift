import AVFoundation
import Observation
import SwiftUI
import UIKit

/// Runs the analyzer on a background queue at a fixed rate.
private final class AnalysisWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "piano.analysis", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var analyzer: PianoAnalyzer?
    private let lock = NSLock()
    private var _request: AnalysisRequest
    private var _muteUntil = Date.distantPast
    private var _resetPending = false

    init(request: AnalysisRequest) { _request = request }

    var request: AnalysisRequest {
        get { lock.lock(); defer { lock.unlock() }; return _request }
        set { lock.lock(); _request = newValue; lock.unlock() }
    }

    func mute(until date: Date) {
        lock.lock(); _muteUntil = date; _resetPending = true; lock.unlock()
    }

    func resetDetection() {
        lock.lock(); _resetPending = true; lock.unlock()
    }

    func start(ring: SampleRing, sampleRate: Double, onResult: @escaping (AnalysisResult) -> Void) {
        stop()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.1, repeating: .milliseconds(80), leeway: .milliseconds(10))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            if self.analyzer?.sampleRate != sampleRate { self.analyzer = PianoAnalyzer(sampleRate: sampleRate) }
            self.lock.lock()
            let request = self._request
            let muted = Date() < self._muteUntil
            let reset = self._resetPending
            self._resetPending = false
            self.lock.unlock()
            if reset { self.analyzer?.reset() }
            if muted { ring.clear(); return }
            // 3 s of audio: long enough to see slow beating between strings.
            let samples = ring.latest(Int(sampleRate * 3))
            guard let result = self.analyzer?.analyze(samples, request: request) else { return }
            DispatchQueue.main.async { onResult(result) }
        }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }
}

enum MicPermission { case undetermined, granted, denied }

enum AppTab: Hashable { case tune, piano, guide }

/// Pitch: the normal tuner. Unison: compares strings of the same note by their beating.
enum TunerTool: String, CaseIterable, Identifiable {
    case pitch, unison
    var id: String { rawValue }
    var title: String { self == .pitch ? "Pitch" : "Unison" }
}

/// Plain-language guidance for the current reading.
struct TuneAdvice {
    enum Level { case none, inTune, close, off, farOff }
    let level: Level
    let flat: Bool
    let title: String
    let detail: String

    var color: Color {
        switch level {
        case .none: return .secondary
        case .inTune: return Theme.inTune
        default: return flat ? Theme.flat : Theme.sharp
        }
    }

    static func make(cents: Double?, live: Bool, tolerance: Double = 1) -> TuneAdvice {
        guard let c = cents else {
            return TuneAdvice(level: .none, flat: false, title: "Play a note", detail: "Strike one key firmly and let it ring.")
        }
        let a = abs(c)
        let low = c < 0
        if a <= tolerance {
            return TuneAdvice(level: .inTune, flat: low, title: "In tune",
                              detail: live ? "Hold steady…" : "Nicely done. Play the next note.")
        }
        if a <= 5 {
            return TuneAdvice(level: .close, flat: low, title: low ? "Almost — a touch low" : "Almost — a touch high",
                              detail: low ? "Nudge the pin very slightly clockwise." : "Ease the pin back a little, then nudge it up to pitch.")
        }
        if a <= 20 {
            return TuneAdvice(level: .off, flat: low, title: low ? "Too low (flat)" : "Too high (sharp)",
                              detail: low ? "Turn the tuning pin a little clockwise to tighten." : "Loosen a little below the target, then tighten up to it.")
        }
        return TuneAdvice(level: .farOff, flat: low, title: low ? "Much too low" : "Much too high",
                          detail: low ? "Tighten gradually, a small turn at a time." : "Loosen gradually, then approach the target from below.")
    }
}

/// Progress through a measuring pass.
struct MeasuringState: Equatable {
    enum Status: Equatable { case listening, holding, captured, outlier, skipSuggested, finished }
    var length: MeasureLength
    var keys: [Int]
    var index = 0
    var status: Status = .listening
    var readings: [Double] = []
    /// Per-frame inharmonicity readings for the current key.
    var frameBs: [Double] = []
    /// Why the last capture looks suspicious (status == .outlier).
    var issue: MeasurementCheck.Issue?
    /// Why skipping is suggested (status == .skipSuggested), and the steady pitch heard, if any.
    var skipReason: MeasurementCheck.SkipReason?
    var pendingPitch: Double?
    var captured = 0

    var key: Int? { index < keys.count ? keys[index] : nil }

    /// Seconds the note has been heard so far (first to latest reading).
    var heldFor: Double = 0

    /// Steady readings in a row needed before a note is captured.
    static let steadyNeeded = 6

    /// From C5 up the three strings of a note are rarely perfectly in unison, so
    /// the pitch wobbles by several cents from frame to frame; there a note is
    /// captured once most recent readings agree, using their median.
    static func isTreble(_ key: Int) -> Bool { key >= 52 }
    static let trebleWindow = 8
    /// Median distance (cents) of the treble window's readings from their median.
    static let trebleSpread = 4.0

    /// Shortest time a note must ring before it's captured. Long enough to
    /// collect several stiffness readings; shorter in the treble, which dies away
    /// within about a second.
    static func minHold(_ key: Int) -> Double {
        switch key {
        case ...40: return 1.6
        case ..<52: return 1.3
        case ..<65: return 0.7
        default: return 0.5
        }
    }

    /// Extra time allowed in the treble for a stiffness reading; after it the
    /// pitch is kept and the stiffness comes from the fitted curve.
    static let stiffnessGrace = 0.6

    /// Pitch to record when the current note is steady enough, else nil.
    /// `waitForStiffness`: in the treble, also wait (up to the grace time) for stiffness readings.
    func steadyPitch(key: Int, waitForStiffness: Bool = true) -> Double? {
        guard heldFor >= Self.minHold(key) else { return nil }
        if Self.isTreble(key) {
            let win = Array(readings.suffix(Self.trebleWindow))
            guard win.count >= Self.steadyNeeded else { return nil }
            guard !waitForStiffness || frameBs.count >= 3 || heldFor >= Self.minHold(key) + Self.stiffnessGrace else { return nil }
            let med = InharmonicityEstimator.median(win)
            let mad = InharmonicityEstimator.median(win.map { abs(Cents.between($0, med)) })
            return mad <= Self.trebleSpread ? med : nil
        }
        let recent = readings.suffix(Self.steadyNeeded)
        guard recent.count >= Self.steadyNeeded else { return nil }
        let cs = recent.map { Cents.between($0, recent.first!) }
        guard cs.max()! - cs.min()! < 2.5 else { return nil }
        return recent.sorted()[recent.count / 2]
    }

    /// Steady readings in a row at the end of `readings`.
    var steadyRun: Int {
        guard let last = readings.last else { return 0 }
        var run = 0
        var lo = last, hi = last
        for f in readings.reversed() {
            lo = min(lo, f); hi = max(hi, f)
            if Cents.between(hi, lo) >= 2.5 { break }
            run += 1
        }
        return run
    }

    /// How far the current note is towards being captured (0…1): limited by
    /// both how long it has rung and how steady the latest readings are.
    var holdProgress: Double {
        switch status {
        case .captured, .outlier, .skipSuggested, .finished: return 1
        case .listening: return 0
        case .holding: break
        }
        guard let key else { return 0 }
        let time = heldFor / Self.minHold(key)
        let steady = Self.isTreble(key) ? Double(readings.count) / Double(Self.steadyNeeded)
                                        : Double(steadyRun) / Double(Self.steadyNeeded)
        return max(0, min(1, time, steady))
    }
}

enum BeatTrend { case none, slower, faster }

@MainActor
@Observable
final class TunerEngine {
    // MARK: Persisted
    private(set) var library: PianoLibrary
    private(set) var curve: TuningCurve
    var profile: PianoProfile { library.current }

    // MARK: Navigation
    var selectedTab: AppTab = .tune

    // MARK: Live state
    var permission: MicPermission = .undetermined
    private(set) var isRunning = false
    private(set) var errorMessage: String?

    private(set) var tool: TunerTool = .pitch
    private(set) var autoDetect = true
    private(set) var selectedKey = 49
    private(set) var currentKey: Int?

    /// Deviation from the (effective) target, smoothed for display.
    private(set) var cents: Double?
    private(set) var isLive = false
    private(set) var isStable = false
    private(set) var measuredF1: Double?
    private(set) var levelDB: Float = -120
    private(set) var hasSignal = false
    private(set) var quality: Double = 0
    private(set) var partials: [PartialReading] = []
    private(set) var spectrum: [Float] = []
    private(set) var celebrateKey: Int?
    private(set) var celebrateText = ""
    private(set) var isPlayingReference = false

    // Unison helper
    private(set) var beat: BeatReading?
    private(set) var beatTrend: BeatTrend = .none
    private(set) var unisonClean = false

    // Pin check
    private(set) var pinCheck: PinCheck?
    /// One-off message shown in place of the advice (e.g. "The pin slipped").
    private(set) var notice: String?

    // Measuring pass
    private(set) var measuring: MeasuringState?
    /// When the current measuring note was first heard.
    private var measuringHeardAt: Date?
    /// Keys whose earlier stiffness readings this measuring pass has replaced.
    private var measuringReplaced: Set<Int> = []

    // Fixed read time ("freeze")
    /// Read each note at a fixed moment after the strike for repeatable results.
    var freezeEnabled: Bool = UserDefaults.standard.object(forKey: "freezeReadings") as? Bool ?? true {
        didSet { UserDefaults.standard.set(freezeEnabled, forKey: "freezeReadings") }
    }
    /// The reading frozen at the read time of the latest strike.
    private(set) var frozenCents: Double?
    @ObservationIgnored private var reader = StrikeReader()
    @ObservationIgnored private var lastJudgedStrike = 0

    /// Guided session is paused (kept in the profile) while the user tunes freely.
    private(set) var guidedPaused = false

    private let audio = AudioInput()
    @ObservationIgnored private var lastResult: AnalysisResult?
    /// Bumped whenever recordings are added or removed, so views refresh their stats.
    private(set) var samplesVersion = 0
    private let worker: AnalysisWorker
    private var history: [Double] = []
    private var lastReading = Date.distantPast
    private var inTuneSince: Date?
    private var beatHistory: [(date: Date, rate: Double, depth: Double)] = []
    private var cleanSince: Date?
    private var lastOnsetAge = Double.infinity
    private var strikeActive = false
    private var strikeReadings: [Double] = []
    private var advancing = false
    private let haptics = UINotificationFeedbackGenerator()
    private let tapHaptic = UIImpactFeedbackGenerator(style: .light)
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let lib = PianoLibrary.load()
        library = lib
        let c = lib.current.makeCurve()
        curve = c
        worker = AnalysisWorker(request: AnalysisRequest(curve: c, lockedKey: nil, measuredB: lib.current.measuredB))
        refreshPermission()
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            MainActor.assumeIsolated {
                guard let self else { return }
                if type == .began { self.stop() } else if type == .ended { self.start() }
            }
        })
        restoreSessionStep()
        pushRequest()
    }

    /// Puts the tool and pin check back where a saved guided session left off.
    private func restoreSessionStep() {
        guard guidedActive, let s = session else { tool = .pitch; return }
        tool = s.step == .unison ? .unison : .pitch
        if s.step == .pinCheck { startPinCheck() }
    }

    // MARK: - Derived

    var session: GuidedSession? { profile.session }
    var guidedActive: Bool { measuring == nil && !guidedPaused && session.map { !$0.finished } == true }

    /// The key the app is measuring right now (or showing, when nothing is heard).
    var displayKey: Int { lockedKey ?? currentKey ?? selectedKey }

    private var lockedKey: Int? {
        if let m = measuring { return m.key }
        if guidedActive { return session?.key }
        return autoDetect ? nil : selectedKey
    }

    var isLocked: Bool { lockedKey != nil }

    /// Stiffness of the note being measured, from this strike's readings so far.
    var measuringLiveB: Double? {
        guard let bs = measuring?.frameBs, !bs.isEmpty else { return nil }
        return InharmonicityEstimator.median(bs)
    }

    /// Extra cents added to a key's target (overpull during a pitch raise).
    func targetOffset(_ key: Int) -> Double {
        guard guidedActive, let s = session, s.pitchRaise else { return 0 }
        return s.overpull[key] ?? 0
    }

    func targetF1(_ key: Int) -> Double { curve.targetF1(key) * Cents.ratio(targetOffset(key)) }

    var tolerance: Double { (guidedActive && session?.pitchRaise == true) ? 2 : 1 }

    /// What the big number and advice show: the frozen strike reading when available.
    var readingCents: Double? { freezeEnabled ? (frozenCents ?? cents) : cents }

    var advice: TuneAdvice { TuneAdvice.make(cents: readingCents, live: isLive && frozenCents == nil, tolerance: tolerance) }

    var tunedCount: Int { profile.tuned.count }

    var surveySummary: SurveySummary? { SurveySummary(survey: profile.survey, curve: curve) }

    // MARK: - Permission & lifecycle

    func refreshPermission() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: permission = .granted
        case .denied: permission = .denied
        default: permission = .undetermined
        }
    }

    func requestPermission() async {
        let granted = await AVAudioApplication.requestRecordPermission()
        permission = granted ? .granted : .denied
        if granted { start() }
    }

    func start() {
        guard !isRunning, permission == .granted else { return }
        do {
            try audio.start()
            errorMessage = nil
            isRunning = true
            worker.start(ring: audio.ring, sampleRate: audio.sampleRate) { [weak self] result in
                MainActor.assumeIsolated { self?.apply(result) }
            }
        } catch {
            errorMessage = "Couldn't start the microphone: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard isRunning else { return }
        worker.stop()
        audio.stop()
        isRunning = false
        isLive = false
        hasSignal = false
        levelDB = -120
    }

    // MARK: - Free tuning actions

    func setAutoDetect(_ on: Bool) {
        autoDetect = on
        if !on { currentKey = selectedKey }
        resetReading()
        pushRequest()
        worker.resetDetection()
    }

    /// Tapping a key: locks the tuner to it, or jumps the guided session there.
    func select(key: Int) {
        if guidedActive, var s = session, let i = s.order.firstIndex(of: key) {
            s.index = i
            s.step = .tune
            s.unisonString = 2
            updateProfile(recompute: false) { $0.session = s }
            tool = .pitch
            pinCheck = nil
            notice = nil
        } else {
            selectedKey = key
            autoDetect = false
        }
        currentKey = key
        resetReading()
        pushRequest()
    }

    func step(_ delta: Int) {
        if guidedActive { delta > 0 ? guidedSkip() : guidedBack(); return }
        select(key: min(88, max(1, displayKey + delta)))
    }

    func setTool(_ t: TunerTool) {
        tool = t
        resetBeats()
        pushRequest()
    }

    func playReference() {
        let key = displayKey
        audio.playTone(f1: targetF1(key), inharmonicity: curve.inharmonicity[key])
        worker.mute(until: Date().addingTimeInterval(2.5))
        isPlayingReference = true
        resetReading()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            self.isPlayingReference = false
        }
    }

    // MARK: - Sample recording

    /// Saves the last 5 seconds of audio and the current readings to Documents/Samples.
    @discardableResult
    func recordSample() -> Bool {
        guard isRunning else { return false }
        let rate = audio.sampleRate
        let audioSamples = audio.ring.latest(Int(rate * 5))
        guard audioSamples.count > Int(rate * 0.5) else { return false }
        let key = displayKey
        let r = lastResult
        let info = SampleInfo(
            recordedAt: Date(),
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
            pianoName: profile.name, pianoKind: profile.kind.rawValue, a4: profile.a4, style: profile.style.title,
            sampleRate: rate, seconds: Double(audioSamples.count) / rate,
            mode: measuring != nil ? "measuring" : (guidedActive ? "guided" : (autoDetect ? "auto" : "locked")),
            tool: tool.rawValue, key: key, note: PianoKeys.name(key), detectedKey: r?.key,
            liveCents: cents, steadyCents: frozenCents, steadyReadingsEnabled: freezeEnabled,
            measuredF1: measuredF1, targetF1: targetF1(key),
            curveCentsFromET: curve.cents[key], curveInharmonicity: curve.inharmonicity[key],
            frameInharmonicity: r?.measuredB, quality: quality, levelDB: Double(levelDB),
            onsetAgeSeconds: r.flatMap { $0.onsetAge.isFinite ? $0.onsetAge : nil },
            beatsPerSecond: beat?.rate, beatDepthDB: beat?.depthDB,
            partials: partials.map { .init(n: $0.n, frequency: $0.frequency, snr: Double($0.snr), cents: $0.cents) })
        do {
            _ = try SampleStore.save(samples: audioSamples, sampleRate: rate, info: info)
            samplesVersion += 1
            tapHaptic.impactOccurred()
            celebrate(key, text: "Sample saved")
            return true
        } catch {
            notice = "Couldn't save the sample: \(error.localizedDescription)"
            return false
        }
    }

    func deleteAllSamples() {
        SampleStore.deleteAll()
        samplesVersion += 1
    }

    // MARK: - Pin check

    func startPinCheck() {
        pinCheck = PinCheck(tolerance: tolerance)
        strikeActive = false
        strikeReadings = []
        notice = nil
    }

    func cancelPinCheck() {
        pinCheck = nil
        if guidedActive, session?.step == .pinCheck { finishPinStep() }
    }

    private func trackStrikes(_ r: AnalysisResult, rawCents: Double?) {
        defer { lastOnsetAge = r.onsetAge }
        guard pinCheck != nil else { return }
        if r.onsetAge < 0.25 && r.onsetAge < lastOnsetAge - 0.05 {
            #if DEBUG
            NSLog("PINCHECK strike start onsetAge=%.3f last=%.3f", r.onsetAge, lastOnsetAge)
            #endif
            strikeActive = true
            strikeReadings = []
        }
        guard strikeActive else { return }
        if let c = rawCents, (0.3...1.3).contains(r.onsetAge) { strikeReadings.append(c) }
        if r.onsetAge > 1.3 || r.onsetAge == .infinity {
            strikeActive = false
            guard strikeReadings.count >= 3 else { return }
            let sorted = strikeReadings.sorted()
            let median = sorted[sorted.count / 2]
            pinCheck?.record(median)
            #if DEBUG
            NSLog("PINCHECK strike recorded %.2f from %d readings", median, strikeReadings.count)
            #endif
            tapHaptic.impactOccurred()
            switch pinCheck?.outcome {
            case .passed:
                pinCheck = nil
                haptics.notificationOccurred(.success)
                celebrate(displayKey, text: "Pin is set")
                if guidedActive { finishPinStep() }
            case .slipped(let c):
                pinCheck = nil
                haptics.notificationOccurred(.warning)
                notice = String(format: "The pin slipped to %+.1f¢. Retune the note, finishing with a slight upward turn so the pin holds.", c)
                updateProfile(recompute: false) { $0.tuned[self.displayKey] = nil }
                if guidedActive { updateProfile(recompute: false) { $0.session?.step = .tune } }
            default:
                break
            }
        }
    }

    // MARK: - Measuring pass

    func startMeasuring(_ length: MeasureLength) {
        var keys = length.keys(in: profile.keyRange)
        #if DEBUG
        // Debug: `-measureFrom 61` starts the pass at that key (for testing the treble).
        let from = UserDefaults.standard.integer(forKey: "measureFrom")
        if from > 0 { keys = keys.filter { $0 >= from } }
        #endif
        measuring = MeasuringState(length: length, keys: keys)
        measuringReplaced = []
        tool = .pitch
        pinCheck = nil
        notice = nil
        resetReading()
        pushRequest()
    }

    func measuringSkip() { advanceMeasuring(by: 1) }

    /// Accept a reading that was flagged as unusual.
    func measuringKeep() {
        measuring?.captured += 1
        advanceMeasuring(by: 1)
    }

    /// Follow the suggestion to skip a hard-to-measure treble note: its pitch is
    /// kept when it was steady, its stiffness comes from the neighbouring notes.
    func measuringSkipSuggested() {
        guard let m = measuring, let key = m.key else { return }
        updateProfile(recompute: false) {
            $0.inharmonicitySamples[key] = nil
            if let p = m.pendingPitch { $0.survey[key] = SurveyNote(f1: p, date: Date()) }
        }
        advanceMeasuring(by: 1)
    }

    /// Keep a treble note's readings even though skipping was suggested.
    func measuringKeepSuggested() {
        guard let m = measuring, let key = m.key else { return }
        if let p = m.pendingPitch {
            updateProfile(recompute: false) { $0.survey[key] = SurveyNote(f1: p, date: Date()) }
        }
        measuring?.captured += 1
        advanceMeasuring(by: 1)
    }

    /// Throw away the current note's reading and measure it again.
    func measuringRetry() {
        guard var m = measuring, let key = m.key else { return }
        updateProfile(recompute: false) {
            $0.survey[key] = nil
            $0.inharmonicitySamples[key] = nil
            $0.partialLevels[key] = nil
        }
        m.readings = []
        m.frameBs = []
        m.heldFor = 0
        m.issue = nil
        m.skipReason = nil
        m.pendingPitch = nil
        m.status = .listening
        measuring = m
        resetReading()
    }

    /// Partial levels in dB relative to the strongest of partials 1–8.
    private static func partialLevels(_ partials: [PartialReading]) -> [Double]? {
        guard partials.count >= 3, let top = partials.map(\.snr).max() else { return nil }
        return (1...8).map { n in partials.first { $0.n == n }.map { Double($0.snr - top) } ?? -60 }
    }
    func measuringBack() { advanceMeasuring(by: -1) }

    func cancelMeasuring() {
        measuring = nil
        resetReading()
        pushRequest()
    }

    /// Closes the results screen.
    func finishMeasuring() { cancelMeasuring() }

    private func advanceMeasuring(by delta: Int) {
        guard var m = measuring else { return }
        m.index = max(0, m.index + delta)
        m.readings = []
        m.frameBs = []
        m.heldFor = 0
        m.issue = nil
        m.skipReason = nil
        m.pendingPitch = nil
        m.status = .listening
        if m.index >= m.keys.count {
            m.status = .finished
            // Recompute with everything learned (stiffness and partial levels).
            updateProfile(recompute: true) { $0.surveyDate = Date() }
        }
        measuring = m
        resetReading()
        pushRequest()
    }

    private func handleMeasuring(_ r: AnalysisResult) {
        guard var m = measuring, m.status != .finished, m.status != .captured, m.status != .outlier,
              m.status != .skipSuggested, let key = m.key,
              r.key == key, let f1 = r.f1, r.quality > 0.15 else { return }
        let now = Date()
        if m.readings.isEmpty { measuringHeardAt = now }
        m.readings.append(f1)
        m.heldFor = now.timeIntervalSince(measuringHeardAt ?? now)
        if let b = r.measuredB { m.frameBs.append(b) }
        m.status = .holding
        // Judge stiffness on the readings that will be saved for this note
        // (they pass a stricter quality gate than every frame does).
        let saved = measuringReplaced.contains(key) ? (profile.inharmonicitySamples[key] ?? []) : []
        let stiffness = saved.count >= 3 ? saved : m.frameBs
        // High treble: suggest skipping a note whose stiffness can't be measured reliably.
        if MeasurementCheck.suggestsSkips(key) {
            let pitch = m.steadyPitch(key: key, waitForStiffness: false)
            let timeUp = m.heldFor >= MeasuringState.minHold(key) + MeasuringState.stiffnessGrace
            var reason: MeasurementCheck.SkipReason?
            if pitch == nil {
                if m.heldFor >= MeasuringState.minHold(key) + 2 { reason = .unsteadyPitch }
            } else if stiffness.count >= 3 || timeUp {
                reason = MeasurementCheck.skipReason(key: key, frameBs: stiffness, otherB: profile.measuredB.filter { $0.key != key },
                                                     typicalScale: profile.kind.inharmonicityScale)
            } else {
                measuring = m
                return
            }
            if let reason {
                m.status = .skipSuggested
                m.skipReason = reason
                m.pendingPitch = pitch
                haptics.notificationOccurred(.warning)
                measuring = m
                return
            }
            if pitch == nil { measuring = m; return }
        }
        if let median = m.steadyPitch(key: key) {
            let levels = Self.partialLevels(r.partials)
            updateProfile(recompute: false) {
                $0.survey[key] = SurveyNote(f1: median, date: Date())
                if let levels { $0.partialLevels[key] = levels }
            }
            // Sanity-check against the notes measured so far.
            let B = stiffness.count >= 3 ? InharmonicityEstimator.median(stiffness) : nil
            let others = (surveySummary?.offsets ?? [:]).filter { $0.key != key }
            if let issue = MeasurementCheck.check(key: key, B: B, offset: Cents.between(median, curve.targetF1(key)),
                                                  otherB: profile.measuredB, otherOffsets: others,
                                                  typicalScale: profile.kind.inharmonicityScale) {
                m.status = .outlier
                m.issue = issue
                haptics.notificationOccurred(.warning)
                measuring = m
                return
            }
            m.status = .captured
            m.captured += 1
            tapHaptic.impactOccurred()
            measuring = m
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(650))
                if self.measuring?.key == key { self.advanceMeasuring(by: 1) }
            }
            return
        }
        measuring = m
    }

    // MARK: - Guided session

    func startGuided(pitchRaise: Bool, unisons: Bool, pins: Bool) {
        var s = GuidedSession()
        s.pitchRaise = pitchRaise
        s.unisonsAsYouGo = unisons
        s.checkPins = pins
        if pitchRaise {
            // Overpull only works when tuning strictly from the bottom up.
            s.order = GuidedPlan.pitchRaiseOrder
            if let summary = surveySummary { s.overpull = Overpull.amounts(for: summary, layout: profile.raiseLayout) }
        }
        let range = profile.keyRange
        s.order = s.order.filter(range.contains)
        updateProfile(recompute: false) {
            $0.session = s
            $0.tuned = [:]
        }
        guidedPaused = false
        tool = .pitch
        pinCheck = nil
        notice = nil
        selectedTab = .tune
        resetReading()
        pushRequest()
    }

    func resumeGuided() {
        guidedPaused = false
        tool = session?.step == .unison ? .unison : .pitch
        if session?.step == .pinCheck { startPinCheck() }
        selectedTab = .tune
        resetReading()
        pushRequest()
    }

    func pauseGuided() {
        guidedPaused = true
        pinCheck = nil
        notice = nil
        tool = .pitch
        resetReading()
        pushRequest()
    }

    func endGuided() {
        updateProfile(recompute: false) { $0.session = nil }
        guidedPaused = false
        pinCheck = nil
        notice = nil
        tool = .pitch
        resetReading()
        pushRequest()
    }

    func guidedSkip() { moveGuided(to: (session?.index ?? 0) + 1) }
    func guidedBack() { moveGuided(to: max(0, (session?.index ?? 0) - 1)) }

    /// Skips the current unison or pin step without leaving the note.
    func guidedSkipStep() {
        guard let s = session else { return }
        switch s.step {
        case .pinCheck: pinCheck = nil; finishPinStep()
        case .unison: finishUnisonString()
        case .tune: guidedSkip()
        }
    }

    private func moveGuided(to index: Int) {
        guard var s = session else { return }
        s.index = index
        s.step = .tune
        s.unisonString = 2
        if s.index >= s.order.count {
            s.finished = true
            let record = TuningRecord(date: Date(), notesTuned: profile.tuned.count, pitchRaise: s.pitchRaise)
            updateProfile(recompute: false) { $0.history.append(record) }
            haptics.notificationOccurred(.success)
        }
        updateProfile(recompute: false) { $0.session = s }
        tool = .pitch
        pinCheck = nil
        notice = nil
        advancing = false
        resetReading()
        pushRequest()
    }

    private func guidedNoteTuned() {
        guard let s = session, !advancing else { return }
        advancing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            self.advancing = false
            guard self.guidedActive, self.session?.index == s.index else { return }
            if s.checkPins {
                self.updateProfile(recompute: false) { $0.session?.step = .pinCheck }
                self.startPinCheck()
            } else {
                self.finishPinStep()
            }
        }
    }

    private func finishPinStep() {
        guard let s = session, let key = s.key else { return }
        if s.unisonsAsYouGo && GuidedPlan.strings(for: key) > 1 {
            updateProfile(recompute: false) {
                $0.session?.step = .unison
                $0.session?.unisonString = 2
            }
            setTool(.unison)
            resetReading()
        } else {
            moveGuided(to: s.index + 1)
        }
    }

    private func finishUnisonString() {
        guard let s = session, let key = s.key else { return }
        if GuidedPlan.strings(for: key) == 3 && s.unisonString == 2 {
            updateProfile(recompute: false) { $0.session?.unisonString = 3 }
            resetBeats()
            resetReading()
        } else {
            moveGuided(to: s.index + 1)
        }
    }

    // MARK: - Pianos

    func selectPiano(_ id: UUID) {
        guard id != library.selectedID else { return }
        measuring = nil
        guidedPaused = false
        pinCheck = nil
        notice = nil
        library.selectedID = id
        library.save()
        curve = profile.makeCurve()
        restoreSessionStep()
        resetReading()
        pushRequest()
    }

    func addPiano(name: String, kind: PianoKind) {
        let p = PianoProfile(name: name.isEmpty ? "Piano \(library.pianos.count + 1)" : name, kind: kind)
        library.pianos.append(p)
        library.save()
        selectPiano(p.id)
    }

    func updatePiano(name: String, kind: PianoKind) {
        updateProfile(recompute: true) {
            $0.name = name.isEmpty ? $0.name : name
            $0.kind = kind
        }
    }

    func deletePiano(_ id: UUID) {
        guard library.pianos.count > 1 else { return }
        let wasCurrent = id == library.selectedID
        library.pianos.removeAll { $0.id == id }
        if wasCurrent { library.selectedID = library.pianos[0].id }
        library.save()
        curve = profile.makeCurve()
        resetReading()
        pushRequest()
    }

    func setA4(_ value: Double) {
        updateProfile(recompute: true) { $0.a4 = min(480, max(400, value)) }
    }

    /// Any change to the open piano's settings; the curve is recalculated.
    func edit(_ change: (inout PianoProfile) -> Void) {
        updateProfile(recompute: true, change)
    }

    func setTemperament(_ t: Temperament, root: Int) {
        updateProfile(recompute: true) { $0.temperament = t; $0.temperamentRoot = root }
    }

    func toggleExcluded(_ key: Int) {
        updateProfile(recompute: true) {
            if $0.excludedStiffness.contains(key) { $0.excludedStiffness.remove(key) } else { $0.excludedStiffness.insert(key) }
        }
    }

    // MARK: - Saved tunings

    func saveCurrentTuning(name: String) {
        let c = profile.calculatedCurve()
        let t = SavedTuning(name: name.isEmpty ? "Tuning \(profile.savedTunings.count + 1)" : name,
                            a4: c.a4, cents: c.cents, styleTitle: profile.style.title,
                            temperamentName: profile.temperament.name)
        updateProfile(recompute: false) { $0.savedTunings.append(t) }
    }

    /// Tune to a saved tuning (or back to the calculated curve with nil).
    func activateTuning(_ id: UUID?) {
        updateProfile(recompute: true) { $0.activeTuningID = id }
    }

    func renameTuning(_ id: UUID, to name: String) {
        updateProfile(recompute: false) {
            if let i = $0.savedTunings.firstIndex(where: { $0.id == id }), !name.isEmpty { $0.savedTunings[i].name = name }
        }
    }

    func deleteTuning(_ id: UUID) {
        updateProfile(recompute: true) {
            $0.savedTunings.removeAll { $0.id == id }
            if $0.activeTuningID == id { $0.activeTuningID = nil }
        }
    }

    // MARK: - Custom temperaments

    func saveCustomTemperament(_ t: Temperament) {
        if let i = library.customTemperaments.firstIndex(where: { $0.id == t.id }) {
            library.customTemperaments[i] = t
        } else {
            library.customTemperaments.append(t)
        }
        library.save()
        // Pianos using this temperament pick up the change.
        for i in library.pianos.indices where library.pianos[i].temperament.id == t.id { library.pianos[i].temperament = t }
        library.save()
        curve = profile.makeCurve()
        pushRequest()
    }

    func deleteCustomTemperament(_ id: String) {
        library.customTemperaments.removeAll { $0.id == id }
        library.save()
    }

    // MARK: - Files

    /// Adds a piano from a file made by Export. Returns its name.
    @discardableResult
    func importPiano(from url: URL) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var piano = try decoder.decode(PianoProfile.self, from: data)
        if library.pianos.contains(where: { $0.id == piano.id }) {
            piano.id = UUID()
            piano.name += " (imported)"
        }
        piano.session = nil
        library.pianos.append(piano)
        library.save()
        return piano.name
    }

    func setRaiseLayout(_ layout: PitchRaiseLayout) {
        updateProfile(recompute: false) { $0.raiseLayout = layout }
    }

    func setStyle(_ style: TuningStyle) {
        updateProfile(recompute: true) { $0.style = style }
    }

    func startNewTuning() {
        updateProfile(recompute: false) { $0.tuned = [:] }
    }

    func forgetMeasurements() {
        updateProfile(recompute: true) {
            $0.inharmonicitySamples = [:]
            $0.survey = [:]
            $0.surveyDate = nil
            $0.tuned = [:]
        }
    }

    // MARK: - Internals

    private func updateProfile(recompute: Bool, _ change: (inout PianoProfile) -> Void) {
        var p = library.current
        change(&p)
        guard p != library.current || recompute else { return }
        if p != library.current {
            library.current = p
            library.save()
        }
        if recompute { curve = p.makeCurve() }
        pushRequest()
    }

    private func pushRequest() {
        #if DEBUG
        AudioInput.simFollowKey = lockedKey ?? currentKey ?? selectedKey
        #endif
        worker.request = AnalysisRequest(curve: curve, lockedKey: lockedKey, measuredB: profile.measuredB,
                                         measureBeats: tool == .unison)
    }

    private func resetReading() {
        history.removeAll()
        cents = nil
        measuredF1 = nil
        partials = []
        isStable = false
        isLive = false
        inTuneSince = nil
        reader.reset()
        frozenCents = nil
        lastJudgedStrike = 0
        resetBeats()
    }

    private func resetBeats() {
        beat = nil
        beatHistory = []
        beatTrend = .none
        unisonClean = false
        cleanSince = nil
    }

    private func celebrate(_ key: Int, text: String) {
        celebrateKey = key
        celebrateText = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            if self.celebrateKey == key { self.celebrateKey = nil }
        }
    }

    private func apply(_ r: AnalysisResult) {
        guard isRunning else { return }
        lastResult = r
        levelDB = r.levelDB
        hasSignal = r.hasSignal
        spectrum = r.display

        if let locked = lockedKey {
            currentKey = locked
        } else if let k = r.key, k != currentKey {
            currentKey = k
            resetReading()
        }
        let now = Date()
        var rawCents: Double?

        if let c = r.cents, let k = r.key, k == displayKey, r.quality > 0.12 {
            let raw = c - targetOffset(k)
            rawCents = raw
            history.append(raw)
            if history.count > 7 { history.removeFirst(history.count - 7) }
            let recent = Array(history.suffix(3)).sorted()
            let median = recent[recent.count / 2]
            if let current = cents, abs(median - current) < 4 {
                cents = current + 0.4 * (median - current)
            } else {
                cents = median
            }
            measuredF1 = r.f1
            partials = r.partials
            quality = r.quality
            lastReading = now
            isLive = true
            if history.count >= 5 {
                let last = history.suffix(5)
                isStable = (last.max()! - last.min()!) < 0.8
            } else {
                isStable = false
            }

            // Learn inharmonicity only from clean readings.
            let fewest = PianoAnalyzer.stiffnessPartialsNeeded(f1: curve.targetF1(k))
            let learn = measuring != nil ? (r.quality > 0.4 && r.partials.count >= fewest)
                                         : (r.quality > 0.6 && isStable && r.partials.count >= fewest + 1)
            // Only touch the (observed) library when a reading is actually added:
            // rewriting it every frame makes SwiftUI rebuild menus and drop taps.
            // A measuring pass replaces each note's earlier readings (once it
            // has a new one): otherwise a note that already held the maximum
            // kept its old values forever, even after re-measuring.
            if r.measuredB != nil, learn, tool == .pitch, measuring?.key == k,
               !measuringReplaced.contains(k) {
                measuringReplaced.insert(k)
                library.current.inharmonicitySamples[k] = nil
            }
            if let B = r.measuredB, learn, tool == .pitch,
               (profile.inharmonicitySamples[k]?.count ?? 0) < PianoProfile.maxSamples {
                var p = library.current
                let recompute = p.addInharmonicity(B, key: k)
                library.current = p
                if recompute {
                    library.save()
                    curve = p.makeCurve()
                    pushRequest()
                }
            }

            if tool == .unison, let b = r.beat { updateBeats(b, now: now) }

            if measuring != nil {
                handleMeasuring(r)
            } else if pinCheck == nil, tool == .pitch, !freezeEnabled || r.onsetAge == .infinity {
                // Without a detected strike, fall back to judging the live reading.
                checkInTune(key: k, now: now)
            }
        } else if now.timeIntervalSince(lastReading) > 0.5 {
            isLive = false
            isStable = false
            inTuneSince = nil
        }
        trackStrikes(r, rawCents: rawCents)

        // Fixed read time: freeze the reading at the same moment after every strike.
        reader.feed(onsetAge: r.onsetAge, cents: rawCents, key: displayKey)
        if frozenCents != reader.frozen { frozenCents = reader.frozen }
        if freezeEnabled, measuring == nil, pinCheck == nil, tool == .pitch,
           let f = reader.frozen, reader.strikes != lastJudgedStrike {
            lastJudgedStrike = reader.strikes
            if abs(f) <= tolerance { markTuned(displayKey, cents: f, now: now) }
        }
    }

    private func checkInTune(key: Int, now: Date) {
        guard let c = cents, abs(c) <= tolerance, isStable else { inTuneSince = nil; return }
        if inTuneSince == nil { inTuneSince = now }
        guard now.timeIntervalSince(inTuneSince!) >= 0.8 else { return }
        markTuned(key, cents: c, now: now)
    }

    private func markTuned(_ key: Int, cents c: Double, now: Date) {
        let previous = profile.tuned[key]
        if previous == nil || now.timeIntervalSince(previous!.date) > 5 {
            updateProfile(recompute: false) { $0.tuned[key] = .init(cents: c, date: now) }
            notice = nil
            haptics.notificationOccurred(.success)
            celebrate(key, text: "\(PianoKeys.name(key)) tuned")
            if guidedActive, session?.step == .tune { guidedNoteTuned() }
        }
    }

    private func updateBeats(_ b: BeatReading, now: Date) {
        beatHistory.append((now, b.rate, b.depthDB))
        beatHistory.removeAll { now.timeIntervalSince($0.date) > 3 }
        let recent = beatHistory.suffix(5)
        let rate = recent.map(\.rate).sorted()[recent.count / 2]
        let depth = recent.map(\.depth).sorted()[recent.count / 2]
        beat = BeatReading(rate: rate, depthDB: depth, partial: b.partial, partialHz: b.partialHz)
        if let old = beatHistory.first(where: { now.timeIntervalSince($0.date) >= 1.2 }) {
            if rate < old.rate * 0.8 { beatTrend = .slower } else if rate > old.rate * 1.25 { beatTrend = .faster }
        }
        let clean = depth < 1.5
        unisonClean = clean
        if clean {
            if cleanSince == nil { cleanSince = now }
            if now.timeIntervalSince(cleanSince!) >= 1.5 {
                cleanSince = .distantFuture // fire once per note
                haptics.notificationOccurred(.success)
                celebrate(displayKey, text: "Strings agree")
                if guidedActive, session?.step == .unison {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(900))
                        if self.guidedActive, self.session?.step == .unison { self.finishUnisonString() }
                    }
                }
            }
        } else {
            cleanSince = nil
        }
    }
}
