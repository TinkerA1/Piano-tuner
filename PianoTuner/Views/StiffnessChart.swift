import Charts
import SwiftUI

/// String stiffness (inharmonicity) per key on a log scale: the typical curve
/// for this kind of piano (dashed), the curve fitted to this piano (solid),
/// measured notes (dots) and, while measuring, the note being played.
struct StiffnessChart: View {
    @Environment(TunerEngine.self) private var tuner
    /// The note being measured right now and its live reading.
    var liveKey: Int? = nil
    var liveB: Double? = nil
    var height: CGFloat = 150
    var showLegend = true

    private struct Point: Identifiable {
        let key: Int
        let value: Double
        let series: String
        var id: String { "\(series)\(key)" }
    }

    static func ideal(_ key: Int, kind: PianoKind) -> Double { Inharmonicity.typical(key) * kind.inharmonicityScale }

    var body: some View {
        let kind = tuner.profile.kind
        let measured = tuner.profile.measuredB
        let excluded = tuner.profile.excludedStiffness
        VStack(alignment: .leading, spacing: 6) {
            Chart {
                ForEach(PianoKeys.range.map { Point(key: $0, value: Self.ideal($0, kind: kind), series: "Typical") }) { p in
                    LineMark(x: .value("Key", p.key), y: .value("B", log10(p.value)), series: .value("Series", p.series))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                ForEach(PianoKeys.range.map { Point(key: $0, value: tuner.curve.inharmonicity[$0], series: "Fitted") }) { p in
                    LineMark(x: .value("Key", p.key), y: .value("B", log10(p.value)), series: .value("Series", p.series))
                        .foregroundStyle(Color.primary.opacity(0.75))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                ForEach(measured.keys.sorted().filter { $0 != liveKey }.map { Point(key: $0, value: measured[$0]!, series: "Measured") }) { p in
                    if excluded.contains(p.key) {
                        PointMark(x: .value("Key", p.key), y: .value("B", log10(p.value)))
                            .symbol(.cross)
                            .foregroundStyle(Theme.flat.opacity(0.8))
                            .symbolSize(20)
                    } else {
                        PointMark(x: .value("Key", p.key), y: .value("B", log10(p.value)))
                            .foregroundStyle(Color.primary.opacity(0.55))
                            .symbolSize(14)
                    }
                }
                if let k = liveKey {
                    RuleMark(x: .value("Key", k))
                        .foregroundStyle(Theme.hairline)
                    if let b = liveB {
                        PointMark(x: .value("Key", k), y: .value("B", log10(b)))
                            .foregroundStyle(Theme.status(cents: 0))
                            .symbolSize(90)
                    }
                }
            }
            .chartXScale(domain: 1...88)
            .chartYScale(domain: -4.3 ... -1.5)
            .chartXAxis {
                AxisMarks(values: [4, 16, 28, 40, 52, 64, 76, 88]) { v in
                    AxisGridLine()
                    AxisValueLabel { if let k = v.as(Int.self) { Text(PianoKeys.name(k)) } }
                }
            }
            .chartYAxis {
                AxisMarks(values: [-4.0, -3.0, -2.0]) { v in
                    AxisGridLine()
                    AxisValueLabel { if let d = v.as(Double.self) { Text(String(format: "%.4f", pow(10, d))) } }
                }
            }
            .frame(height: height)
            .animation(.snappy, value: liveB)

            if showLegend {
                HStack(spacing: 12) {
                    legendLine(dashed: false, "This piano")
                    legendLine(dashed: true, "Typical \(kind.title.lowercased())")
                    HStack(spacing: 4) { Circle().fill(Color.primary.opacity(0.55)).frame(width: 5, height: 5); Text("Measured") }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("String stiffness chart, \(measured.count) notes measured")
    }

    private func legendLine(dashed: Bool, _ text: String) -> some View {
        HStack(spacing: 4) {
            Path { p in p.move(to: CGPoint(x: 0, y: 3)); p.addLine(to: CGPoint(x: 14, y: 3)) }
                .stroke(dashed ? Color.secondary : Color.primary, style: StrokeStyle(lineWidth: 1.5, dash: dashed ? [3, 2] : []))
                .frame(width: 14, height: 6)
            Text(text)
        }
    }
}

/// One line under the live chart: the reading for the note being measured.
struct LiveStiffnessLabel: View {
    @Environment(TunerEngine.self) private var tuner
    let key: Int
    let B: Double?

    var body: some View {
        let ideal = StiffnessChart.ideal(key, kind: tuner.profile.kind)
        HStack(spacing: 6) {
            Text("Stiffness").foregroundStyle(.secondary)
            if let B {
                Text(String(format: "%.5f", B)).monospacedDigit()
                Text(String(format: "· %.1f× typical", B / ideal)).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text("listening…").foregroundStyle(.tertiary)
            }
        }
        .font(.caption)
    }
}
