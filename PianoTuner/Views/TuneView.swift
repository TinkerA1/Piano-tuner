import SwiftUI

struct TuneView: View {
    @Environment(TunerEngine.self) private var tuner
    @Environment(\.verticalSizeClass) private var vSize
    @State private var showDetails = false
    @State private var showBigDisplay = false

    private var landscape: Bool { vSize == .compact }

    var body: some View {
        NavigationStack {
            Group {
                if landscape { landscapeLayout } else { portraitLayout }
            }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(isPresented: $showDetails) { DetailsView().presentationDetents([.medium, .large]) }
            .fullScreenCover(isPresented: $showBigDisplay) { BigDisplayView() }
            .overlay { celebration }
            .animation(.snappy, value: tuner.celebrateKey)
        }
    }

    // MARK: Layouts

    private var portraitLayout: some View {
        VStack(spacing: tuner.guidedActive ? 8 : 12) {
            if let error = tuner.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            if tuner.guidedActive { GuidedBanner().padding(.horizontal) }
            NoteHeader(compact: tuner.guidedActive).padding(.horizontal)
            readingArea(gaugeHeight: tuner.guidedActive ? 96 : 150)
            InstructionCard().padding(.horizontal)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                SignalMeter(levelDB: tuner.levelDB, hasSignal: tuner.hasSignal, playingReference: tuner.isPlayingReference)
                RecordSampleButton()
            }
            .padding(.horizontal)
            keyboard(height: tuner.guidedActive ? 64 : 72)
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    /// Two columns between the floating toolbar and tab bar: reading on the
    /// left, instructions and keyboard on the right.
    private var landscapeLayout: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 4) {
                NoteHeader(compact: true)
                readingArea(gaugeHeight: 74, compact: true)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 8) {
                if tuner.guidedActive { GuidedBanner() }
                InstructionCard()
                HStack(spacing: 12) {
                    SignalMeter(levelDB: tuner.levelDB, hasSignal: tuner.hasSignal, playingReference: tuner.isPlayingReference)
                    RecordSampleButton()
                }
                Spacer(minLength: 0)
                if !tuner.guidedActive {
                    keyboard(height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal)
        .padding(.top, 34)
        .padding(.bottom, 52)
    }

    @ViewBuilder
    private func readingArea(gaugeHeight: CGFloat, compact: Bool = false) -> some View {
        if tuner.tool == .unison {
            UnisonPanel(height: gaugeHeight + (compact ? 60 : 70)).padding(.horizontal, compact ? 0 : 16)
        } else {
            VStack(spacing: compact ? 4 : 6) {
                StrobeView(cents: tuner.cents, live: tuner.isLive, tolerance: tuner.tolerance)
                    .frame(height: compact ? 18 : 26)
                GaugeView(cents: tuner.cents, live: tuner.isLive, tolerance: tuner.tolerance,
                          frozen: tuner.freezeEnabled ? tuner.frozenCents : nil)
                    .frame(height: gaugeHeight)
                CentsReadout(size: compact ? 24 : 32)
            }
            .padding(.horizontal, compact ? 0 : 16)
        }
    }

    private func keyboard(height: CGFloat) -> some View {
        KeyboardStrip(currentKey: tuner.isLocked || tuner.currentKey != nil ? tuner.displayKey : nil,
                      tuned: Set(tuner.profile.tuned.keys), height: height) { tuner.select(key: $0) }
    }

    // Toolbar items are separate views so the 12-per-second reading updates don't
    // rebuild them (a rebuilt menu loses taps).
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { ReferenceToneButton() }
        ToolbarItem(placement: .principal) { ToolPicker() }
        ToolbarItem(placement: .topBarTrailing) {
            MoreMenu(showBigDisplay: $showBigDisplay, showDetails: $showDetails)
        }
    }

    @ViewBuilder private var celebration: some View {
        if tuner.celebrateKey != nil {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 44, weight: .regular))
                Text(tuner.celebrateText).font(.headline)
            }
            .foregroundStyle(Theme.inTune)
            .padding(22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .transition(.scale(scale: 0.9).combined(with: .opacity))
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Pieces

struct NoteHeader: View {
    @Environment(TunerEngine.self) private var tuner
    var compact = false

    var body: some View {
        let key = tuner.displayKey
        let hasNote = tuner.currentKey != nil || tuner.isLocked
        let showArrows = tuner.isLocked
        HStack(alignment: .center) {
            arrow("chevron.left", label: "Previous note") { tuner.step(-1) }.opacity(showArrows ? 1 : 0)
            Spacer()
            VStack(spacing: 2) {
                HStack(alignment: .lastTextBaseline, spacing: 1) {
                    Text(hasNote ? PianoKeys.letter(key) : "–")
                        .font(.system(size: compact ? 40 : 60, weight: .semibold))
                    if hasNote {
                        Text("\(PianoKeys.octave(key))")
                            .font(.system(size: compact ? 20 : 26, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentTransition(.numericText())
                .animation(.snappy, value: key)
                Text(hasNote ? String(format: "%.2f Hz", tuner.targetF1(key)) : "Listening for a note…")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                if !tuner.guidedActive { modeButton }
            }
            Spacer()
            arrow("chevron.right", label: "Next note") { tuner.step(1) }.opacity(showArrows ? 1 : 0)
        }
    }

    private func arrow(_ name: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.title3.weight(.medium)).frame(width: 44, height: 44)
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
    }

    private var modeButton: some View {
        Button { tuner.setAutoDetect(!tuner.autoDetect) } label: {
            HStack(spacing: 4) {
                Image(systemName: tuner.autoDetect ? "waveform" : "lock")
                Text(tuner.autoDetect ? "Auto-detect" : "Locked · tap for auto")
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().stroke(Theme.hairline))
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
    }
}

struct CentsReadout: View {
    @Environment(TunerEngine.self) private var tuner
    var size: CGFloat = 32

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(tuner.readingCents.map { String(format: "%+.1f", $0) } ?? "––")
                .font(.system(size: size, weight: .medium).monospacedDigit())
                .foregroundStyle(tuner.readingCents == nil ? .secondary : Theme.status(cents: tuner.readingCents, tolerance: tuner.tolerance))
                .contentTransition(.numericText(value: tuner.readingCents ?? 0))
            Text(tuner.freezeEnabled && tuner.frozenCents != nil ? "cents · steady" : "cents").font(.caption).foregroundStyle(.secondary)
        }
        .opacity(tuner.isLive || tuner.frozenCents != nil || tuner.cents == nil ? 1 : 0.5)
    }
}

/// What to do now: the pin check, a notice, unison guidance, or tuning advice.
struct InstructionCard: View {
    @Environment(TunerEngine.self) private var tuner

    var body: some View {
        Card {
            VStack(spacing: 6) {
                if let check = tuner.pinCheck {
                    pinCheckContent(check)
                } else if let notice = tuner.notice {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.flat)
                        .multilineTextAlignment(.center)
                } else if tuner.tool == .unison {
                    unisonContent
                } else {
                    adviceContent
                }
            }
            .frame(maxWidth: .infinity)
        }
        .animation(.easeInOut(duration: 0.2), value: tuner.advice.title)
    }

    private var adviceContent: some View {
        let advice = tuner.advice
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                if advice.level == .inTune { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.inTune) }
                Text(advice.title)
            }
            .font(.headline)
            Text(advice.detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pinCheckContent(_ check: PinCheck) -> some View {
        VStack(spacing: 8) {
            Text("Check the pin").font(.headline)
            Text("Strike the key hard 3 times, letting it ring each time.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ForEach(0..<check.strikesNeeded, id: \.self) { i in
                    Circle()
                        .fill(i < check.strikes.count ? Theme.inTune : Color.clear)
                        .overlay(Circle().stroke(i < check.strikes.count ? Theme.inTune : Theme.hairline, lineWidth: 1.5))
                        .frame(width: 12, height: 12)
                }
            }
            if !tuner.guidedActive {
                Button("Skip check") { tuner.cancelPinCheck() }.font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var unisonContent: some View {
        let guidedString = tuner.guidedActive ? tuner.session?.unisonString : nil
        return VStack(spacing: 4) {
            Text(guidedString == 3 ? "Now the third string" : "Match the next string").font(.headline)
            Text("Remove the mute from one more string. Turn its pin very slowly until the pulsing slows down and stops.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SignalMeter: View {
    let levelDB: Float
    let hasSignal: Bool
    let playingReference: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "mic").font(.caption).foregroundStyle(.secondary)
            GeometryReader { geo in
                let fraction = CGFloat(min(1, max(0, (levelDB + 75) / 65)))
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.hairline)
                    Capsule().fill(Color.primary.opacity(hasSignal ? 0.6 : 0.25))
                        .frame(width: geo.size.width * fraction)
                        .animation(.linear(duration: 0.08), value: fraction)
                }
            }
            .frame(height: 4)
            Text(hint).font(.caption).foregroundStyle(.secondary).frame(width: 128, alignment: .trailing)
        }
    }

    private var hint: String {
        if playingReference { return "Playing reference…" }
        if hasSignal { return "Hearing the note" }
        if levelDB > -66 { return "Too quiet or noisy" }
        return "Listening…"
    }
}

/// Guided-session progress and controls.
struct GuidedBanner: View {
    @Environment(TunerEngine.self) private var tuner

    var body: some View {
        if let s = tuner.session, let key = s.key {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Eyebrow(text: "\(s.pitchRaise ? "Pitch raise" : "Guided tuning") · \(GuidedPlan.phase(of: key).title)")
                        Spacer()
                        Text("\(s.index + 1) of \(s.order.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ProgressView(value: s.progress).tint(.primary)
                    Text(stepText(s, key: key))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { tuner.guidedBack() } label: { Label("Back", systemImage: "chevron.left") }
                        Spacer()
                        Menu {
                            Button("Pause (tune freely)") { tuner.pauseGuided() }
                            Button("End session", role: .destructive) { tuner.endGuided() }
                        } label: { Text("Session") }
                        Spacer()
                        Button { tuner.guidedSkipStep() } label: { Label(s.step == .tune ? "Skip" : "Next", systemImage: "chevron.right") }
                            .labelStyle(TrailingIconLabelStyle())
                    }
                    .font(.footnote.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func stepText(_ s: GuidedSession, key: Int) -> String {
        let strings = GuidedPlan.strings(for: key)
        switch s.step {
        case .tune:
            if s.pitchRaise {
                let over = s.overpull[key] ?? 0
                return String(format: "Pitch raise, bottom to top. Tune %@ %.0f¢ past its final pitch%@.",
                              PianoKeys.name(key), abs(over), strings > 1 ? ", all strings" : "")
            }
            if strings > 1 && s.unisonsAsYouGo {
                return "Mute so only one string of \(PianoKeys.name(key)) sounds, then tune it."
            }
            return strings > 1 ? "Tune \(PianoKeys.name(key)) (mute strip in place)." : "Tune \(PianoKeys.name(key))."
        case .pinCheck:
            return "Strike \(PianoKeys.name(key)) hard to check the pin holds."
        case .unison:
            return "Unison: string \(s.unisonString) of \(strings)."
        }
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

private struct ReferenceToneButton: View {
    @Environment(TunerEngine.self) private var tuner
    var body: some View {
        Button { tuner.playReference() } label: {
            Label("Play reference", systemImage: tuner.isPlayingReference ? "speaker.wave.3.fill" : "speaker.wave.2")
        }
        .disabled(!tuner.isRunning || tuner.isPlayingReference)
    }
}

private struct ToolPicker: View {
    @Environment(TunerEngine.self) private var tuner
    var body: some View {
        Picker("Tool", selection: Binding(get: { tuner.tool }, set: { tuner.setTool($0) })) {
            ForEach(TunerTool.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(width: 180)
    }
}

private struct MoreMenu: View {
    @Environment(TunerEngine.self) private var tuner
    @Binding var showBigDisplay: Bool
    @Binding var showDetails: Bool

    var body: some View {
        let canCheckPin = tuner.pinCheck == nil && tuner.tool == .pitch
        let canResume = !tuner.guidedActive && tuner.session.map({ !$0.finished }) == true
        Menu {
            Button { showBigDisplay = true } label: { Label("Big display", systemImage: "arrow.up.left.and.arrow.down.right") }
            Button { showDetails = true } label: { Label("Spectrum & details", systemImage: "waveform.path.ecg") }
            Button { tuner.recordSample() } label: { Label("Record sample", systemImage: "record.circle") }
                .disabled(!tuner.isRunning)
            Toggle(isOn: Binding(get: { tuner.freezeEnabled }, set: { tuner.freezeEnabled = $0 })) {
                Label("Steady readings", systemImage: "pause.circle")
            }
            if canCheckPin {
                Button { tuner.startPinCheck() } label: { Label("Check the pin", systemImage: "pin") }
            }
            if canResume {
                Button { tuner.resumeGuided() } label: { Label("Resume guided tuning", systemImage: "play") }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }
}

/// One-tap sample recording on the Tune screen (can be hidden in My Piano).
private struct RecordSampleButton: View {
    @Environment(TunerEngine.self) private var tuner
    @AppStorage("showRecordButton") private var show = true

    var body: some View {
        if show {
            Button { tuner.recordSample() } label: {
                Image(systemName: "record.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.red.opacity(0.85))
            .disabled(!tuner.isRunning)
            .accessibilityLabel("Record sample")
        }
    }
}
