import Foundation
import Testing
@testable import DelosUI

@MainActor
struct StreamVideoLogPreferenceTests {
    @Test func rendererRowWritesOverridesAndAutomaticRemovesTheKey() throws {
        let suite = "StreamVideoLogPreferenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(DebugRendererPreference.read(from: defaults) == .automatic)
        for (index, preference) in DebugRendererPreference.allCases.enumerated() {
            guard case .choice(_, let options, let selected) = preference.row.value else {
                Issue.record("Expected the renderer row to offer a choice")
                return
            }
            #expect(options.count == 3 && selected == index)
        }
        DebugRendererPreference.metal.store(in: defaults)
        #expect(defaults.string(forKey: "DelosRenderer") == "metal")
        DebugRendererPreference.layer.store(in: defaults)
        #expect(defaults.string(forKey: "DelosRenderer") == "layer")
        #expect(DebugRendererPreference.read(from: defaults) == .layer)
        DebugRendererPreference.automatic.store(in: defaults)
        #expect(defaults.object(forKey: "DelosRenderer") == nil)
    }
}
