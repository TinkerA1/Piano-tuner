import Charts
import SwiftUI

/// Welcome tour: one page per feature, each with a small live demo of the real control.
struct OnboardingView: View {
    @Environment(TunerEngine.self) private var tuner
    @Environment(\.verticalSizeClass) private var vSize
    let onFinish: () -> Void
    @State private var page = 0

    private var pages: [TourPage] { TourPage.all }
    private var isLast: Bool { page == pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(page + 1) of \(pages.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if !isLast {
                    Button("Skip tour") { withAnimation { page = pages.count - 1 } }
                        .font(.subheadline)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .frame(height: 40)

            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { i in
                    pageView(pages[i], active: page == i).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            dots.padding(.vertical, vSize == .compact ? 4 : 12)

            HStack(spacing: 12) {
                if page > 0 {
                    Button { withAnimation { page -= 1 } } label: {
                        Image(systemName: "chevron.left").font(.headline).frame(width: 28).padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Back")
                }
                Button(action: next) {
                    Text(isLast ? (tuner.permission == .undetermined ? "Allow microphone & start" : "Start tuning") : "Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.prominent)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, vSize == .compact ? 8 : 24)
        }
        .background(Theme.background)
    }

    private func next() {
        if !isLast { withAnimation { page += 1 }; return }
        Task {
            if tuner.permission == .undetermined { await tuner.requestPermission() }
            onFinish()
        }
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(pages.indices, id: \.self) { i in
                Capsule()
                    .fill(i == page ? Color.primary : Color.primary.opacity(0.2))
                    .frame(width: i == page ? 18 : 6, height: 6)
            }
        }
        .animation(.snappy, value: page)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func pageView(_ p: TourPage, active: Bool) -> some View {
        let text = VStack(alignment: .leading, spacing: 12) {
            Eyebrow(text: p.eyebrow)
            Text(p.title).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text(.init(p.text)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !p.points.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(p.points, id: \.text) { pt in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: pt.icon).font(.subheadline).frame(width: 20).foregroundStyle(.primary)
                            Text(.init(pt.text)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        let demo = TourDemo(kind: p.demo, active: active)
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))

        if vSize == .compact {
            HStack(alignment: .center, spacing: 24) {
                demo.frame(maxHeight: .infinity)
                ScrollView { text.padding(.vertical) }
            }
            .padding(.horizontal, 24)
        } else {
            ScrollView {
                VStack(spacing: 22) {
                    demo.frame(height: 230)
                    text
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

// MARK: - Content

struct TourPage {
    struct Point { let icon: String; let text: String }
    enum Demo { case welcome, gauge, strobe, keyboard, measure, guided, unison, tools, pianos, ready }

    let eyebrow: String
    let title: String
    let text: String
    var points: [Point] = []
    let demo: Demo

    static let all: [TourPage] = [
        TourPage(eyebrow: "Welcome", title: "Tune your own piano",
                 text: "Tuner listens through your iPhone's microphone and guides you, string by string, to a professional-quality tuning. No experience needed: this tour shows you what each part of the app does.",
                 points: [
                    Point(icon: "scope", text: "Precise to a fraction of a cent"),
                    Point(icon: "chart.xyaxis.line", text: "A stretch curve fitted to *your* piano's strings"),
                    Point(icon: "list.number", text: "Optional step-by-step guidance"),
                 ], demo: .welcome),
        TourPage(eyebrow: "Tune · The gauge", title: "Just play a note",
                 text: "The app recognises the key you're playing and shows how far it is from its target, in **cents** (1/100 of a semitone).",
                 points: [
                    Point(icon: "arrow.left", text: "Needle left and **amber**: flat (too low). Tighten the string: turn the pin **clockwise**."),
                    Point(icon: "arrow.right", text: "Needle right and **blue**: sharp (too high). Turn **counter-clockwise**."),
                    Point(icon: "checkmark.circle", text: "**Green**: in tune. You'll feel a tap and the key gets a tick."),
                 ], demo: .gauge),
        TourPage(eyebrow: "Tune · Fine detail", title: "Stripes and steady readings",
                 text: "The stripe band above the gauge is the most sensitive indicator. Stripes drift **left when flat** and **right when sharp**, and stand still when you're there.",
                 points: [
                    Point(icon: "pause.circle", text: "**Steady readings**: a note's pitch drifts as it rings, so the app reads every strike at the same moment and holds that number (marked \"steady\"). Strike again for a fresh reading."),
                 ], demo: .strobe),
        TourPage(eyebrow: "Tune · The keyboard", title: "Auto-detect or lock a note",
                 text: "The keyboard strip shows which note you're on and which notes are already tuned.",
                 points: [
                    Point(icon: "waveform", text: "**Auto-detect** follows whatever you play."),
                    Point(icon: "lock", text: "**Tap a key** to lock onto it, which is useful in noisy rooms or very high and low notes. Tap **Auto-detect** to go back."),
                    Point(icon: "speaker.wave.2", text: "The speaker button plays the target pitch."),
                 ], demo: .keyboard),
        TourPage(eyebrow: "My Piano · Measure", title: "Measure before you tune",
                 text: "Play each note once when asked. **Quick** checks 30 notes in about 3 minutes; **Full** checks all 88.",
                 points: [
                    Point(icon: "chart.bar", text: "See how far off every note is, and get a recommendation: a normal tuning, a **pitch raise** first, or tuning where it is."),
                    Point(icon: "sparkles", text: "Measuring also teaches the app your strings, so the targets fit your piano from the first note."),
                 ], demo: .measure),
        TourPage(eyebrow: "My Piano · Guided tuning", title: "Let the app lead",
                 text: "Guided tuning takes you through the notes in the right order and moves on by itself when each one is done.",
                 points: [
                    Point(icon: "speaker.slash", text: "Tells you which strings to mute"),
                    Point(icon: "arrow.up.right", text: "Pitch raise mode sets each note slightly past its target (**overpull**) so the piano settles at pitch"),
                    Point(icon: "bookmark", text: "Stop any time; your place is saved for next time"),
                 ], demo: .guided),
        TourPage(eyebrow: "Tune · Unison", title: "Match the strings",
                 text: "Most notes have two or three strings. When they disagree you hear a wavering, called **beats**. Switch the top of the Tune screen to **Unison** and the ring pulses at the beat rate.",
                 points: [
                    Point(icon: "tortoise", text: "Pulsing slows down: keep turning the same way"),
                    Point(icon: "hare", text: "Pulsing speeds up: turn the other way"),
                    Point(icon: "circle", text: "Ring still and green: the strings agree"),
                 ], demo: .unison),
        TourPage(eyebrow: "Tune · ••• menu", title: "More tools",
                 text: "The Tune screen has a few extra tools. Most live in the **•••** menu at the top right.",
                 points: [
                    Point(icon: "pin", text: "**Check the pin**: strike hard three times to make sure the tuning holds"),
                    Point(icon: "arrow.up.left.and.arrow.down.right", text: "**Big display**: a huge readout you can see from the pins"),
                    Point(icon: "rectangle.landscape.rotate", text: "**Landscape**: turn the phone sideways for a wider layout"),
                    Point(icon: "record.circle", text: "**Record sample**: saves the last few seconds of audio if a note misbehaves"),
                 ], demo: .tools),
        TourPage(eyebrow: "My Piano · Pianos", title: "One profile per piano",
                 text: "Add every piano you tune. Each keeps its own measurements, pitch, stretch style, progress and guided session.",
                 points: [
                    Point(icon: "pianokeys", text: "Choose the type (spinet, upright, grand) for a good starting point"),
                    Point(icon: "slider.horizontal.3", text: "**Stretch**: Gentle, Balanced (recommended) or Concert"),
                    Point(icon: "tuningfork", text: "**Pitch**: leave A4 at 440 Hz unless you have a reason not to"),
                 ], demo: .pianos),
        TourPage(eyebrow: "Ready", title: "Before you start",
                 text: "Find the full explanations any time on the **Guide** tab.",
                 points: [
                    Point(icon: "wrench.and.screwdriver", text: "A **tuning lever** that fits your pins, and **mutes** (rubber wedges or felt strip)"),
                    Point(icon: "ear", text: "A **quiet room**. Fans and conversation make readings jumpy"),
                    Point(icon: "iphone", text: "Place the phone on the music desk or inside the piano, near the strings"),
                    Point(icon: "mic", text: "Tuner needs the **microphone** to hear your piano. Nothing is recorded unless you tap Record"),
                 ], demo: .ready),
    ]
}

// MARK: - Demos

/// Small self-running illustrations built from the app's own controls.
private struct TourDemo: View {
    let kind: TourPage.Demo
    let active: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { tl in
            let t = active ? tl.date.timeIntervalSinceReferenceDate : 0
            content(t: t)
        }
    }

    @ViewBuilder
    private func content(t: Double) -> some View {
        switch kind {
        case .welcome: welcome
        case .gauge: gauge(t: t)
        case .strobe: strobe(t: t)
        case .keyboard: keyboard(t: t)
        case .measure: measure
        case .guided: guided(t: t)
        case .unison: unison(t: t)
        case .tools: tools
        case .pianos: pianos
        case .ready: ready
        }
    }

    /// Repeating "tune it in" motion: starts off, settles to 0, holds, repeats.
    private func settling(_ t: Double, start: Double, period: Double = 6) -> Double {
        let p = t.truncatingRemainder(dividingBy: period)
        let tuneTime = period * 0.65
        guard p < tuneTime else { return 0 }
        let x = p / tuneTime
        return start * (1 - x) * (1 - x) + (x > 0.85 ? 0 : 0.6 * sin(p * 3))
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(systemName: "tuningfork").font(.system(size: 64, weight: .ultraLight))
            Text("Tuner").font(.title.weight(.semibold))
            HStack(spacing: 14) {
                swatch(Theme.flat, "Flat"); swatch(Theme.inTune, "In tune"); swatch(Theme.sharp, "Sharp")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity)
    }

    private func swatch(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { Circle().fill(c).frame(width: 8, height: 8); Text(t) }
    }

    private func noteLabel(_ letter: String, _ octave: String) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 1) {
            Text(letter).font(.system(size: 34, weight: .semibold))
            Text(octave).font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
        }
    }

    private func gauge(t: Double) -> some View {
        let c = settling(t, start: -24)
        return VStack(spacing: 4) {
            HStack(alignment: .lastTextBaseline) {
                noteLabel("A", "4")
                Spacer()
                Text(String(format: "%+.1f", c)).font(.system(size: 30, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.status(cents: c))
                Text("cents").font(.caption).foregroundStyle(.secondary)
            }
            GaugeView(cents: c, live: true)
        }
    }

    private func strobe(t: Double) -> some View {
        let c = settling(t, start: 9, period: 7)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                noteLabel("E", "5")
                Spacer()
                Text(String(format: "%+.1f", c)).font(.system(size: 30, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.status(cents: c))
                Text(abs(c) < 0.05 ? "cents · steady" : "cents").font(.caption).foregroundStyle(.secondary)
            }
            StrobeView(cents: c, live: active).frame(height: 54)
            HStack {
                Label("flat", systemImage: "arrow.left"); Spacer(); Label("sharp", systemImage: "arrow.right").labelStyle(TrailingIconLabelStyle())
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity)
    }

    private func keyboard(t: Double) -> some View {
        let sequence = [40, 44, 47, 52, 49]
        let i = Int(t / 1.6) % sequence.count
        let key = sequence[i]
        let locked = i == sequence.count - 1
        return VStack(spacing: 14) {
            HStack {
                noteLabel(PianoKeys.letter(key), "\(PianoKeys.octave(key))")
                    .contentTransition(.numericText()).animation(.snappy, value: key)
                Spacer()
                Label(locked ? "Locked" : "Auto-detect", systemImage: locked ? "lock.fill" : "waveform")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().strokeBorder(Theme.hairline))
            }
            KeyboardStrip(currentKey: key, tuned: [37, 39, 41, 42, 44], height: 64) { _ in }
                .allowsHitTesting(false)
        }
        .frame(maxHeight: .infinity)
    }

    private struct Bar: Identifiable { let key: Int; let cents: Double; var id: Int { key } }
    private static let surveyBars: [Bar] = stride(from: 1, through: 88, by: 3).map { k in
        let x = Double(k)
        let c = -9 + 3 * sin(x * 0.45) + 2 * cos(x * 1.7) - (x > 70 ? (x - 70) * 0.5 : 0)
        return Bar(key: k, cents: c)
    }

    private var measure: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("−9").font(.system(size: 30, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.flat)
                Text("cents on average").font(.subheadline).foregroundStyle(.secondary)
            }
            Chart(Self.surveyBars) { b in
                BarMark(x: .value("Key", b.key), y: .value("Cents", b.cents), width: 4)
                    .foregroundStyle(Theme.status(cents: b.cents, tolerance: 3))
            }
            .chartXScale(domain: 0...89)
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: [0, -10, -20]) }
            Text("Recommendation: pitch raise first").font(.footnote.weight(.medium))
        }
    }

    private func guided(t: Double) -> some View {
        let notes = [("A", "4"), ("A♯", "4"), ("B", "4"), ("C", "5")]
        let step = Int(t / 2) % notes.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow(text: "Guided tuning")
                Spacer()
                Text("\(step + 12) of 88").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(step + 12), total: 88).tint(.primary)
            HStack(alignment: .center, spacing: 14) {
                noteLabel(notes[step].0, notes[step].1)
                    .contentTransition(.numericText()).animation(.snappy, value: step)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tune the middle string").font(.subheadline.weight(.medium))
                    Text("Mute the two outer strings").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
            StrobeView(cents: settling(t, start: -7, period: 2), live: active).frame(height: 30)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                stepChip("Tune", done: true)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                stepChip("Pin check", done: false)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                stepChip("Unison", done: false)
            }
        }
    }

    private func stepChip(_ t: String, done: Bool) -> some View {
        Label(t, systemImage: done ? "checkmark.circle.fill" : "circle")
            .font(.caption)
            .foregroundStyle(done ? Theme.inTune : .secondary)
    }

    private func unison(t: Double) -> some View {
        let period = 8.0
        let p = t.truncatingRemainder(dividingBy: period)
        let rate = max(0, 4 * (1 - p / (period * 0.7)))
        let clean = rate < 0.3
        return VStack(spacing: 6) {
            BeatPulse(rate: rate, depth: 10, clean: clean, live: active)
            Text(clean ? "Strings agree" : String(format: "%.1f beats per second", rate))
                .font(.headline.monospacedDigit())
                .foregroundStyle(clean ? Theme.inTune : .primary)
            Text(clean ? "No beating: this unison is clean" : "Slowing, keep going").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var tools: some View {
        let items: [(String, String)] = [
            ("pin", "Pin check"), ("arrow.up.left.and.arrow.down.right", "Big display"),
            ("rectangle.landscape.rotate", "Landscape"), ("pause.circle", "Steady readings"),
            ("speaker.wave.2", "Reference tone"), ("record.circle", "Record sample"),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(items, id: \.1) { item in
                VStack(spacing: 6) {
                    Image(systemName: item.0).font(.title3.weight(.light)).frame(height: 26)
                    Text(item.1).font(.caption2).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var pianos: some View {
        let rows: [(String, String, String, Bool)] = [
            ("Living room", "Upright · Balanced", "62 of 88 tuned", true),
            ("Church", "Grand · Concert", "Measured", false),
            ("Studio", "Spinet · Gentle", "A4 = 438 Hz", false),
        ]
        return VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                let r = rows[i]
                HStack(spacing: 12) {
                    Image(systemName: r.3 ? "checkmark" : "pianokeys").frame(width: 20)
                        .foregroundStyle(r.3 ? .primary : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.0).font(.subheadline.weight(.medium))
                        Text(r.1).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(r.2).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 10)
                if i < rows.count - 1 { Divider() }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var ready: some View {
        VStack(spacing: 16) {
            Image(systemName: "mic").font(.system(size: 54, weight: .ultraLight))
            Text("Strike A4 firmly and let it ring.").font(.headline)
            Text("A4 is the A just above middle C.").font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxHeight: .infinity)
    }
}
