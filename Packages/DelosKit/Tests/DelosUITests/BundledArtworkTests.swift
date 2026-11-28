import Testing
@testable import DelosUI

@MainActor @Suite struct HostUtilityArtworkTests {
    @Test func fixedIdentifiersOverrideNames() {
        let cases: [(String, BundledArtwork.Kind)] = [
            ("8cb5c136-da67-4f99-b4a1-f9cd35005cf4", .remoteInput),
            ("8902cb19-674a-403d-a587-41b092e900ba", .virtualDisplay),
            ("eaac6159-089a-46a9-9e24-6436885f6610", .desktop),
            ("e16cbe1b-295d-4632-9a76-ec4180c857d3", .terminate),
            ("9a1c5a25-58fe-40e0-b9aa-7d3f00000001", .resume),
            ("9a1c5a25-58fe-40e0-b9aa-7d3f00000002", .disconnect),
            ("9a1c5a25-58fe-40e0-b9aa-7d3f00000003", .disconnect),
            ("9a1c5a25-58fe-40e0-b9aa-7d3f00000004", .terminate),
            ("9a1c5a25-58fe-40e0-b9aa-7d3f00000005", .remoteMonitor),
            ("9a1c5a25-58fe-40e0-b9aa-7d3f00000006", .remoteInput),
        ]
        for (uuid, expected) in cases {
            #expect(BundledArtwork.kind(uuid: uuid.uppercased(), title: "A game") == expected)
        }
        #expect(BundledArtwork.kind(uuid: "9a1c5a25-58fe-40e0-b9aa-7d3f00000007", title: "A game") == nil)
    }

    @Test func exactNamesNeverMatchGamesBySubstring() {
        #expect(BundledArtwork.kind(uuid: nil, title: "  Virtual Display  ") == .virtualDisplay)
        #expect(BundledArtwork.kind(uuid: nil, title: "Playnite (Fullscreen)") == .playnite)
        #expect(BundledArtwork.kind(uuid: nil, title: "Xbox Game") == .xbox)
        #expect(BundledArtwork.kind(uuid: nil, title: "Desktop Dungeons") == nil)
        #expect(BundledArtwork.kind(uuid: nil, title: "Resume Adventure") == nil)
        for kind in BundledArtwork.Kind.allCases {
            #expect(BundledArtwork.url(kind, .cover) != nil)
            #expect(BundledArtwork.url(kind, .hero) != nil)
            #expect(BundledArtwork.url(kind, .wide) != nil)
            #expect(BundledArtwork.url(kind, .logo) == nil)
        }
    }
}
