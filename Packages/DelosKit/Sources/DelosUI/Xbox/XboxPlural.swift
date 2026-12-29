#if DELOS_XBOX
import Foundation

/// A plural of the XBOX part's texts (``XboxTexts``) for `count`, with its `arguments`: the form of the app's language.
func XP(_ name: String, _ count: Int, _ arguments: any CVarArg...) -> String {
    let form = XboxPlural.form(count, Bundle.module.preferredLocalizations.first ?? "en")
    guard let text = XboxTexts.text("\(name)#\(form)") ?? XboxTexts.text("\(name)#other") else { return name }
    return String(format: text, locale: .current, arguments: arguments)
}

/// The plural categories of whole numbers in DELOS's ten languages (CLDR). The String Catalog picks them by itself; these texts are not in it.
enum XboxPlural {
    static func form(_ count: Int, _ language: String) -> String {
        let ten = count % 10, hundred = count % 100
        switch language {
        case "en", "de", "es": return count == 1 ? "one" : "other"
        case "fr", "pt-BR": return count < 2 ? "one" : "other"
        case "cs": return count == 1 ? "one" : (2...4).contains(count) ? "few" : "other"
        case "uk":
            if ten == 1, hundred != 11 { return "one" }
            return (2...4).contains(ten) && !(12...14).contains(hundred) ? "few" : "many"
        default: return "other"
        }
    }
}
#endif
