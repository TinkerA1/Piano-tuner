import SwiftUI

/// Spectrum and partial-by-partial readout for advanced users.
struct DetailsView: View {
    @Environment(TunerEngine.self) private var tuner
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SpectrumPlot(spectrum: tuner.spectrum, markers: markers)
                        .frame(height: 180)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                } header: {
                    Text("Spectrum")
                } footer: {
                    Text("Vertical lines show where each partial (overtone) of \(PianoKeys.name(tuner.displayKey)) should be. Piano partials sit progressively sharp of whole multiples — that's inharmonicity.")
                }

                Section("Measurement") {
                    row("Note", PianoKeys.name(tuner.displayKey))
                    row("Target pitch", String(format: "%.3f Hz", tuner.targetF1(tuner.displayKey)))
                    row("Measured pitch", tuner.measuredF1.map { String(format: "%.3f Hz", $0) } ?? "–")
                    row("Deviation", tuner.cents.map { String(format: "%+.2f cents", $0) } ?? "–")
                    row("Stretch target", String(format: "%+.2f cents from equal temperament", tuner.curve.cents[tuner.displayKey]))
                    row("Inharmonicity B", String(format: "%.5f%@", tuner.curve.inharmonicity[tuner.displayKey],
                                                   tuner.profile.measuredKeys.contains(tuner.displayKey) ? " (measured)" : " (estimated)"))
                    row("Reading quality", String(format: "%.0f%%", tuner.quality * 100))
                }

                if !tuner.partials.isEmpty {
                    Section("Partials") {
                        HStack {
                            Text("#").frame(width: 28, alignment: .leading)
                            Text("Frequency").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Cents").frame(width: 70, alignment: .trailing)
                            Text("S/N").frame(width: 50, alignment: .trailing)
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(tuner.partials, id: \.n) { p in
                            HStack {
                                Text("\(p.n)").frame(width: 28, alignment: .leading)
                                Text(String(format: "%.2f Hz", p.frequency)).frame(maxWidth: .infinity, alignment: .leading)
                                Text(String(format: "%+.2f", p.cents)).frame(width: 70, alignment: .trailing)
                                Text(String(format: "%.0f dB", p.snr)).frame(width: 50, alignment: .trailing).foregroundStyle(.secondary)
                            }
                            .font(.callout.monospacedDigit())
                        }
                    }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var markers: [Double] {
        let k = tuner.displayKey
        return (1...16).map { tuner.curve.targetPartial(k, $0) }.filter { $0 < PianoAnalyzer.displayMaxHz }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }
}

struct SpectrumPlot: View {
    let spectrum: [Float]
    let markers: [Double]

    var body: some View {
        Canvas { ctx, size in
            let lo = log(PianoAnalyzer.displayMinHz), hi = log(PianoAnalyzer.displayMaxHz)
            func x(_ f: Double) -> Double { (log(f) - lo) / (hi - lo) * size.width }
            let minDB: Float = -110, maxDB: Float = -10
            func y(_ db: Float) -> Double { Double(1 - (min(maxDB, max(minDB, db)) - minDB) / (maxDB - minDB)) * size.height }

            for f in [50.0, 100, 200, 500, 1000, 2000, 5000] {
                var p = Path()
                p.move(to: CGPoint(x: x(f), y: 0)); p.addLine(to: CGPoint(x: x(f), y: size.height))
                ctx.stroke(p, with: .color(.primary.opacity(0.07)), lineWidth: 1)
                let label = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
                ctx.draw(Text(label).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: x(f) + 2, y: size.height - 6), anchor: .leading)
            }
            for f in markers {
                var p = Path()
                p.move(to: CGPoint(x: x(f), y: 0)); p.addLine(to: CGPoint(x: x(f), y: size.height))
                ctx.stroke(p, with: .color(Theme.sharp.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            guard spectrum.count > 1 else { return }
            var line = Path()
            for (i, v) in spectrum.enumerated() {
                let pt = CGPoint(x: Double(i) / Double(spectrum.count - 1) * size.width, y: y(v))
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .color(Color.primary.opacity(0.08)))
            ctx.stroke(line, with: .color(Color.primary.opacity(0.8)), lineWidth: 1.2)
        }
        .accessibilityLabel("Live spectrum")
    }
}
