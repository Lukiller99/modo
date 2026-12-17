import AppKit
import Observation
import SwiftUI

/// Colores de acento disponibles: todos apagados, para que la interfaz no canse
enum AccentChoice: String, CaseIterable, Identifiable {
    case indigo, salvia, oceano, arcilla, grafito
    var id: String { rawValue }
    var title: String {
        switch self {
        case .indigo: L("Índigo")
        case .salvia: L("Salvia")
        case .oceano: L("Océano")
        case .arcilla: L("Arcilla")
        case .grafito: L("Grafito")
        }
    }

    var color: Color {
        switch self {
        case .indigo:  Color(red: 0.40, green: 0.43, blue: 0.78)
        case .salvia:  Color(red: 0.36, green: 0.62, blue: 0.52)
        case .oceano:  Color(red: 0.30, green: 0.55, blue: 0.72)
        case .arcilla: Color(red: 0.80, green: 0.50, blue: 0.38)
        case .grafito: Color(red: 0.46, green: 0.49, blue: 0.56)
        }
    }
    /// Tono más oscuro para el principio del degradado
    var deep: Color {
        switch self {
        case .indigo:  Color(red: 0.28, green: 0.30, blue: 0.64)
        case .salvia:  Color(red: 0.24, green: 0.46, blue: 0.38)
        case .oceano:  Color(red: 0.20, green: 0.38, blue: 0.58)
        case .arcilla: Color(red: 0.64, green: 0.36, blue: 0.27)
        case .grafito: Color(red: 0.31, green: 0.33, blue: 0.39)
        }
    }

    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: "ui.accent") ?? "") ?? .indigo
    }
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case auto, claro, oscuro
    var id: String { rawValue }
    var title: String { switch self { case .auto: L("Automático"); case .claro: L("Claro"); case .oscuro: L("Oscuro") } }
    var nsAppearance: NSAppearance? {
        switch self {
        case .auto: nil
        case .claro: NSAppearance(named: .aqua)
        case .oscuro: NSAppearance(named: .darkAqua)
        }
    }
}

/// Estilo del monitor en la barra de menú
enum StatsStyle: String, CaseIterable, Identifiable {
    case apilado, compacto
    var id: String { rawValue }
    var title: String { self == .apilado ? L("Apilado") : L("Compacto") }
}

/// Espacio alrededor de cada número en la barra de menú
enum StatsSpacing: String, CaseIterable, Identifiable {
    case compacto, normal, amplio
    var id: String { rawValue }
    var title: String { switch self { case .compacto: L("Compacto"); case .normal: L("Normal"); case .amplio: L("Amplio") } }
    /// Margen a cada lado de cada widget, en puntos
    var padding: CGFloat { switch self { case .compacto: 2; case .normal: 8; case .amplio: 14 } }
}

/// Color de los números de los widgets en la barra de menú
enum StatsColor: String, CaseIterable, Identifiable {
    case automatico, porDato, segunCarga, acento, blanco
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatico: L("Automático")
        case .porDato: L("Por dato")
        case .segunCarga: L("Según la carga")
        case .acento: L("Color de acento")
        case .blanco: L("Blanco")
        }
    }
}

/// Tipografía de los números
enum StatsFont: String, CaseIterable, Identifiable {
    case redondeada, sistema, monoespaciada, serif
    var id: String { rawValue }
    var title: String { switch self { case .redondeada: L("Redondeada"); case .sistema: L("Sistema"); case .monoespaciada: L("Monoespaciada"); case .serif: L("Serif") } }
    var design: Font.Design { switch self { case .redondeada: .rounded; case .sistema: .default; case .monoespaciada: .monospaced; case .serif: .serif } }
}

/// Tamaño de los números
enum StatsSize: String, CaseIterable, Identifiable {
    case pequeno, normal, grande
    var id: String { rawValue }
    var title: String { switch self { case .pequeno: L("Pequeño"); case .normal: L("Normal"); case .grande: L("Grande") } }
    var scale: CGFloat { switch self { case .pequeno: 0.92; case .normal: 1; case .grande: 1.1 } }
}

/// Color propio de un widget (anula el ajuste general)
enum WidgetTint: String, CaseIterable, Identifiable {
    case global, automatico, blanco, acento, azul, salvia, lavanda, turquesa, arcilla, ocre, rojo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .global: L("Como el resto")
        case .automatico: L("Automático (color de la barra)")
        case .blanco: L("Blanco")
        case .acento: L("Color de acento")
        case .azul: L("Azul")
        case .salvia: L("Salvia")
        case .lavanda: L("Lavanda")
        case .turquesa: L("Turquesa")
        case .arcilla: L("Arcilla")
        case .ocre: L("Ocre")
        case .rojo: L("Rojo")
        }
    }
    /// nil: sin color fijo (sigue el ajuste general o el automático)
    var color: Color? {
        switch self {
        case .global, .automatico: nil
        case .blanco: .white
        case .acento: Theme.accent
        case .azul: Theme.cpu
        case .salvia: Theme.ram
        case .lavanda: Theme.gpu
        case .turquesa: Theme.disk
        case .arcilla: Theme.temp
        case .ocre: Theme.power
        case .rojo: Theme.bad
        }
    }
}

/// Cómo se pintan los widgets de la barra: color, tipografía y tamaño
struct WidgetLook: Equatable {
    var color: StatsColor = .automatico
    var font: StatsFont = .redondeada
    var size: StatsSize = .normal
    var tints: [WidgetKind: WidgetTint] = [:]       // color propio de cada widget

    func tint(_ kind: WidgetKind) -> WidgetTint { tints[kind] ?? .global }
    /// ¿Este widget se pinta como imagen «plantilla» (del color de la barra)?
    func usesTemplate(_ kind: WidgetKind) -> Bool {
        switch tint(kind) {
        case .global: color == .automatico
        case .automatico: true
        default: false
        }
    }
}

/// Ajustes de la app que se guardan en UserDefaults. Una sola copia compartida: la leen la ventana, el panel y la barra de menú.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private(set) var accent: AccentChoice
    private(set) var appearance: AppearanceChoice
    private(set) var showModeName: Bool
    private(set) var statsInterval: Double      // segundos entre lecturas
    private(set) var statsStyle: StatsStyle
    private(set) var statsSpacing: StatsSpacing
    private(set) var statsColor: StatsColor
    private(set) var statsFont: StatsFont
    private(set) var statsSize: StatsSize
    private(set) var statsTints: [WidgetKind: WidgetTint]
    @ObservationIgnored var onChange: (() -> Void)?

    private init() {
        let d = UserDefaults.standard
        accent = AccentChoice.current
        appearance = AppearanceChoice(rawValue: d.string(forKey: "ui.appearance") ?? "") ?? .auto
        showModeName = d.object(forKey: "ui.showModeName") as? Bool ?? true
        let interval = d.double(forKey: "stats.interval")
        statsInterval = interval > 0 ? interval : 2
        statsStyle = StatsStyle(rawValue: d.string(forKey: "stats.style") ?? "") ?? .apilado
        statsSpacing = StatsSpacing(rawValue: d.string(forKey: "stats.spacing") ?? "") ?? .normal
        statsColor = StatsColor(rawValue: d.string(forKey: "stats.color") ?? "") ?? .automatico
        statsFont = StatsFont(rawValue: d.string(forKey: "stats.font") ?? "") ?? .redondeada
        statsSize = StatsSize(rawValue: d.string(forKey: "stats.size") ?? "") ?? .normal
        let saved = d.dictionary(forKey: "stats.tints") as? [String: String] ?? [:]
        statsTints = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
            guard let kind = WidgetKind(rawValue: key), let tint = WidgetTint(rawValue: value) else { return nil }
            return (kind, tint)
        })
    }

    var widgetLook: WidgetLook { WidgetLook(color: statsColor, font: statsFont, size: statsSize, tints: statsTints) }

    func apply() { NSApp.appearance = appearance.nsAppearance }

    func setAccent(_ value: AccentChoice) { accent = value; UserDefaults.standard.set(value.rawValue, forKey: "ui.accent"); onChange?() }
    func setAppearance(_ value: AppearanceChoice) { appearance = value; UserDefaults.standard.set(value.rawValue, forKey: "ui.appearance"); apply(); onChange?() }
    func setShowModeName(_ value: Bool) { showModeName = value; UserDefaults.standard.set(value, forKey: "ui.showModeName"); onChange?() }
    func setStatsInterval(_ value: Double) { statsInterval = value; UserDefaults.standard.set(value, forKey: "stats.interval"); onChange?() }
    func setStatsSpacing(_ value: StatsSpacing) { statsSpacing = value; UserDefaults.standard.set(value.rawValue, forKey: "stats.spacing"); onChange?() }
    func setStatsColor(_ value: StatsColor) { statsColor = value; UserDefaults.standard.set(value.rawValue, forKey: "stats.color"); onChange?() }
    func setStatsFont(_ value: StatsFont) { statsFont = value; UserDefaults.standard.set(value.rawValue, forKey: "stats.font"); onChange?() }
    func setStatsSize(_ value: StatsSize) { statsSize = value; UserDefaults.standard.set(value.rawValue, forKey: "stats.size"); onChange?() }
    func setStatsTint(_ kind: WidgetKind, _ value: WidgetTint) {
        if value == .global { statsTints[kind] = nil } else { statsTints[kind] = value }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: statsTints.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: "stats.tints")
        onChange?()
    }
    func setStatsStyle(_ value: StatsStyle) { statsStyle = value; UserDefaults.standard.set(value.rawValue, forKey: "stats.style"); onChange?() }
}
