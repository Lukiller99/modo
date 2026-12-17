import AppKit
import Observation
import SwiftUI

/// Colores de acento disponibles: todos apagados, para que la interfaz no canse
enum AccentChoice: String, CaseIterable, Identifiable {
    case indigo, salvia, oceano, arcilla, grafito
    var id: String { rawValue }
    var title: String {
        switch self {
        case .indigo: "Índigo"
        case .oceano: "Océano"
        default: rawValue.capitalized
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
    var title: String { self == .auto ? "Automático" : rawValue.capitalized }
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
    var title: String { self == .apilado ? "Apilado" : "Compacto" }
}

/// Espacio alrededor de cada número en la barra de menú
enum StatsSpacing: String, CaseIterable, Identifiable {
    case compacto, normal, amplio
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Margen a cada lado de cada widget, en puntos
    var padding: CGFloat { switch self { case .compacto: 2; case .normal: 8; case .amplio: 14 } }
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
    }

    func apply() { NSApp.appearance = appearance.nsAppearance }

    func setAccent(_ value: AccentChoice) { accent = value; UserDefaults.standard.set(value.rawValue, forKey: "ui.accent"); onChange?() }
    func setAppearance(_ value: AppearanceChoice) { appearance = value; UserDefaults.standard.set(value.rawValue, forKey: "ui.appearance"); apply(); onChange?() }
    func setShowModeName(_ value: Bool) { showModeName = value; UserDefaults.standard.set(value, forKey: "ui.showModeName"); onChange?() }
    func setStatsInterval(_ value: Double) { statsInterval = value; UserDefaults.standard.set(value, forKey: "stats.interval"); onChange?() }
    func setStatsSpacing(_ value: StatsSpacing) { statsSpacing = value; UserDefaults.standard.set(value.rawValue, forKey: "stats.spacing"); onChange?() }
    func setStatsStyle(_ value: StatsStyle) { statsStyle = value; UserDefaults.standard.set(value.rawValue, forKey: "stats.style"); onChange?() }
}
