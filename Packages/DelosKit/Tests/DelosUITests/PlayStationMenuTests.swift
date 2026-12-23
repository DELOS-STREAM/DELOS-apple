import Testing
@testable import DelosUI

struct PlayStationMenuTests {
    @Test func consoleTilesExcludeComputerActions() {
        let capabilities = StreamMenuCapabilities(systemKeyboard: true, brightness: true, touchscreen: true)
        #expect(capabilities.tiles(for: .playStation) == [.resume, .overlay, .brightness, .upscaler, .frameGeneration, .touch, .more, .disconnect, .quit])
        #expect(capabilities.tiles(for: .pc) == capabilities.tiles && capabilities.tiles.contains(.touch))
        #expect(!StreamMenuCapabilities(systemKeyboard: false, brightness: false).tiles.contains(.touch), "only a touchscreen has the touch controls")
    }
    @Test func brightnessRequiresDisplaySupport() {
        let capabilities = StreamMenuCapabilities(systemKeyboard: false, brightness: false)
        #expect(!capabilities.tiles(for: .playStation).contains(.brightness))
    }
}
