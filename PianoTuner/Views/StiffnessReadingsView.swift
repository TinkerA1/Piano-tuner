import SwiftUI

/// Every measured note's stiffness, with unusual readings flagged. Readings
/// can be left out of the fitted curve (or put back) one by one.
struct StiffnessReadingsView: View {
    @Environment(TunerEngine.self) private var tuner
    @State private var onlyUnusual = false

    private struct Row: Identifiable {
        let key: Int
        let B: Double
        let ratio: Double
        let count: Int
        let excluded: Bool
        var id: Int { key }
        var unusual: Bool { ratio > 1.6 || ratio < 0.6 }
    }

    private var rows: [Row] {
        let p = tuner.profile
        return p.measuredB.keys.sorted().map { k in
            let B = p.measuredB[k]!
            return Row(key: k, B: B, ratio: B / tuner.curve.inharmonicity[k],
                       count: p.inharmonicitySamples[k]?.count ?? 0, excluded: p.excludedStiffness.contains(k))
        }
    }

    var body: some View {
        let all = rows
        let shown = onlyUnusual ? all.filter { $0.unusual || $0.excluded } : all
        List {
            Section {
                StiffnessChart(height: 150).padding(.vertical, 4)
                Toggle("Only unusual readings (\(all.filter(\.unusual).count))", isOn: $onlyUnusual)
            } footer: {
                Text("A reading far from the fitted curve is marked unusual. It may be real (a replaced string, the jump where the wound bass ends) or a bad reading from noise. Leave it out to stop it bending the curve; swipe to erase it and measure that note again.")
            }
            Section {
                ForEach(shown) { r in
                    HStack {
                        Text(PianoKeys.name(r.key)).font(.body.monospacedDigit()).frame(width: 44, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: "%.5f", r.B)).monospacedDigit()
                                .strikethrough(r.excluded)
                            Text(String(format: "%.2f× curve · %d readings", r.ratio, r.count))
                                .font(.caption).foregroundStyle(r.unusual ? Theme.flat : .secondary)
                        }
                        Spacer()
                        if r.unusual { Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.flat) }
                        Toggle("Use", isOn: Binding(get: { !r.excluded }, set: { _ in tuner.toggleExcluded(r.key) }))
                            .labelsHidden()
                    }
                    .swipeActions {
                        Button("Erase", role: .destructive) {
                            tuner.edit {
                                $0.inharmonicitySamples[r.key] = nil
                                $0.excludedStiffness.remove(r.key)
                            }
                        }
                    }
                }
            } header: {
                HStack { Text("Note"); Spacer(); Text("Use in curve") }
            }
        }
        .navigationTitle("Stiffness readings")
        .navigationBarTitleDisplayMode(.inline)
    }
}
