import Charts
import SwiftUI

/// Walks through the keys one by one, recording how far each is from its target.
struct MeasureView: View {
    @Environment(TunerEngine.self) private var tuner
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        NavigationStack {
            Group {
                if let m = tuner.measuring {
                    if m.status == .finished {
                        ResultsView(onDone: { tuner.finishMeasuring() })
                    } else {
                        prompt(m)
                    }
                }
            }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }

    private func prompt(_ m: MeasuringState) -> some View {
        let key = m.key ?? 49
        return VStack(spacing: vSize == .compact ? 8 : 18) {
            VStack(spacing: 6) {
                HStack {
                    Eyebrow(text: "Measuring · \(m.length.title)")
                    Spacer()
                    Text("\(m.index + 1) of \(m.keys.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(m.index), total: Double(m.keys.count)).tint(.primary)
            }
            .padding(.horizontal)
            Spacer(minLength: 0)
            Text("Play").font(.title3).foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(PianoKeys.letter(key)).font(.system(size: vSize == .compact ? 64 : 96, weight: .semibold))
                Text("\(PianoKeys.octave(key))").font(.system(size: vSize == .compact ? 28 : 40, weight: .medium)).foregroundStyle(.secondary)
            }
            .contentTransition(.numericText())
            .animation(.snappy, value: key)
            statusLine(m)
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                StiffnessChart(liveKey: key, liveB: tuner.measuringLiveB,
                               height: vSize == .compact ? 70 : 120, showLegend: vSize != .compact)
                LiveStiffnessLabel(key: key, B: tuner.measuringLiveB)
            }
            .padding(.horizontal)
            SignalMeter(levelDB: tuner.levelDB, hasSignal: tuner.hasSignal, playingReference: false).padding(.horizontal)
            KeyboardStrip(currentKey: key, tuned: Set(tuner.profile.survey.keys.filter { m.keys.contains($0) }),
                          height: vSize == .compact ? 50 : 72, fill: m.holdProgress) { _ in }
                .allowsHitTesting(false)
            HStack {
                Button { tuner.measuringBack() } label: { Label("Back", systemImage: "chevron.left") }
                    .disabled(m.index == 0)
                Spacer()
                Button { tuner.measuringSkip() } label: { Label("Skip", systemImage: "chevron.right") }
                    .labelStyle(TrailingIconLabelStyle())
            }
            .buttonStyle(.bordered)
            .padding(.horizontal)
        }
        .padding(.vertical)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { tuner.cancelMeasuring() } }
        }
    }

    private func statusLine(_ m: MeasuringState) -> some View {
        Group {
            switch m.status {
            case .captured:
                Label("Got it", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.inTune)
            case .outlier:
                outlierPrompt(m.issue)
            case .skipSuggested:
                skipPrompt(m)
            case .holding:
                Label("Listening… let it ring", systemImage: "waveform").foregroundStyle(.secondary)
            default:
                Text("Strike the key firmly and let it ring.\nCan't get a reading? Tap Skip.").foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .multilineTextAlignment(.center)
        .frame(minHeight: 44)
        .padding(.horizontal)
    }

    private func skipPrompt(_ m: MeasuringState) -> some View {
        let why: String
        switch m.skipReason {
        case .tooFewReadings, nil:
            why = "Couldn't get a clear stiffness reading: high notes fade fast and show few overtones."
        case .inconsistent:
            why = "This note's stiffness readings disagree with each other."
        case .farFromNeighbours(let r):
            why = String(format: "This note measured %.1f× %@ than its neighbours suggest.", r >= 1 ? r : 1 / r, r >= 1 ? "stiffer" : "softer")
        case .unsteadyPitch:
            why = "This note's pitch keeps wavering; its strings may be out of tune with each other."
        }
        return VStack(spacing: 10) {
            VStack(spacing: 4) {
                Label("Suggest skipping this note", systemImage: "forward").font(.subheadline.weight(.semibold))
                Text(why + " Skipping is usually best: the app fills it in from the neighbouring notes.")
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Skip note") { tuner.measuringSkipSuggested() }.buttonStyle(.prominent)
                Button("Try again") { tuner.measuringRetry() }.buttonStyle(.bordered)
                if m.skipReason != .tooFewReadings && m.skipReason != .unsteadyPitch {
                    Button("Keep it") { tuner.measuringKeepSuggested() }.buttonStyle(.bordered)
                }
            }
        }
    }

    private func outlierPrompt(_ issue: MeasurementCheck.Issue?) -> some View {
        let text: String
        switch issue {
        case .unusualStiffness:
            text = "This string measured very differently from its neighbours. Background noise or several strings sounding together can cause this."
        case .unusualPitch(let c):
            text = String(format: "This note is %.0f cents %@ than the notes around it. That can be real, but check you played the right key.",
                          abs(c), c < 0 ? "lower" : "higher")
        case nil:
            text = "This reading looks unusual."
        }
        return VStack(spacing: 10) {
            Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.flat)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("Measure again") { tuner.measuringRetry() }.buttonStyle(.prominent)
                Button("Keep it") { tuner.measuringKeep() }.buttonStyle(.bordered)
            }
        }
    }
}

/// Summary of the last measuring pass with a recommendation.
struct ResultsView: View {
    @Environment(TunerEngine.self) private var tuner
    var onDone: () -> Void

    private struct Bar: Identifiable { let key: Int; let cents: Double; var id: Int { key } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let s = tuner.surveySummary {
                    summaryCard(s)
                    chart(s)
                    recommendation(s)
                } else {
                    Card {
                        Text("Not enough notes were measured to give advice. Try measuring again in a quiet room.")
                            .foregroundStyle(.secondary)
                    }
                }

            }
            .padding()
        }
        .navigationTitle("Results")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) } }
    }

    private func summaryCard(_ s: SurveySummary) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow(text: "How far off is it?")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%+.0f", s.median)).font(.system(size: 44, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.status(cents: s.median, tolerance: 3))
                    Text("cents on average").foregroundStyle(.secondary)
                }
                Text(String(format: "%@ Notes vary by about ±%.0f cents around that. %d notes measured.",
                            abs(s.median) < 3 ? "Overall the pitch is right." : (s.median < 0 ? "The piano is flat (too low) overall." : "The piano is sharp (too high) overall."),
                            s.spread, s.offsets.count))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func chart(_ s: SurveySummary) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "Each note")
                Chart(s.offsets.sorted { $0.key < $1.key }.map { Bar(key: $0.key, cents: $0.value) }) { b in
                    BarMark(x: .value("Key", b.key), y: .value("Cents", b.cents), width: 4)
                        .foregroundStyle(Theme.status(cents: b.cents, tolerance: 3))
                }
                .chartXScale(domain: 0...89)
                .chartXAxis {
                    AxisMarks(values: [4, 16, 28, 40, 52, 64, 76, 88]) { v in
                        AxisGridLine()
                        AxisValueLabel { if let k = v.as(Int.self) { Text(PianoKeys.name(k)) } }
                    }
                }
                .chartYAxisLabel("cents")
                .frame(height: 170)
                HStack(spacing: 14) {
                    legend(Theme.flat, "Flat"); legend(Theme.sharp, "Sharp"); legend(Theme.inTune, "Within 3¢")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 7, height: 7); Text(t) }
    }

    @ViewBuilder
    private func recommendation(_ s: SurveySummary) -> some View {
        let suggestedA4 = s.currentPitchA4(from: tuner.profile.a4)
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Recommendation")
                switch s.recommendation {
                case .fineTune:
                    Text("Ready for a normal tuning").font(.headline)
                    Text("The piano is close to pitch. A guided tuning will take each note to its target.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    primary("Start guided tuning") { start(pitchRaise: false) }
                case .pitchCorrection:
                    Text(s.median < 0 ? "Do a pitch raise first" : "Do a pitch correction first").font(.headline)
                    Text("The piano is too far from pitch to tune accurately in one pass. A quick first pass sets each note slightly past its target (overpull) so the piano settles close to pitch; then a normal tuning finishes the job.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    primary(s.median < 0 ? "Start pitch raise" : "Start pitch correction") { start(pitchRaise: true) }
                    secondary(String(format: "Or tune it where it is (A4 = %.1f Hz)", suggestedA4)) {
                        tuner.setA4(suggestedA4); start(pitchRaise: false)
                    }
                case .technician:
                    Text("Consider a piano technician").font(.headline)
                    Text("The piano is very far from pitch. Raising it this much risks breaking strings and usually takes several passes. You can still tune it at its current pitch so it sounds good on its own.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    primary(String(format: "Tune where it is (A4 = %.1f Hz)", suggestedA4)) {
                        tuner.setA4(suggestedA4); start(pitchRaise: false)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func start(pitchRaise: Bool) {
        onDone()
        tuner.startGuided(pitchRaise: pitchRaise, unisons: !pitchRaise, pins: !pitchRaise)
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4) }
            .buttonStyle(.prominent)
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
    }
}
