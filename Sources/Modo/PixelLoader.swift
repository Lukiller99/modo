import SwiftUI

/// A loading indicator made of small squares that light up out of step, each on its own rhythm.
/// It is drawn from the clock (no state), at 15 frames per second, and stays still if the user asked to reduce motion.
struct PixelLoader: View {
    var columns = 5
    var rows = 3
    var size: CGFloat = 5
    var spacing: CGFloat = 2
    var color: Color = Theme.accent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A fixed pseudo-random number in 0..<1 for each square (same every time, so the pattern doesn't jump between redraws)
    private static func noise(_ i: Int, _ salt: Int) -> Double {
        let x = sin(Double(i * 12 + salt) * 12.9898) * 43758.5453
        return x - x.rounded(.down)
    }

    /// One blink: dark, a bright flash, a dimmer afterglow, dark again
    static func level(_ phase: Double) -> Double {
        switch phase {
        case ..<0.2: 0.12
        case ..<0.45: 1
        case ..<0.7: 0.35
        default: 0.12
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            VStack(spacing: spacing) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: spacing) {
                        ForEach(0..<columns, id: \.self) { c in
                            let i = r * columns + c
                            let duration = 1.2 + Self.noise(i, 7) * 1.2
                            let phase = ((t + Self.noise(i, 3) * 1.6) / duration).truncatingRemainder(dividingBy: 1)
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(color)
                                .frame(width: size, height: size)
                                .opacity(reduceMotion ? 0.5 : Self.level(phase))
                        }
                    }
                }
            }
        }
        .accessibilityLabel(L("Cargando"))
    }
}
