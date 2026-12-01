import Testing
@testable import DelosInput

/// The TV remote's keys in the hints (DELOS for Android `RemoteGlyphsTest`, `TvGlyphChoiceTest`).
@Suite struct RemoteGlyphsTests {
    @Test func eachPadButtonIsTheRemoteKeyThatStandsForIt() {
        let full = RemoteKeys(Set(RemoteKey.allCases))
        #expect(full.forRole(.south) == .ok && full.forRole(.east) == .back)
        #expect(full.forRole(.west) == .blue && full.forRole(.north) == .yellow)
        #expect(full.forRole(.menuLeft) == .red && full.forRole(.menuRight) == .green)
        #expect(full.forRole(.leftShoulder) == .channelDown && full.forRole(.rightShoulder) == .channelUp)
        // Without colour keys X is Menu and the right menu button Play/Pause
        let plain = RemoteKeys([.menu, .playPause])
        #expect(plain.forRole(.west) == .menu && plain.forRole(.menuRight) == .playPause && plain.forRole(.north) == nil)
    }

    @Test func theSiriRemoteHasSelectBackAndPlayPause() {
        let siri = RemoteKeys.siriRemote
        #expect(siri.keys == [.ok, .back, .playPause])
        #expect(GlyphRole.allCases.filter(siri.shows) == [.south, .east, .menuRight, .dpad])
    }

    @Test func aConnectedGamepadIsTheChoiceUntilTheRemoteIsPressed() {
        var choice = TvGlyphChoice()
        #expect(!choice.padChosen)
        choice.devicesChanged(pad: true)
        #expect(choice.padChosen)
        choice.remoteUsed()
        #expect(!choice.padChosen)
        // The same pad staying connected does not take it back; its press does
        choice.devicesChanged(pad: true)
        #expect(!choice.padChosen)
        choice.padUsed()
        #expect(choice.padChosen)
        // With no pad the remote is the choice again
        choice.devicesChanged(pad: false)
        #expect(!choice.padChosen)
    }
}
