import Foundation

/// Textos de la app: el español es el idioma base del código y cada texto se busca por su propio contenido.
/// Si macOS está en inglés (o en cualquier idioma que no sea español), se usa `en.lproj/Localizable.strings`.
/// Si falta una traducción se muestra el texto en español en vez de romper nada.
///
/// Los datos que cambian («%@») se escriben con «%@» en la clave y se pasan aparte: L("Activo: %@", nombre)
func L(_ key: String, _ args: Any...) -> String {
    let text = NSLocalizedString(key, comment: "")
    guard !args.isEmpty else { return text }
    return String(format: text, arguments: args.map { String(describing: $0) as NSString })
}

enum Lang {
    /// «es» o «en»: el idioma que está usando la app (lo decide macOS por tu lista de idiomas)
    static var code: String { Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "es" }
    static var isSpanish: Bool { code == "es" }
    /// Para pedirle al asistente de IA que conteste en el idioma de la app
    static var name: String { isSpanish ? "español" : "inglés" }
}
