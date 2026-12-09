import Charts
import SwiftUI

/// Choose how the curve is stretched: a preset, or your own interval weights,
/// plus extra stretch at either end of the keyboard.
struct StyleEditorView: View {
    @Environment(TunerEngine.self) private var tuner

    private var style: TuningStyle { tuner.profile.style }

    private func update(_ change: (inout TuningStyle) -> Void) {
        var s = style
        change(&s)
        tuner.setStyle(s)
    }

    var body: some View {
        List {
            Section {
                TuningCurveChart(height: 150).padding(.vertical, 4)
            } footer: {
                Text(tuner.profile.temperament.isEqual
                     ? "Each note's target in cents from equal temperament, for this piano's strings."
                     : "The stretch for this piano's strings, in cents. The \(tuner.profile.temperament.name) offsets are added on top of it.")
            }

            Section {
                ForEach(StylePreset.allCases) { p in
                    Button {
                        update {
                            if p == .custom && $0.preset != .custom { $0.customWeights = $0.preset.allWeights }
                            $0.preset = p
                        }
                    } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.title).foregroundStyle(.primary)
                                Text(p.explanation).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if style.preset == p { Image(systemName: "checkmark").foregroundStyle(Theme.inTune) }
                        }
                        .contentShape(Rectangle())
                    }
                }
            } header: {
                Text("Tuning style")
            } footer: {
                Text("Custom starts from the style you had selected.")
            }

            if style.preset == .custom { customSection }

            Section {
                stretchRow(title: "Bass", value: style.bassStretch, key: style.bassStart, keys: 4...40,
                           setValue: { v in update { $0.bassStretch = v } }, setKey: { k in update { $0.bassStart = k } },
                           keyLabel: "Below")
                stretchRow(title: "Treble", value: style.trebleStretch, key: style.trebleStart, keys: 52...84,
                           setValue: { v in update { $0.trebleStretch = v } }, setKey: { k in update { $0.trebleStart = k } },
                           keyLabel: "Above")
                if style.bassStretch != 0 || style.trebleStretch != 0 {
                    Button("Remove extra stretch") { update { $0.bassStretch = 0; $0.trebleStretch = 0 } }
                }
            } header: {
                Text("Extra stretch")
            } footer: {
                Text("Widens (or narrows, with negative values) the octaves beyond what the style calculates, growing by this many cents per octave past the start note. Bass is lowered, treble raised.")
            }
        }
        .navigationTitle("Tuning style")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stretchRow(title: String, value: Double, key: Int, keys: ClosedRange<Int>,
                            setValue: @escaping (Double) -> Void, setKey: @escaping (Int) -> Void, keyLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Stepper(value: Binding(get: { value }, set: setValue), in: -5...10, step: 0.5) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(String(format: "%+.1f¢ / octave", value)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Picker(keyLabel, selection: Binding(get: { key }, set: setKey)) {
                ForEach(Array(keys), id: \.self) { Text(PianoKeys.name($0)).tag($0) }
            }
            .font(.subheadline)
        }
        .padding(.vertical, 2)
    }

    private var customSection: some View {
        ForEach(IntervalKind.families, id: \.name) { family in
            Section(family.name) {
                ForEach(family.kinds) { kind in
                    if let i = style.customWeights.firstIndex(where: { $0.interval == kind }) {
                        let w = style.customWeights[i]
                        NavigationLink {
                            IntervalWeightEditor(index: i)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(kind.lower):\(kind.upper)").monospacedDigit()
                                    Spacer()
                                    Text(w.weight == 0 ? "Off" : String(format: "%.1f", w.weight)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                if w.startKey > 1 || w.endKey < 88 {
                                    Text("\(PianoKeys.name(w.startKey))–\(PianoKeys.name(w.endKey))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Weight and key range of one interval in a custom style.
struct IntervalWeightEditor: View {
    @Environment(TunerEngine.self) private var tuner
    let index: Int

    private var weight: IntervalWeight { tuner.profile.style.customWeights[index] }

    private func update(_ change: (inout IntervalWeight) -> Void) {
        var s = tuner.profile.style
        change(&s.customWeights[index])
        if s.customWeights[index].endKey < s.customWeights[index].startKey { s.customWeights[index].endKey = s.customWeights[index].startKey }
        tuner.setStyle(s)
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Weight")
                        Spacer()
                        Text(weight.weight == 0 ? "Off" : String(format: "%.1f", weight.weight)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { weight.weight }, set: { v in update { $0.weight = (v * 2).rounded() / 2 } }), in: 0...10)
                }
            } footer: {
                Text("How hard the curve tries to keep partial \(weight.interval.lower) of the lower note and partial \(weight.interval.upper) of the upper note beat-free. 0 ignores this interval.")
            }
            Section {
                Picker("From", selection: Binding(get: { weight.startKey }, set: { k in update { $0.startKey = k } })) {
                    ForEach(1...88, id: \.self) { Text(PianoKeys.name($0)).tag($0) }
                }
                Picker("To", selection: Binding(get: { weight.endKey }, set: { k in update { $0.endKey = k } })) {
                    ForEach(1...88, id: \.self) { Text(PianoKeys.name($0)).tag($0) }
                }
                Stepper(value: Binding(get: { weight.taper }, set: { v in update { $0.taper = v } }), in: 0...24) {
                    LabeledContent("Fade over", value: "\(weight.taper) semitones")
                }
            } header: {
                Text("Where it applies (lower note)")
            } footer: {
                Text("Outside this range the weight fades to nothing over the fade distance.")
            }
            Section {
                IntervalDeviationChart(kinds: [weight.interval], showBeats: false).frame(height: 150)
            } header: {
                Text("Result")
            } footer: {
                Text("How far this interval lands from beat-free across the keyboard, in cents (above the line = wide).")
            }
        }
        .navigationTitle(weight.interval.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The current tuning curve with tuned notes as dots.
struct TuningCurveChart: View {
    @Environment(TunerEngine.self) private var tuner
    var height: CGFloat = 180

    private struct Point: Identifiable { let key: Int; let value: Double; var id: Int { key } }

    /// The stretch alone: an unequal temperament's per-note pattern is taken out
    /// so the shape of the curve stays readable.
    private func stretch(_ key: Int) -> Double {
        let p = tuner.profile
        let temper = p.activeTuning == nil ? p.temperament.offset(key: key, root: p.temperamentRoot) : 0
        return tuner.curve.cents[key] - temper
    }

    var body: some View {
        Chart {
            ForEach(PianoKeys.range.map { Point(key: $0, value: stretch($0)) }) { p in
                LineMark(x: .value("Key", p.key), y: .value("Cents", p.value))
                    .foregroundStyle(Color.primary)
                    .interpolationMethod(.monotone)
            }
            ForEach(tuner.profile.tuned.sorted(by: { $0.key < $1.key }).map { Point(key: $0.key, value: stretch($0.key) + $0.value.cents) }) { p in
                PointMark(x: .value("Key", p.key), y: .value("Cents", p.value))
                    .foregroundStyle(Theme.inTune)
                    .symbolSize(16)
            }
            RuleMark(y: .value("ET", 0)).foregroundStyle(Theme.hairline).lineStyle(StrokeStyle(dash: [3, 3]))
        }
        .chartXScale(domain: 1...88)
        .chartXAxis { OctaveAxis.marks }
        .chartYAxisLabel("cents")
        .frame(height: height)
    }
}

enum OctaveAxis {
    static var marks: some AxisContent {
        AxisMarks(values: [4, 16, 28, 40, 52, 64, 76, 88]) { v in
            AxisGridLine()
            AxisValueLabel { if let k = v.as(Int.self) { Text(PianoKeys.name(k)) } }
        }
    }
}
