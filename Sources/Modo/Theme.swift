import SwiftUI

// MARK: - Sistema de diseño de Modo
// Colores, tarjetas, botones y piezas pequeñas que comparten todas las pantallas.

enum Theme {
    static var accent: Color { AccentChoice.current.color }        // el que elige el usuario (por defecto índigo, como el ícono)
    static var accentDeep: Color { AccentChoice.current.deep }
    static let corner: CGFloat = 12

    static var gradient: LinearGradient {
        LinearGradient(colors: [accentDeep, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // Paleta apagada: tonos de baja saturación que no cansan la vista. Cada dato tiene su color.
    static let cpu  = Color(red: 0.36, green: 0.52, blue: 0.74)   // azul acero
    static let ram  = Color(red: 0.40, green: 0.64, blue: 0.54)   // salvia
    static let gpu  = Color(red: 0.58, green: 0.52, blue: 0.76)   // lavanda
    static let disk = Color(red: 0.33, green: 0.60, blue: 0.66)   // verde azulado
    static let temp = Color(red: 0.80, green: 0.54, blue: 0.42)   // arcilla
    static let power = Color(red: 0.78, green: 0.65, blue: 0.34)  // ocre (energía)
    static let good = Color(red: 0.40, green: 0.64, blue: 0.50)   // bien / activo
    static let warn = Color(red: 0.84, green: 0.67, blue: 0.38)   // atención
    static let bad  = Color(red: 0.78, green: 0.43, blue: 0.43)   // problema / destructivo

    /// Tono de la barra según lo llena que esté: normal → atención → problema
    static func level(_ fraction: Double, base: Color = accent) -> Color {
        fraction > 0.9 ? bad : fraction > 0.78 ? warn : base
    }
}

/// Icono y color de cada modo. Los que no conoce usan el índigo de Modo.
struct ModeStyle {
    let icon: String
    let tint: Color

    static func of(_ id: String) -> ModeStyle {
        switch id.lowercased() {
        case "gamemode", "game":      ModeStyle(icon: "gamecontroller.fill", tint: Color(red: 0.74, green: 0.46, blue: 0.54))
        case "codemode", "code":      ModeStyle(icon: "chevron.left.forwardslash.chevron.right", tint: Theme.cpu)
        case "normal":                ModeStyle(icon: "house.fill", tint: Theme.good)
        case "animate", "media":      ModeStyle(icon: "film.fill", tint: Theme.temp)
        default:                      ModeStyle(icon: "square.stack.3d.up.fill", tint: Theme.accent)
        }
    }

    /// «gamemode» → «Game mode»
    static func pretty(_ id: String) -> String {
        let lower = id.lowercased()
        if lower.hasSuffix("mode"), lower.count > 4 { return String(id.dropLast(4)).capitalized + " mode" }
        return id.capitalized
    }
}

// MARK: - Tarjetas

extension Theme {
    /// Relleno de los recuadros: SÓLIDO. La ventana puede ser translúcida, pero el texto nunca se apoya en el fondo borroso.
    static let cardFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.165, alpha: 1) : NSColor(white: 0.975, alpha: 1)
    })
}

extension View {
    /// Fondo sólido de recuadro con un toque de color por encima (el color es translúcido, la base no)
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
                .strokeBorder(highlighted ? tint.opacity(0.55) : Color.primary.opacity(0.07), lineWidth: highlighted ? 1.5 : 1))
    }
}

/// Etiqueta pequeña sobre cada grupo («MODOS», «APPS»…)
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
            .padding(.leading, 2)
    }
}

/// Cuadrado con degradado e icono (el logo de Modo y el icono de cada modo)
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

/// El trazo de Modo: un zigzag de una sola línea (el mismo del ícono de la app)
struct ZigzagShape: Shape {
    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * (1 - y)) }
        var path = Path()
        path.move(to: pt(0.60, 0.80)); path.addLine(to: pt(0.38, 0.49)); path.addLine(to: pt(0.62, 0.49)); path.addLine(to: pt(0.40, 0.20))
        return path
    }
}

/// Logo de Modo: plano, grafito con el zigzag en blanco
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

/// Barra de progreso fina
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

/// «● Activo: game» / «Sin modo activo»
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

/// Texto en cápsula (apps que se cierran, servicios…)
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

/// Barra superior de las pantallas secundarias: «‹ Modos» + título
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

/// Consola con el registro de lo que va haciendo el script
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

/// Reparte los hijos en filas que saltan de línea (para las cápsulas)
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

/// Botón principal: degradado del acento, ancho completo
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

/// Botón secundario: fondo suave
struct SoftButtonStyle: ButtonStyle {
    var tint: Color = .primary
    var fill = false          // true = ocupa todo el ancho
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium)).foregroundStyle(tint == .primary ? Color.primary : tint)
            .padding(.vertical, 9).padding(.horizontal, 12).frame(maxWidth: fill ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(configuration.isPressed ? 0.18 : 0.09)))
            .opacity(enabled ? 1 : 0.4)
    }
}
