import Charts
import SwiftUI

/// How each kind of interval lands across the keyboard with the current targets
/// (and, where both notes are tuned, as actually tuned).
struct IntervalGraphView: View {
    @Environment(TunerEngine.self) private var tuner
    @State private var family = "Octave"
    @State private var showBeats = false

    private var kinds: [IntervalKind] {
        IntervalKind.families.first { $0.name == family }?.kinds ?? []
    }

    var body: some View {
        List {
            Section {
                Picker("Interval", selection: $family) {
                    ForEach(IntervalKind.families, id: \.name) { Text($0.name).tag($0.name) }
                }
                Picker("Show", selection: $showBeats) {
                    Text("Cents").tag(false)
                    Text("Beats per second").tag(true)
                }
                .pickerStyle(.segmented)
                IntervalDeviationChart(kinds: kinds, showBeats: showBeats)
                    .frame(height: 240)
                    .padding(.vertical, 6)
            } footer: {
                Text(explanation)
            }
            Section {
                NavigationLink { StyleEditorView() } label: {
                    LabeledContent("Tuning style", value: tuner.profile.style.title)
                }
                NavigationLink { TemperamentView() } label: {
                    LabeledContent("Temperament", value: tuner.profile.temperament.name)
                }
            }
        }
        .navigationTitle("Interval graphs")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var explanation: String {
        var t = "Each line is one way of hearing the interval: the first partial pair (e.g. 2:1) is what you hear most in the treble, the higher pairs (4:2, 6:3) in the bass. Zero means beat-free; above the line is wide, below is narrow. The x-axis is the lower note."
        if !tuner.profile.tuned.isEmpty { t += " Dots show intervals between notes you've already tuned." }
        if showBeats { t += " Beats per second: how fast the interval pulses (faster is easier to hear)." }
        return t
    }
}

/// Deviation from beat-free for one or more partial pairs, across the keyboard.
struct IntervalDeviationChart: View {
    @Environment(TunerEngine.self) private var tuner
    let kinds: [IntervalKind]
    var showBeats: Bool

    private struct Point: Identifiable {
        let key: Int
        let value: Double
        let series: String
        var id: String { "\(series)-\(key)" }
    }

    var body: some View {
        let curve = tuner.curve
        let tuned = tuner.profile.tuned.mapValues(\.cents)
        let target: [Point] = kinds.flatMap { k in
            PianoKeys.range.compactMap { L -> Point? in
                guard let d = curve.deviation(lower: L, k), PianoKeys.etFrequency(L, a4: curve.a4) * Double(k.lower) < 6000 else { return nil }
                return Point(key: L, value: showBeats ? d.beats : d.cents, series: k.id)
            }
        }
        let actual: [Point] = kinds.flatMap { k in
            tuned.keys.sorted().compactMap { L -> Point? in
                guard tuned[L + k.semitones] != nil, let d = curve.deviation(lower: L, k, extra: tuned) else { return nil }
                return Point(key: L, value: showBeats ? d.beats : d.cents, series: k.id)
            }
        }
        return Chart {
            ForEach(target) { p in
                LineMark(x: .value("Lower note", p.key), y: .value(showBeats ? "Beats/s" : "Cents", clamp(p.value)),
                         series: .value("Pair", p.series))
                    .foregroundStyle(by: .value("Pair", p.series))
                    .interpolationMethod(.monotone)
            }
            ForEach(actual) { p in
                PointMark(x: .value("Lower note", p.key), y: .value(showBeats ? "Beats/s" : "Cents", clamp(p.value)))
                    .foregroundStyle(by: .value("Pair", p.series))
                    .symbolSize(18)
            }
            RuleMark(y: .value("Pure", 0)).foregroundStyle(Theme.hairline)
        }
        .chartXScale(domain: 1...88)
        .chartYScale(domain: showBeats ? -15...15 : -12...12)
        .chartXAxis { OctaveAxis.marks }
        .chartYAxisLabel(showBeats ? "beats/s" : "cents")
        .chartForegroundStyleScale(domain: kinds.map(\.id), range: palette)
    }

    private let palette: [Color] = [.primary, .blue, .orange, .purple, .teal]

    private func clamp(_ v: Double) -> Double { showBeats ? max(-15, min(15, v)) : max(-12, min(12, v)) }
}
