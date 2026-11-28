import Foundation

/// The language used for animal names and Wikipedia summaries.
///
/// `Locale.current` follows the languages the app's *interface* is translated
/// into: in an app without a German translation it reports English even on a
/// German iPhone. Animal names exist in more languages than the interface, so
/// they follow the user's preferred languages directly instead.
enum ContentLanguage {
    /// Languages the bundled catalog has vernacular names for.
    static let catalogLanguages: Set<String> = ["en", "de", "fr", "es", "it", "nl", "pt"]

    /// The first of the user's preferred languages the catalog has names for, else English.
    static var preferred: String {
        for identifier in Locale.preferredLanguages {
            if let code = Locale(identifier: identifier).language.languageCode?.identifier,
               catalogLanguages.contains(code) {
                return code
            }
        }
        return "en"
    }
}
