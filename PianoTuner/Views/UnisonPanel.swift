import SwiftUI

/// Shows beating between strings as a pulsing ring: fast pulsing means the
/// strings disagree; when it stops, they match.
struct UnisonPanel: View {
    @Environment(TunerEngine.self) private var tuner
    var height: CGFloat = 200

    var body: some View {
        VStack(spacing: 8) {
            BeatPulse(rate: tuner.beat?.rate ?? 0, depth: tuner.beat?.depthDB ?? 0, clean: tuner.unisonClean, live: tuner.isLive && tuner.beat != nil)
                .frame(height: max(80, height - 80))
            VStack(spacing: 2) {
                Text(headline)
                    .font(.title3.weight(.medium).monospacedDigit())
                    .foregroundStyle(tuner.unisonClean ? Theme.inTune : .primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }

    private var headline: String {
        guard let b = tuner.beat, tuner.isLive else { return "Play the note" }
        if tuner.unisonClean { return "Strings agree" }
        return String(format: "%.1f beats per second", b.rate)
    }

    private var detail: String {
        guard let b = tuner.beat, tuner.isLive else { return "Hold the key down so the note keeps ringing" }
        if tuner.unisonClean { return "No beating — this unison is clean" }
        let trend: String
        switch tuner.beatTrend {
        case .slower: trend = "Slowing — keep going"
        case .faster: trend = "Getting faster — turn the other way"
        case .none: trend = "Turn slowly and watch the pulse"
        }
        return String(format: "%@ · ≈%.1f¢ apart", trend, b.centsApart)
    }
}

struct BeatPulse: View {
    let rate: Double
    let depth: Double
    let clean: Bool
    let live: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !live)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let base = min(size.width, size.height) * 0.36
                let amount = clean || !live ? 0 : min(1, depth / 12)
                let pulse = 0.5 + 0.5 * cos(2 * .pi * min(rate, 12) * t)
                let r = base * (1 + 0.22 * amount * pulse)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let color = clean ? Theme.inTune : Color.primary
                let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
                ctx.fill(ring, with: .color(color.opacity(live ? 0.06 + 0.12 * amount * pulse : 0.03)))
                ctx.stroke(ring, with: .color(color.opacity(live ? 0.6 : 0.2)), lineWidth: 2)
                let inner = base * 0.5
                ctx.stroke(Path(ellipseIn: CGRect(x: center.x - inner, y: center.y - inner, width: 2 * inner, height: 2 * inner)),
                           with: .color(Theme.hairline), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }
}
