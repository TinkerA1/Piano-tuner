import SwiftUI

/// Scrollable 88-key keyboard. Shows the current note, which notes are tuned,
/// and lets the user tap a key to lock the tuner to it.
struct KeyboardStrip: View {
    let currentKey: Int?
    let tuned: Set<Int>
    var height: CGFloat = 78
    /// While measuring: how long the current note has been held (0…1),
    /// shown as green filling the key from the bottom.
    var fill: Double? = nil
    let onSelect: (Int) -> Void

    private var whiteWidth: CGFloat { height / 3 }

    private static let whiteKeys = PianoKeys.range.filter { !PianoKeys.isBlack($0) }
    private static let whiteIndex: [Int: Int] = {
        var map: [Int: Int] = [:]
        for (i, k) in whiteKeys.enumerated() { map[k] = i }
        return map
    }()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(Self.whiteKeys, id: \.self) { k in
                            whiteKey(k).id(k)
                        }
                    }
                    ForEach(PianoKeys.range.filter(PianoKeys.isBlack), id: \.self) { k in
                        blackKey(k)
                            .offset(x: CGFloat(Self.whiteIndex[k - 1]! + 1) * whiteWidth - whiteWidth * 0.3)
                            .id(k)
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(height: height + 4)
            .onAppear { scroll(proxy, animated: false) }
            .onChange(of: currentKey) { scroll(proxy, animated: true) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool) {
        let k = currentKey ?? 49
        let target = PianoKeys.isBlack(k) ? k - 1 : k
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(target, anchor: .center) }
        } else {
            proxy.scrollTo(target, anchor: .center)
        }
    }

    private func whiteKey(_ k: Int) -> some View {
        let isCurrent = k == currentKey
        return Button { onSelect(k) } label: {
            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(isCurrent ? Theme.keyHighlight : Color.white)
                if isCurrent { fillBar(height: height) }
                Rectangle().stroke(Color.black.opacity(0.25), lineWidth: 0.5)
                VStack(spacing: 2) {
                    if tuned.contains(k) {
                        Circle().fill(isCurrent ? Color.white : Theme.inTune).frame(width: 6, height: 6)
                    }
                    if PianoKeys.letter(k) == "C" || isCurrent {
                        Text(PianoKeys.name(k))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(isCurrent ? .white : .gray)
                    }
                }
                .padding(.bottom, 4)
            }
            .frame(width: whiteWidth, height: height)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(PianoKeys.name(k))\(tuned.contains(k) ? ", tuned" : "")")
    }

    @ViewBuilder
    private func fillBar(height h: CGFloat) -> some View {
        if let fill {
            Rectangle()
                .fill(Theme.inTune)
                .frame(height: h * max(0, min(1, fill)))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(.linear(duration: 0.15), value: fill)
        }
    }

    private func blackKey(_ k: Int) -> some View {
        let isCurrent = k == currentKey
        return Button { onSelect(k) } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(isCurrent ? Theme.keyHighlight : Color(white: 0.12))
                if isCurrent { fillBar(height: height * 0.6).clipShape(RoundedRectangle(cornerRadius: 2)) }
                if tuned.contains(k) {
                    Circle().fill(isCurrent ? Color.white : Theme.inTune).frame(width: 5, height: 5).padding(.bottom, 5)
                }
            }
            .frame(width: whiteWidth * 0.6, height: height * 0.6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(PianoKeys.name(k))\(tuned.contains(k) ? ", tuned" : "")")
    }
}
