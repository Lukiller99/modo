import SwiftUI

// MARK: - Modo's design system
// Colors, cards, buttons and small pieces shared by all the screens.

enum Theme {
    static var accent: Color { AccentChoice.current.color }        // the one the user picks (indigo by default, like the icon)
    static var accentDeep: Color { AccentChoice.current.deep }
    static let corner: CGFloat = 12

    static var gradient: LinearGradient {
        LinearGradient(colors: [accentDeep, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // Muted palette: low-saturation tones that don't tire the eyes. Each piece of data has its color.
    static let cpu  = Color(red: 0.36, green: 0.52, blue: 0.74)   // azul acero
    static let ram  = Color(red: 0.40, green: 0.64, blue: 0.54)   // salvia
    static let gpu  = Color(red: 0.58, green: 0.52, blue: 0.76)   // lavanda
    static let disk = Color(red: 0.33, green: 0.60, blue: 0.66)   // verde azulado
    static let temp = Color(red: 0.80, green: 0.54, blue: 0.42)   // arcilla
    static let power = Color(red: 0.78, green: 0.65, blue: 0.34)  // ochre (energy)
    static let claude = Color(red: 0.85, green: 0.47, blue: 0.34) // Claude's terracotta
    static let good = Color(red: 0.40, green: 0.64, blue: 0.50)   // bien / activo
    static let warn = Color(red: 0.84, green: 0.67, blue: 0.38)   // warning
    static let bad  = Color(red: 0.78, green: 0.43, blue: 0.43)   // problema / destructivo

    /// A color with its own value for the dark and the light appearance (the same hue, brighter on dark and deeper on light so text stays readable)
    static func adaptive(dark: Color, light: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }

    /// Claude's terracotta for numbers, bars and curves: readable on both appearances
    static let claudeInk = adaptive(dark: Color(red: 0.96, green: 0.60, blue: 0.46), light: Color(red: 0.74, green: 0.33, blue: 0.20))
    /// Pace messages: fast (amber), normal (green), limit reached (red)
    static let paceFast = adaptive(dark: Color(red: 0.98, green: 0.78, blue: 0.45), light: Color(red: 0.62, green: 0.42, blue: 0.06))
    static let paceGood = adaptive(dark: Color(red: 0.52, green: 0.82, blue: 0.64), light: Color(red: 0.18, green: 0.48, blue: 0.30))
    static let paceBad  = adaptive(dark: Color(red: 0.97, green: 0.55, blue: 0.55), light: Color(red: 0.72, green: 0.25, blue: 0.25))

    /// Bar tone by how full it is: normal → warning → problem
    static func level(_ fraction: Double, base: Color = accent) -> Color {
        fraction > 0.9 ? bad : fraction > 0.78 ? warn : base
    }
}

/// Icon and color of each mode. Ones it doesn't know use Modo's indigo.
struct ModeStyle {
    let icon: String
    let tint: Color

    /// What the mode looks like without the user's choice (by its name)
    static func automatic(_ id: String) -> ModeStyle {
        switch id.lowercased() {
        case "gamemode", "game":      ModeStyle(icon: "gamecontroller.fill", tint: Color(red: 0.74, green: 0.46, blue: 0.54))
        case "codemode", "code":      ModeStyle(icon: "chevron.left.forwardslash.chevron.right", tint: Theme.cpu)
        case "normal":                ModeStyle(icon: "house.fill", tint: Theme.good)
        case "animate", "media":      ModeStyle(icon: "film.fill", tint: Theme.temp)
        default:                      ModeStyle(icon: "square.stack.3d.up.fill", tint: Theme.accent)
        }
    }

    /// The icon the user picked for the mode (if any) over the automatic look
    @MainActor static func of(_ id: String) -> ModeStyle {
        let base = automatic(id)
        guard let chosen = ModeIcons.shared.overrides[id] else { return base }
        return ModeStyle(icon: chosen, tint: base.tint)
    }

    /// «gamemode» → «Game mode»
    static func pretty(_ id: String) -> String {
        let lower = id.lowercased()
        if lower.hasSuffix("mode"), lower.count > 4 { return String(id.dropLast(4)).capitalized + " mode" }
        return id.capitalized
    }
}

/// Icons the user picked for their modes (saved in UserDefaults by mode name). Observable, so lists update at once.
@MainActor
@Observable
final class ModeIcons {
    static let shared = ModeIcons()
    private(set) var overrides: [String: String]
    private static let key = "modes.icons"

    private init() { overrides = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:] }

    /// Icons offered in the picker (SF Symbols). Any that this macOS doesn't have is left out.
    static let catalog: [String] = [
        "square.stack.3d.up.fill", "house.fill", "briefcase.fill", "laptopcomputer", "desktopcomputer", "keyboard.fill",
        "chevron.left.forwardslash.chevron.right", "terminal.fill", "hammer.fill", "wrench.and.screwdriver.fill", "cpu.fill", "server.rack",
        "gamecontroller.fill", "film.fill", "play.rectangle.fill", "tv.fill", "video.fill", "camera.fill",
        "photo.fill", "paintbrush.fill", "paintpalette.fill", "pencil.and.outline", "music.note", "headphones",
        "mic.fill", "theatermasks.fill", "book.fill", "graduationcap.fill", "brain.head.profile", "lightbulb.fill",
        "chart.line.uptrend.xyaxis", "creditcard.fill", "cart.fill", "bag.fill", "envelope.fill", "message.fill",
        "phone.fill", "globe", "network", "calendar", "clock.fill", "timer",
        "bell.fill", "lock.fill", "shield.fill", "eye.fill", "gearshape.fill", "puzzlepiece.fill",
        "bolt.fill", "flame.fill", "leaf.fill", "moon.fill", "sun.max.fill", "cloud.fill",
        "snowflake", "drop.fill", "wind", "heart.fill", "star.fill", "sparkles",
        "wand.and.stars", "paperplane.fill", "airplane", "car.fill", "bicycle", "figure.run",
        "dumbbell.fill", "cup.and.saucer.fill", "fork.knife", "gift.fill", "pawprint.fill", "trash.fill",
    ].filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }

    /// nil = go back to the automatic icon
    func set(_ symbol: String?, for id: String) {
        if let symbol, symbol != ModeStyle.automatic(id).icon { overrides[id] = symbol } else { overrides[id] = nil }
        UserDefaults.standard.set(overrides, forKey: Self.key)
    }

    func remove(_ id: String) { set(nil, for: id) }
}

// MARK: - Tarjetas

extension Theme {
    /// Fill of the boxes: SOLID. The window can be translucent, but text never rests on the blurred background.
    static let cardFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.185, alpha: 1) : NSColor(white: 0.975, alpha: 1)
    })
}

extension Theme {
    /// Small captions and labels inside boxes: softer than the main text but clearly readable (the system's "secondary" gets too faint on dark boxes)
    static let softText = Color.primary.opacity(0.68)

    /// The same hue as `tint`, lighter on dark boxes and deeper on light ones, so small icons and marks don't sink into the box
    static func legible(_ tint: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let base = NSColor(tint)
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return base.blended(withFraction: dark ? 0.32 : 0.22, of: dark ? .white : .black) ?? base
        })
    }
}

extension View {
    /// Solid box background with a touch of color on top (the color is translucent, the base isn't)
    func solidCard(radius: CGFloat, wash: Color = .clear) -> some View {
        background(ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.cardFill)
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(wash)
        })
    }

    func card(padding: CGFloat = 12, highlighted: Bool = false, tint: Color = Theme.accent) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .solidCard(radius: Theme.corner, wash: highlighted ? tint.opacity(0.10) : .clear)
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(highlighted ? tint.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: highlighted ? 1.5 : 1))
    }
}

/// Small label above each group ("MODOS", "APPS"…)
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
            .padding(.leading, 2)
    }
}

/// Square with a gradient and icon (Modo's logo and each mode's icon)
struct IconBadge: View {
    let symbol: String
    var tint: Color = Theme.accent
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .shadow(color: tint.opacity(0.35), radius: 4, y: 2)
    }
}

/// Modo's stroke: a single-line zigzag (the same as the app icon)
struct ZigzagShape: Shape {
    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * (1 - y)) }
        var path = Path()
        path.move(to: pt(0.60, 0.80)); path.addLine(to: pt(0.38, 0.49)); path.addLine(to: pt(0.62, 0.49)); path.addLine(to: pt(0.40, 0.20))
        return path
    }
}

/// Modo logo: flat, graphite with the zigzag in white
struct ModoLogo: View {
    var size: CGFloat = 30
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Color(red: 0.12, green: 0.13, blue: 0.16))
            ZigzagShape().stroke(.white, style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round, lineJoin: .round))
                .padding(size * 0.1)
        }
        .frame(width: size, height: size)
    }
}

/// Thin progress bar
struct MeterBar: View {
    let fraction: Double
    let tint: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule().fill(tint.gradient).frame(width: max(5, g.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

/// "● Activo: game" / "Sin modo activo"
struct StatusPill: View {
    let text: String
    let active: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(active ? Theme.good : Color.secondary.opacity(0.6)).frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(active ? Theme.good.opacity(0.14) : Color.primary.opacity(0.06)))
        .foregroundStyle(active ? Theme.good : Color.secondary)
    }
}

/// Capsule text (apps that are closed, services…)
struct Chip: View {
    let text: String
    var tint: Color = .secondary
    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(tint == .secondary ? Color.primary : tint)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(tint == .secondary ? 0.10 : 0.14)))
    }
}

/// Top bar of the secondary screens: "‹ Modos" + title
struct ScreenHeader: View {
    let title: String
    var subtitle: String?
    var backTitle = L("Modos")
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: back) { Label(backTitle, systemImage: "chevron.left").font(.callout.weight(.medium)) }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.bold))
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
}

/// Console with the log of what the script is doing
struct LogView: View {
    let lines: [String]
    var body: some View {
        ScrollView {
            Text(lines.joined(separator: "\n"))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        .frame(maxHeight: 150).padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

/// Lays the children out in rows that wrap (for the capsules)
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing; rowHeight = max(rowHeight, size.height); width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Botones

/// Main button: accent gradient, full width
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold)).foregroundStyle(.white)
            .padding(.vertical, 10).padding(.horizontal, 14).frame(maxWidth: .infinity)
            .background(Theme.gradient.opacity(enabled ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// Secondary button: soft background
struct SoftButtonStyle: ButtonStyle {
    var tint: Color = .primary
    var fill = false          // true = takes the full width
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium)).foregroundStyle(tint == .primary ? Color.primary : tint)
            .padding(.vertical, 9).padding(.horizontal, 12).frame(maxWidth: fill ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(configuration.isPressed ? 0.18 : 0.09)))
            .opacity(enabled ? 1 : 0.4)
    }
}
