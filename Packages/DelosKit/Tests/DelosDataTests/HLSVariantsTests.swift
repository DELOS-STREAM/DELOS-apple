import Foundation
import Testing
@testable import DelosData

/// Android desktop `HlsVariantsTest.kt`, plus the single-variant master playlist AVPlayer is given.
struct HLSVariantsTests {
    /// A Steam trailer's master playlist as Steam serves it (2026-12): four H.264 variants, the sound as a rendition of its own.
    private let steam = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Default",AUTOSELECT=YES,DEFAULT=YES,URI="hls_264_4_audio.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=5800000,CODECS="avc1.640029,mp4a.40.2",RESOLUTION=1920x1080,FRAME-RATE=30,AUDIO="audio"
        hls_264_0_video.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2600000,CODECS="avc1.640029,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="audio"
        hls_264_1_video.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1400000,CODECS="avc1.640029,mp4a.40.2",RESOLUTION=854x480,FRAME-RATE=30,AUDIO="audio"
        hls_264_2_video.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1000000,CODECS="avc1.640029,mp4a.40.2",RESOLUTION=640x360,FRAME-RATE=30,AUDIO="audio"
        hls_264_3_video.m3u8
        """
    private let base = URL(string: "https://video.akamai.steamstatic.com/store_trailers/1/2/abc/3/hls_264_master.m3u8?t=4")!
    private let dir = "https://video.akamai.steamstatic.com/store_trailers/1/2/abc/3/"

    @Test func aSteamTrailersLadderRunsFrom1080pDownTo360pEachVariantWithTheSoundRendition() {
        let ladder = HLSVariants.ladder(steam, base: base)
        #expect(ladder.map(\.video.absoluteString) == (0...3).map { "\(dir)hls_264_\($0)_video.m3u8" })
        #expect(ladder.allSatisfy { $0.audio?.absoluteString == "\(dir)hls_264_4_audio.m3u8" })
        #expect(ladder.map(\.height) == [1080, 720, 480, 360])
        #expect(ladder.first?.bandwidth == 5_800_000)
    }

    @Test func theBestVariantLeadsEvenWhenThePlaylistListsItLast() {
        let lowFirst = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360
            low/index.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
            https://cdn.example/high/index.m3u8
            """
        let ladder = HLSVariants.ladder(lowFirst, base: base)
        #expect(ladder.map(\.video.absoluteString) == ["https://cdn.example/high/index.m3u8", "\(dir)low/index.m3u8"])
        #expect(ladder.allSatisfy { $0.audio == nil })
    }

    @Test func theDefaultRenditionOfTheVariantsGroupWinsOverTheOthers() {
        let renditions = """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Commentary",URI="commentary.m3u8"
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Main",DEFAULT=YES,URI="main.m3u8"
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="b",NAME="Other",DEFAULT=YES,URI="other.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=1280x720,CODECS="avc1.640029,mp4a.40.2",AUDIO="a"
            v.m3u8
            """
        let ladder = HLSVariants.ladder(renditions, base: base)
        #expect(ladder.count == 1)
        #expect(ladder.first?.audio?.absoluteString == "\(dir)main.m3u8")
    }

    @Test func aMediaPlaylistIsNoMasterAndListsNoVariant() {
        let media = "#EXTM3U\n#EXT-X-TARGETDURATION:3\n#EXTINF:3\nchunk-1.m4s\n#EXT-X-ENDLIST"
        #expect(!HLSVariants.isMaster(media))
        #expect(HLSVariants.isMaster(steam))
        #expect(HLSVariants.ladder(media, base: base).isEmpty)
    }

    @Test func eachQualityIsAMasterPlaylistOfItsVariantAloneWithAbsoluteURIs() {
        let second = HLSVariants.ladder(steam, base: base)[1]
        #expect(second.master == """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Default",URI="\(dir)hls_264_4_audio.m3u8",DEFAULT=YES,AUTOSELECT=YES
            #EXT-X-STREAM-INF:BANDWIDTH=2600000,CODECS="avc1.640029,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="audio"
            \(dir)hls_264_1_video.m3u8

            """)
    }

    @Test func aTrailersQualitiesAreReadOnce() async throws {
        let fetches = Counter()
        let steam = steam
        let ladder = try await TrailerVariants.ladder(stream: base) { _ in await fetches.increment(); return steam }
        #expect(ladder.count == 4)
        #expect(ladder[0].video.absoluteString == "\(dir)hls_264_0_video.m3u8")
        #expect(ladder[3].video.absoluteString == "\(dir)hls_264_3_video.m3u8")
        #expect(await fetches.value == 1)
    }

    @Test func aProgressiveFileIsItsOnlyQualityAndNeedsNoPlaylist() async throws {
        let file = try #require(URL(string: "https://video.akamai.steamstatic.com/store_trailers/1/movie_max.mp4?t=4"))
        let ladder = try await TrailerVariants.ladder(stream: file) { _ in
            Issue.record("no playlist")
            return ""
        }
        #expect(ladder == [.alone(file)])
        #expect(ladder.first?.master == nil)
    }

    @Test func aMediaPlaylistIsPlayedAsItIs() async throws {
        let ladder = try await TrailerVariants.ladder(stream: base) { _ in "#EXTM3U\n#EXTINF:3\nchunk-1.m4s\n" }
        #expect(ladder == [.alone(base)])
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
