import Foundation

/// App texts: Spanish is the code's base language and each text is looked up by its own content.
/// If macOS is in English (or any language other than Spanish), `en.lproj/Localizable.strings` is used.
/// If a translation is missing, the Spanish text is shown instead of breaking anything.
///
/// Changing data ("%@") is written as "%@" in the key and passed separately: L("Activo: %@", name)
func L(_ key: String, _ args: Any...) -> String {
    let text = NSLocalizedString(key, comment: "")
    guard !args.isEmpty else { return text }
    return String(format: text, arguments: args.map { String(describing: $0) as NSString })
}

enum Lang {
    /// "es" or "en": the language the app is using (macOS decides it from your language list)
    static var code: String { Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "es" }
    static var isSpanish: Bool { code == "es" }
    /// To ask the AI assistant to answer in the app's language
    static var name: String { isSpanish ? "español" : "inglés" }
}
