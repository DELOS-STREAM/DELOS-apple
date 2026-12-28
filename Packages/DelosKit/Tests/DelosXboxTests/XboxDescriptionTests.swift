#if DELOS_XBOX
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The texts of the negotiation: offer, answer, candidates (XboxDescriptionTest of DELOS for Android).
    struct DescriptionTests {
        private let peer = XboxLocalPeer(usernameFragment: "ufrag", password: "password", fingerprint: "AA:BB", sessionID: "77")

        @Test func theOfferHasThreeSectionsWithTheBandwidthRightAfterTheConnectionLine() {
            let offer = XboxOffer.build(.browser, 20_000_000, peer)
            #expect(offer.hasSuffix("\r\n") && !offer.unicodeScalars.map(\.value).contains(0))
            let lines = offer.components(separatedBy: "\r\n").dropLast()
            #expect(!lines.contains(""))
            #expect(lines.filter { $0.hasPrefix("m=") } == ["m=audio 9 UDP/TLS/RTP/SAVPF 111", "m=video 9 UDP/TLS/RTP/SAVPF 127 125 106 107 102 103",
                                                            "m=application 9 UDP/DTLS/SCTP webrtc-datachannel"])
            #expect(lines[lines.firstIndex { $0.hasPrefix("m=video") }! + 2] == "b=AS:20000")
            #expect(lines.count { $0 == "a=setup:active" } == 3)
            // Main profile, then constrained baseline, then baseline, each in packetization mode 1 with every feedback kind
            #expect(lines.filter { $0.contains("profile-level-id=") }.map { String($0.suffix(6)) } == ["4d001f", "42e01f", "42001f"])
            for kind in ["goog-remb", "ccm fir", "nack", "nack pli"] { for payload in [127, 106, 102] { #expect(lines.contains("a=rtcp-fb:\(payload) \(kind)")) } }
            let sized = XboxOffer.build(.sized, 20_000_000, peer)
            #expect(sized.contains("max-fs=8160;max-mbps=489600") && !sized.contains("rtx"))
        }

        @Test func anAnswerIsReadWithAndWithoutSourcesAndRetransmission() {
            let answer = XboxDescription(FakeService.answerSdp())
            #expect(answer.problem() == nil)
            #expect(answer.usernameFragment == Secrets.itsFragment)
            #expect(answer.media[0].summary() == "audio: 111 opus/48000/2 · sendonly · no SSRC")
            #expect(answer.media[1].summary() == "video: 127 H264/90000 packetization-mode=1;profile-level-id=4d001f, 125 rtx/90000 apt=127 · sendonly")
            #expect(answer.media.map(\.mid) == ["0", "1", "2"])
            #expect(XboxDescription("m=video 0 X 1").media[0].summary() == "video: refused · sendrecv · no SSRC")
        }

        @Test func anUnusableAnswerSaysWhy() {
            let good = FakeService.answerSdp()
            func without(_ key: String) -> String { good.components(separatedBy: "\r\n").filter { !$0.contains(key) }.joined(separator: "\n") }
            func before(_ section: String) -> String { String(good[..<good.range(of: section)!.lowerBound]) }
            for (sdp, why) in [
                (FakeService.answerSdp(role: "active"), "wrong_dtls_role"), (FakeService.answerSdp(video: "m=video 0 UDP/TLS/RTP/SAVPF 127"), "video_refused"),
                (good.replacingOccurrences(of: "H264/90000", with: "VP8/90000"), "video_refused"), (without("ice-pwd"), "no_ice_credentials"),
                (without("fingerprint"), "no_fingerprint"), (before("m=application"), "no_data_channels"), (before("m=video"), "no_video"),
            ] { #expect(XboxDescription(sdp).problem() == why) }
        }

        @Test func teredoAddressesGiveTheAddressAndPortInside() {
            for (address, inner) in [
                // RFC 4380, 4: client 192.0.2.45, port 40000
                ("2001:0000:4136:E378:8000:63BF:3FFF:FDD2", "192.0.2.45 40000"), ("2001:0:4136:e378:8000:63bf:3fff:fdd2", "192.0.2.45 40000"),
                ("2001::ffff:ffff", "0.0.0.0 65535"), ("2001:0:0:0:0:dcd5:3f57:fe9b", "192.168.1.100 9002"),
                ("2001:db8::1", nil), ("2a00:1028::1", nil), ("192.0.2.45", nil), ("console.local", nil), ("2001:0:1", nil), ("2001:0::1::2", nil),
            ] { #expect(XboxAddress.teredo(address).map { "\($0.address) \($0.port)" } == inner, "\(address)") }
        }

        private func candidate(_ address: String, _ port: Int = 9002, _ transport: String = "UDP", _ tail: String = "") -> XboxCandidate {
            XboxCandidate("candidate:1 1 \(transport) 100 \(address) \(port) typ host\(tail)")
        }

        private func places(_ candidates: [XboxCandidate]) -> [String] { candidates.map { "\($0.address) \($0.port)" } }

        @Test func theConsolesCandidatesAreExpanded() {
            let remote = [candidate("2001:0:4136:e378:8000:63bf:3fff:fdd2"), candidate("192.168.1.9", 9, "TCP", " tcptype active"), candidate("192.168.1.9", 50500)]
            let inner = ["192.0.2.45 40000", "192.0.2.45 9002"]
            #expect(places(XboxCandidates.expand(remote, ipv6: false)) == inner + ["192.168.1.9 50500"])
            #expect(places(XboxCandidates.expand(remote, ipv6: true)) == ["2001:0:4136:e378:8000:63bf:3fff:fdd2 9002"] + inner + ["192.168.1.9 50500"])
            // The port inside is 9002 itself: one candidate, not two
            #expect(XboxCandidates.expand([candidate("2001:0:0:0:0:dcd5:3f57:fe9b")], ipv6: false).count == 1)
            #expect(XboxCandidates.expand(remote, ipv6: true).allSatisfy { $0.valid && $0.transport == "udp" })
        }

        @Test func candidateListsAreReadWithNumbersOrTextsAndTheirEnd() throws {
            func one(_ index: String) -> String { #"{"candidate":"a=candidate:1 1 UDP 100 192.168.1.9 50500 typ host ","sdpMid":"","sdpMLineIndex":\#(index)}"# }
            let open = try #require(XboxCandidates.read("[\(one("1")),\(one("\"1\""))]"))
            #expect(open.candidates.map(\.mid) == ["1", "1"])
            #expect(!open.complete)
            let done = try #require(XboxCandidates.read(#"[{"candidate":"nonsense"},{"candidate":"a=end-of-candidates"}]"#))
            #expect(done.complete && done.candidates.isEmpty)
            #expect(XboxCandidates.read("{}") == nil)
        }

        @Test func ourCandidatesAreJsonTextsInsideJson() throws {
            let body = XboxCandidates.body([candidate("192.168.1.2")], "uf")
            #expect(body.text("messageType") == "iceCandidate")
            let entries = try #require(body["candidate"]?.list).map { parseObject($0.string!)! }
            #expect(entries[0].text("candidate") == "candidate:1 1 UDP 100 192.168.1.2 9002 typ host")
            #expect(entries[0].text("usernameFragment") == "uf")
            #expect(entries.last?.text("candidate") == "a=end-of-candidates")
        }

        @Test func theConfigurationsAddressesBecomeCandidates() {
            func found(_ o: JsonObject) -> [String] { places(XboxCandidates.fromConfiguration(o)) }
            #expect(found(["ipV4Address": "192.168.1.9", "ipV4Port": 50500, "ipV6Address": "fd00::1", "ipV6Port": 50501])
                == ["192.168.1.9 50500", "192.168.1.9 9002", "fd00::1 50501"])
            #expect(found(["ipV4Address": "not an address", "ipV4Port": 5]) == [])
            #expect(found(["ipV4Address": "192.0.2.1"]) == ["192.0.2.1 9002"])
            #expect(found(["ipV4Address": "192.0.2.1", "ipV4Port": 0, "ipV6Address": "2a00::1", "ipV6Port": 70_000]) == ["192.0.2.1 9002"])
            #expect(found(["ipV6Address": "console.local", "ipV6Port": 5]) == [])
            #expect(found([:]) == [])
        }

        @Test func addressesAreNamedByTheirReachAndNeverShown() {
            for (kind, addresses) in [
                "IPv4 local network": ["10.1.2.3", "192.168.0.1", "172.16.0.1", "172.31.255.1"],
                "IPv4 internet": ["172.15.0.1", "172.32.0.1", "192.0.2.1", "169.1.1.1", "100.63.0.1", "100.128.0.1", "11.0.0.1"],
                "IPv4 link-local": ["169.254.3.4"], "IPv4 loopback": ["127.0.0.1"], "IPv4 carrier network": ["100.64.0.1", "100.127.9.9"],
                "IPv6 Teredo": ["2001:0:4136:e378:8000:63bf:3fff:fdd2"], "IPv6 link-local": ["fe80::1%en0", "FEBF::1"], "IPv6 local network": ["fd00::1", "fc12::"],
                "IPv6 internet": ["2a00:1028::1", "::ffff:192.0.2.1"],
                "name": ["a1b2.local", "1.2.3", "1.2.3.256", "1.2.3.1000", "1..2.3", "1:2:3", "12345::1", "::1::", "1:2:3:4:5:6:7:8:9", "1:2:3:4:5:6:7::8:9", "g::1",
                         "1.2.3.4::1", ""],
            ] {
                for address in addresses {
                    #expect(XboxAddress.kind(address) == kind, "\(address)")
                    if !address.isEmpty { #expect(candidate(address).kind == "host \(kind)", "\(address)") }
                }
            }
            #expect(XboxCandidate("candidate:1 1 tcp 1 127.0.0.1 9 typ srflx").kind == "srflx TCP IPv4 loopback")
            for (address, reaches) in ["2a00:1028::1": true, "fd00::1": true, "fe80::1": false, "::": false, "::1": true, "192.0.2.1": false] {
                #expect(XboxAddress.routedIPv6(address) == reaches, "\(address)")
            }
            #expect(XboxAddress.groups("::ffff:192.0.2.1") == [0, 0, 0, 0, 0, 0xFFFF, 0xC000, 0x0201])
        }

        @Test func aCandidateNeedsEveryPart() throws {
            let whole = "candidate:1 1 UDP 100 192.0.2.1 9002 typ host"
            #expect(XboxCandidate(whole).valid)
            for broken in ["", "candidate:1", "1 1 UDP 100 192.0.2.1 9002 typ host", "candidate:1 1 UDP 100", "candidate:1 1 UDP 100 192.0.2.1",
                           "candidate:1 1 UDP 100 192.0.2.1 0 typ host", "candidate:1 1 UDP 100 192.0.2.1 70000 typ host", "candidate:1 1 UDP 100 192.0.2.1 x typ host",
                           "candidate:1 1 UDP 100 192.0.2.1 9002 typ", "candidate:1 1 UDP 100 192.0.2.1 9002 raddr host"] {
                #expect(!XboxCandidate(broken).valid, "\(broken)")
            }
            #expect(XboxCandidate(whole.replacingOccurrences(of: "100", with: "many")).priority == 0)
            // A text, no candidate, a number, a list, no section
            let inner: JsonObject = ["candidate": .text("a=\(whole)"), "sdpMid": "0"]
            let list: Json = [.text(inner.description), ["sdpMid": "0"], 5, [1], ["candidate": .text(whole)]]
            let read = try #require(XboxCandidates.read(list.description))
            #expect(read.candidates.map(\.mid) == ["0", "0"])
            #expect(!read.complete)
        }

        @Test func theCloudsPlaceholderIsKnownByItsPriorityAndAddress() {
            for (text, placeholder) in [("candidate:1 1 UDP 100 13.104.0.1 9002 typ host", true), ("candidate:1 1 UDP 1000 13.107.9.1 9002 typ host", true),
                                        ("candidate:1 1 UDP 1001 13.104.0.1 9002 typ host", false), ("candidate:1 1 UDP 100 13.108.0.1 9002 typ host", false),
                                        ("candidate:1 1 UDP 100 2a00::1 9002 typ host", false)] {
                #expect(XboxCandidate(text).placeholder == placeholder, "\(text)")
            }
        }

        @Test func thePlayBodyAndTheDeviceInfoDeclareTheSameSystem() throws {
            for identity in [XboxIdentity.windows, .android] {
                let settings = try #require(XboxSession.playBody(.console("id"), identity, "cs-CZ", 60).child("settings"))
                #expect(settings.text("osName") == identity.os)
                #expect(parseObject(identity.deviceInfo)?.child("dev")?.child("os")?.text("name") == identity.os)
                #expect(!settings.flag("useIceConnection"))
            }
            #expect(XboxExchange.offerBody("v=0").child("configuration")?.child("chatConfiguration") != nil)
        }

        @Test func anExchangeWithoutATextIsNotThereYet() {
            for (body, response) in [("{}", nil), (#"{"exchangeResponse":" "}"#, nil), (#"{"exchangeResponse":"x"}"#, "x"), ("<", nil)] {
                #expect(XboxExchange.response(body) == response)
            }
            #expect(XboxExchange.channelVersions(["control": 3, "input": ["version": 8], "message": ["maxVersion": 1]]) == "control 3, input 8, message 1, chat ?")
        }
    }
}
#endif
