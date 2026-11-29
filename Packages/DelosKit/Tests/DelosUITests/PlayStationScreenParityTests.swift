import Foundation
import Testing
@testable import DelosUI

@MainActor @Suite struct PlayStationScreenParityTests {
    @Test func resolutionsMatchTheConsoleChoices() {
        #expect(PlayStationSettingsHelp.resolutions == ["640x360", "1280x720", "1920x1080"])
    }

    @Test func consoleRowsNeverUsePCHelp() {
        for key in ["list_resolution", "list_fps", "video_format", "checkbox_enable_hdr"] {
            #expect(PlayStationSettingsHelp.key(for: key) == "ps_help_\(key)")
        }
        #expect(PlayStationSettingsHelp.key(for: "frame_pacing") == nil)
    }

    @Test func savedAccountIsFirstOnEveryPlatform() {
        let saved = Data(repeating: 1, count: 8).base64EncodedString()
        for webSignIn in [false, true] {
            #expect(PlayStationPairingFocus.account(saved: saved, webSignIn: webSignIn) == "ps-account-keep")
        }
        #expect(PlayStationPairingFocus.account(saved: nil, webSignIn: true) == "ps-sign-in")
        #expect(PlayStationPairingFocus.account(saved: "invalid", webSignIn: false) == "ps-account-manual")
    }

    @Test func emptyDiscoveryStartsOnSearchNotManualAddress() {
        #expect(PlayStationPairingFocus.find(address: nil) == "ps-search")
        #expect(PlayStationPairingFocus.find(address: "192.0.2.1") == "ps-found-192.0.2.1")
    }
}
