import Foundation

/// App text in the user's language, from Localizable.xcstrings. For text kept
/// as a String; SwiftUI literals such as Text("…") look themselves up.
func L(_ text: String.LocalizationValue) -> String {
    String(localized: text, bundle: Localized.bundle)
}

/// The same for printf-style text, with the user's decimal separator.
func LF(_ format: String.LocalizationValue, _ arguments: CVarArg...) -> String {
    String(format: L(format), locale: .current, arguments: arguments)
}

/// One or many, as whole sentences, since languages build plurals differently.
func plural(_ n: Int, _ one: String.LocalizationValue, _ other: String.LocalizationValue) -> String {
    L(n == 1 ? one : other)
}

enum Localized {
    /// The app, the widget extension or the test bundle: whichever compiled this.
    static let bundle = Bundle(for: Token.self)
    private final class Token {}
}

extension String {
    /// Sentence case to mid-sentence: "In range" to "in range". German keeps
    /// its capitals (nouns), and CV stays CV.
    var lowercasedStart: String {
        if Localized.bundle.preferredLocalizations.first == "de" { return self }
        return prefix(1).lowercased(with: .current) + dropFirst()
    }
}
