import Foundation
import Testing

/// The app's name is written DELOS in every text and language, never "Delos" (owner, 2026-12-18; DELOS-android
/// `StringResourcesTest` rejects it the same way, 605c9cf83).
@Suite struct AppNameTests {
    @Test func noTextWritesTheNameAsDelos() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DelosUI/Resources/Localizable.xcstrings")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: Any])
        var found: [String] = []
        for (key, entry) in strings {
            let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            for (language, value) in localizations {
                if let text = ((value as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String,
                   text.range(of: "Delos", options: .literal) != nil {
                    found.append("\(language) \(key)")
                }
            }
        }
        #expect(found.isEmpty, "\(found.sorted())")
    }
}
