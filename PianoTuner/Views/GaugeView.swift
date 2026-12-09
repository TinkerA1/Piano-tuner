import SwiftUI

/// Needle gauge spanning ±50 cents. The scale is square-root shaped so the
/// region near "in tune" gets most of the room.
struct GaugeView: View {
    let cents: Double?
    let live: Bool
    var tolerance: Double = 1
    /// Reading frozen at the strike's read time, drawn as a grey marker.
    var frozen: Double? = nil

    static func position(_ c: Double) -> Double {
        let a = min(abs(c), 50) / 50
        return (c < 0 ? -1 : 1) * a.squareRoot()
    }

    private let sweep = 68.0 // degrees each side

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let radius = max(40, min(w / 2 - 16, geo.size.height - 20))
            let center = CGPoint(x: w / 2, y: min(geo.size.height - 6, radius + 16))
            ZStack {
                Canvas { ctx, _ in drawScale(ctx, center: center, radius: radius) }
                if let f = frozen { frozenMarker(f, center: center, radius: radius) }
                needle(center: center, radius: radius)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(cents.map { String(format: "%.1f cents %@", abs($0), $0 < 0 ? "flat" : "sharp") } ?? "No reading")
    }

    private func angle(_ c: Double) -> Angle { .degrees(Self.position(c) * sweep) }

    private func point(_ center: CGPoint, _ r: Double, _ a: Angle) -> CGPoint {
        CGPoint(x: center.x + r * sin(a.radians), y: center.y - r * cos(a.radians))
    }

    private func arc(_ center: CGPoint, _ r: Double, from a: Double, to b: Double) -> Path {
        var p = Path()
        p.addArc(center: center, radius: r,
                 startAngle: .degrees(Self.position(a) * sweep - 90), endAngle: .degrees(Self.position(b) * sweep - 90), clockwise: false)
        return p
    }

    private func drawScale(_ ctx: GraphicsContext, center: CGPoint, radius: Double) {
        ctx.stroke(arc(center, radius, from: -50, to: 50), with: .color(Theme.hairline), style: StrokeStyle(lineWidth: 2))
        ctx.stroke(arc(center, radius, from: -tolerance, to: tolerance), with: .color(Theme.inTune),
                   style: StrokeStyle(lineWidth: 6, lineCap: .round))
        let ticks: [Double] = [-50, -30, -20, -10, -5, -2, -1, 0, 1, 2, 5, 10, 20, 30, 50]
        let labelled: Set<Double> = [-50, -20, -5, 0, 5, 20, 50]
        for t in ticks {
            let a = angle(t)
            let major = labelled.contains(t)
            var p = Path()
            p.move(to: point(center, radius - 6, a))
            p.addLine(to: point(center, radius - (major ? 18 : 12), a))
            ctx.stroke(p, with: .color(.primary.opacity(major ? 0.55 : 0.25)), lineWidth: major ? 1.5 : 1)
            if major && radius > 90 {
                let text = Text(t == 0 ? "0" : String(format: "%+.0f", t)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                ctx.draw(text, at: point(center, radius - 30, a))
            }
        }
        if radius > 90 {
            ctx.draw(Text("flat").font(.caption2).foregroundStyle(.tertiary), at: CGPoint(x: center.x - radius * 0.6, y: center.y - 6))
            ctx.draw(Text("sharp").font(.caption2).foregroundStyle(.tertiary), at: CGPoint(x: center.x + radius * 0.6, y: center.y - 6))
        }
    }

    private func frozenMarker(_ f: Double, center: CGPoint, radius: Double) -> some View {
        Capsule()
            .fill(Color.secondary.opacity(0.55))
            .frame(width: 6, height: radius * 0.45)
            .offset(y: -radius * 0.72)
            .rotationEffect(angle(f), anchor: .center)
            .position(center)
            .animation(.snappy, value: f)
            .accessibilityHidden(true)
    }

    private func needle(center: CGPoint, radius: Double) -> some View {
        let a = angle(cents ?? 0)
        let color = cents == nil ? Color.secondary.opacity(0.35) : Theme.status(cents: cents, tolerance: tolerance)
        return ZStack {
            Capsule()
                .fill(color)
                .frame(width: 3, height: radius - 10)
                .offset(y: -(radius - 10) / 2)
                .rotationEffect(a, anchor: .center)
                .opacity(live || cents == nil ? 1 : 0.45)
            Circle().fill(Color.primary).frame(width: 10, height: 10)
        }
        .position(center)
        .animation(.interpolatingSpring(stiffness: 140, damping: 18), value: cents ?? 0)
    }
}

/// Strobe band: stripes drift left when flat, right when sharp, and stand
/// still when the note is in tune. More sensitive than the needle.
struct StrobeView: View {
    let cents: Double?
    let live: Bool
    var tolerance: Double = 1

    private final class Phase { var value = 0.0; var last: Date? }
    @State private var phase = Phase()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !live)) { timeline in
            Canvas { ctx, size in
                let now = timeline.date
                let dt = phase.last.map { min(0.1, now.timeIntervalSince($0)) } ?? 0
                phase.last = now
                let speed = max(-260, min(260, (cents ?? 0) * 14))
                if live { phase.value = (phase.value + speed * dt).truncatingRemainder(dividingBy: 10000) }
                let stripe = 14.0
                let rows = 2
                let rowH = size.height / Double(rows)
                let color = cents == nil ? Color.secondary : Theme.status(cents: cents, tolerance: tolerance)
                for row in 0..<rows {
                    let offset = phase.value * Double(row + 1)
                    var x = (offset.truncatingRemainder(dividingBy: stripe * 2)) - stripe * 2
                    while x < size.width {
                        let rect = CGRect(x: x, y: Double(row) * rowH + 1, width: stripe, height: rowH - 2)
                        ctx.fill(Path(rect), with: .color(color.opacity(live ? 0.7 : 0.18)))
                        x += stripe * 2
                    }
                }
            }
        }
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}
