import SwiftUI

/// Full-screen, high-contrast readout that can be read from across the piano.
struct BigDisplayView: View {
    @Environment(TunerEngine.self) private var tuner
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        GeometryReader { geo in
            let landscape = vSize == .compact
            let unit = min(geo.size.width, geo.size.height)
            ZStack(alignment: .topTrailing) {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                Group {
                    if landscape {
                        HStack(spacing: 24) {
                            note(size: unit * 0.55)
                            VStack(spacing: 16) { reading(size: unit * 0.3); bar }
                        }
                    } else {
                        VStack(spacing: 24) {
                            note(size: unit * 0.42)
                            reading(size: unit * 0.24)
                            bar
                            status
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .clipShape(Circle())
                .padding()
                .accessibilityLabel("Close big display")
            }
        }
        .statusBarHidden()
    }

    private func note(size: CGFloat) -> some View {
        let key = tuner.displayKey
        let has = tuner.currentKey != nil || tuner.isLocked
        return HStack(alignment: .lastTextBaseline, spacing: 2) {
            Text(has ? PianoKeys.letter(key) : "–").font(.system(size: size, weight: .semibold))
            if has { Text("\(PianoKeys.octave(key))").font(.system(size: size * 0.4, weight: .medium)).foregroundStyle(.secondary) }
        }
        .minimumScaleFactor(0.5)
        .lineLimit(1)
    }

    @ViewBuilder
    private func reading(size: CGFloat) -> some View {
        if tuner.tool == .unison {
            Text(tuner.unisonClean ? "✓" : tuner.beat.map { String(format: "%.1f/s", $0.rate) } ?? "––")
                .font(.system(size: size, weight: .medium).monospacedDigit())
                .foregroundStyle(tuner.unisonClean ? Theme.inTune : .primary)
                .minimumScaleFactor(0.4).lineLimit(1)
        } else {
            Text(tuner.readingCents.map { String(format: "%+.1f", $0) } ?? "––")
                .font(.system(size: size, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.status(cents: tuner.readingCents, tolerance: tuner.tolerance))
                .opacity(tuner.isLive || tuner.frozenCents != nil || tuner.cents == nil ? 1 : 0.5)
                .minimumScaleFactor(0.4).lineLimit(1)
                .contentTransition(.numericText(value: tuner.readingCents ?? 0))
        }
    }

    /// Horizontal bar: the marker slides left when flat, right when sharp.
    private var bar: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let pos = tuner.cents.map { GaugeView.position($0) } ?? 0
            ZStack {
                Capsule().fill(Theme.hairline).frame(height: 6)
                Capsule().fill(Theme.inTune).frame(width: w * 0.06, height: 10)
                Capsule()
                    .fill(Theme.status(cents: tuner.cents, tolerance: tuner.tolerance))
                    .frame(width: 8, height: 44)
                    .offset(x: CGFloat(pos) * (w / 2 - 8))
                    .opacity(tuner.cents == nil ? 0 : 1)
                    .animation(.interpolatingSpring(stiffness: 140, damping: 18), value: pos)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 50)
        .opacity(tuner.tool == .pitch ? 1 : 0)
    }

    private var status: some View {
        Text(tuner.tool == .unison ? (tuner.unisonClean ? "Strings agree" : "Unison") : tuner.advice.title)
            .font(.title2.weight(.medium))
            .foregroundStyle(.secondary)
    }
}
