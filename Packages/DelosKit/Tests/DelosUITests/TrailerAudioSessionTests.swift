#if os(iOS)
import AVFoundation
import Foundation
import Testing
@testable import DelosUI

@MainActor @Suite(.serialized) struct TrailerAudioSessionTests {
    @Test(arguments: [false, true]) func previousAudioCategoryReturnsWhenPlaybackEnds(naturalEnd: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        let original = (session.category, session.mode, session.categoryOptions)
        defer { try? session.setCategory(original.0, mode: original.1, options: original.2) }
        try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        let video = OverviewVideo()
        let playback = OverviewNativePlayback(url: URL(fileURLWithPath: "/nonexistent-trailer.mp4"), video: video)
        playback.setPlaying(true)
        #expect(session.category == .playback)
        if naturalEnd {
            let item = try #require(playback.player.currentItem)
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: item)
        } else {
            playback.invalidate()
        }
        #expect(session.category == .ambient)
        #expect(session.mode == .default)
        #expect(session.categoryOptions == [.mixWithOthers])
        playback.invalidate()
    }
}
#endif
