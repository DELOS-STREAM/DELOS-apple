import Darwin
import Foundation
import Testing
@testable import DelosPlayStation

struct ControlProtocolTests {
    @Test(arguments: [UInt64(0x80108b10), 0x80108b15, 0x80108b11, 0x80108bff])
    func sessionRefusalKeepsApplicationReason(reason: UInt64) throws {
        let response = try #require(try PSHTTPResponse.parse(Data(
            "HTTP/1.1 403 Forbidden\r\nRP-Application-Reason: \(String(reason, radix: 16))\r\n\r\n".utf8)))
        let error = PSControlError.refused("session", status: response.status, reason: response.reason)
        guard case let .controlRefused(status, actualReason, detail) = PSSession.controlFailure(error) else {
            Issue.record("Lost structured console refusal")
            return
        }
        #expect(status == 403)
        #expect(actualReason == reason)
        #expect(detail == String(describing: error))
        guard case .noSession = PSSession.controlFailure(PSControlError.timedOut) else {
            Issue.record("Non-refusal must keep the generic path")
            return
        }
    }

    private func vector(_ name: String) -> [String: Any] { CryptVectorTests.vectors[name] as! [String: Any] }
    private func hex(_ value: [String: Any], _ key: String) -> [UInt8] { Hex.bytes(value[key] as! String) }
    private func sessionCrypt(_ target: PSTarget = .ps5v1) -> RPCrypt {
        .session(target: target, nonce: Array(0..<16), morning: Array(0x40..<0x50))
    }

    @Test(arguments: [("regist_ps4_9", PSTarget.ps4v9), ("regist_ps4_10", .ps4v10), ("regist_ps5_1", .ps5v1)])
    func registrationVectors(name: String, target: PSTarget) {
        let v = vector(name)
        let request = PSRegistrationRequest(target: target, accountID: Hex.bytes("0102030405060708"),
                                            pin: UInt32(v["pin"] as! Int), ambassador: hex(v, "ambassador"))
        #expect(request.key0Off == v["key0_off"] as! Int)
        #expect(request.key1Off == v["key1_off"] as! Int)
        #expect(request.crypt.bright == hex(v, "bright"))
        #expect(request.aeropause() == hex(v, "aeropause"))
        #expect(request.crypt.iv(0) == hex(v, "iv_counter0"))
        // The pre-10 vector intentionally uses the new inner header; Android checks its crypt, not innerHeader(), there.
        #expect(request.crypt.encrypt(0, hex(v, "inner_plaintext")) == hex(v, "inner_ciphertext"))
        if !target.isPre10 { #expect(Array(request.innerHeader().utf8) == hex(v, "inner_plaintext")) }
        else { #expect(request.innerHeader() == "Client-Type: Windows\r\nNp-AccountId: AQIDBAUGBwg=\r\n") }
        let body = request.payload()
        #expect(body.count == 0x1e0 + request.innerHeader().utf8.count)
        #expect(Array(body.dropFirst(0x1e0)) == request.crypt.encrypt(0, Array(request.innerHeader().utf8)))
        if target.isPre10 { #expect(Array(body[0x11c..<0x12c]) == request.aeropause()) }
        else {
            #expect(Array(body[0xc7..<0xcf]) == Array(request.aeropause()[8..<16]))
            #expect(Array(body[0x191..<0x199]) == Array(request.aeropause()[0..<8]))
        }
        let raw = request.bytes()
        let headerLength = raw.count - body.count
        let head = String(decoding: raw.prefix(headerLength), as: UTF8.self)
        #expect(head.hasPrefix("POST \(target.registPath) HTTP/1.1\r\n HTTP/1.1\r\nHOST: 10.0.2.15\r\n"))
        #expect(head.contains("Content-Length: \(body.count)\r\n"))
        #expect(head.contains("RP-Version: \(target.rpVersion)\r\n"))
        #expect(Array(raw.suffix(body.count)) == body)
    }

    @Test(arguments: PSTarget.allCases)
    func registrationResponses(target: PSTarget) {
        let request = PSRegistrationRequest(target: target, accountID: [UInt8](repeating: 0, count: 8), pin: 12345678,
                                            ambassador: Array(0xa0..<0xb0))
        let prefix = target.isPS5 ? "PS5" : "PS4"
        let text = "\(prefix)-RegistKey: 316132623363346400\r\nRP-Key: 404142434445464748494a4b4c4d4e4f\r\n" +
            "\(prefix)-Mac: 001122334455\r\n\(prefix)-Nickname: Console\r\nRP-KeyType: 2\r\n"
        let console = request.parseBody(request.crypt.encrypt(0, Array(text.utf8)))
        #expect(console?.target == target)
        #expect(console?.registKey == Array("1a2b3c4d\0".utf8))
        #expect(console?.morning == Array(0x40..<0x50))
        #expect(console?.mac == Hex.bytes("001122334455"))
        #expect(console?.nickname == "Console")
        #expect(console?.keyType == 2)
        for invalid in ["", text.replacingOccurrences(of: "404142434445464748494a4b4c4d4e4f", with: "00"),
                        text.replacingOccurrences(of: "001122334455", with: "00xx22334455"),
                        text.replacingOccurrences(of: "316132623363346400", with: "1")] {
            #expect(request.parseBody(request.crypt.encrypt(0, Array(invalid.utf8))) == nil)
        }
        if target == .ps4v8 {
            #expect(!String(decoding: request.bytes(), as: UTF8.self).contains("RP-Version:"))
        }
        let longKey = String(repeating: "41", count: 20)
        let longText = text.replacingOccurrences(of: "316132623363346400", with: longKey)
        #expect(request.parseBody(request.crypt.encrypt(0, Array(longText.utf8)))?.registKey == [UInt8](repeating: 0x41, count: 16))
        #expect(PSRegistrationError.of(0x80108b02) == .invalidPSNID)
        #expect(PSRegistrationError.of(7) == .unknown)
    }

    @Test func controlHeaderVectors() {
        let v = vector("ctrl_headers_ps5")
        let result = PSControlSession.ctrlHeaders(crypt: sessionCrypt(), registKey: Array((v["regist_key_ascii"] as! String).utf8),
                                                 did: hex(v, "did"), codec: .hevc)
        let headers = Dictionary(uniqueKeysWithValues: result.values)
        for (header, key) in [("RP-Auth", "rp_auth"), ("RP-Did", "rp_did"), ("RP-OSType", "rp_ostype"),
                              ("RP-StartBitrate", "rp_startbitrate"), ("RP-StreamingType", "rp_streamingtype_hevc")] {
            #expect(headers[header] == v[key] as? String)
        }
        #expect(result.values.map(\.0) == ["RP-Auth", "RP-Did", "RP-OSType", "RP-StartBitrate", "RP-StreamingType"])
        #expect(result.nextCounter == 5)
        #expect(PSControlSession.newDID(random: Array(0xc0..<0xd0)) == hex(v, "did"))
        #expect(PSControlSession.newDID().count == 32)
        #expect(PSControlSession.randomBytes(0).isEmpty)
        #expect(PSControlSession.registKey16([1, 2]) == [1, 2] + [UInt8](repeating: 0, count: 14))
        #expect(PSControlSession.registKey16(Array(0..<20)) == Array(0..<16))
        #expect(PSControlSession.registKeyHeader(Array("1a2b\0ignored".utf8)) == "31613262")
    }

    @Test(arguments: PSTarget.allCases)
    func controlRequestLayouts(target: PSTarget) throws {
        let console = PSRegisteredConsole(target: target, registKey: Array("1a2b\0".utf8), morning: Array(0x40..<0x50), mac: [])
        let initial = PSControlSession.initialRequest(host: "console.example", port: 9295, console: console)
        let path = target.isPre10 ? "/sce/rp/session" : target.sessionPrefix + "init"
        #expect(initial.hasPrefix("GET \(path) HTTP/1.1\r\nHost: console.example:9295\r\n"))
        #expect(initial.contains("RP-Registkey: 31613262\r\nRp-Version: \(target.rpVersion)\r\n\r\n"))
        let headers = PSControlSession.ctrlHeaders(crypt: sessionCrypt(target), registKey: console.registKey,
                                                  did: PSControlSession.newDID(random: [UInt8](repeating: 0, count: 16)), codec: .hevcHDR)
        #expect(headers.nextCounter == (target.isPS5 ? 5 : target.isPre10 ? 3 : 4))
        let control = try PSControlSession.controlRequest(host: "console.example", port: 9295, target: target, headers: headers.values)
        let ctrlPath = target.isPre10 ? "/sce/rp/session/ctrl" : target.sessionPrefix + "ctrl"
        #expect(control.hasPrefix("GET \(ctrlPath) HTTP/1.1\r\n"))
        #expect(control.contains("Connection: keep-alive\r\n"))
        #expect(control.contains("RP-PadProcNo: 3\r\n") == target.isPS5)
        #expect(control.contains("RP-StreamingType:") == target.isPS5)
        #expect(control.contains("RP-StartBitrate:") == !target.isPre10)
        #expect(control.hasSuffix("\r\n\r\n"))
    }

    /// A ctrl request without one of its required values, or with a value twice, fails with an error instead of
    /// stopping the app.
    @Test func controlRequestWithoutARequiredHeaderFailsCleanly() throws {
        let headers = PSControlSession.ctrlHeaders(crypt: sessionCrypt(), registKey: Array("1a2b\0".utf8),
                                                  did: PSControlSession.newDID(random: [UInt8](repeating: 0, count: 16)), codec: .h264)
        for name in ["RP-Auth", "RP-Did", "RP-OSType"] {
            let missing = headers.values.filter { $0.0 != name }
            #expect(throws: PSControlError.invalidRequest("missing \(name)")) {
                try PSControlSession.controlRequest(host: "console.example", port: 9295, target: .ps5v1, headers: missing)
            }
        }
        #expect(throws: PSControlError.invalidRequest("RP-Did twice")) {
            try PSControlSession.controlRequest(host: "console.example", port: 9295, target: .ps5v1,
                                                headers: headers.values + [("RP-Did", "again")])
        }
    }

    @Test(arguments: PSCodec.allCases)
    func launchSpec(codec: PSCodec) throws {
        let crypt = sessionCrypt()
        #expect(crypt.encrypt(0, [UInt8](repeating: 0, count: 48)) == hex(vector("launchspec_keystream_ps5"), "keystream"))
        let request = PSStreamRequest(width: 1280, height: 720, fps: 30, bitrateKbps: 12000, codec: codec,
                                      mtuIn: 1400, mtuOut: 1390, rttMs: 5, dontFragment: true)
        let json = PSControlSession.launchSpecJSON(target: .ps5v1, request: request, handshakeKey: Array(0..<16))
        let encoded = try #require(Data(base64Encoded: PSControlSession.launchSpecEncrypted(crypt: crypt, json: json)))
        let ks = crypt.encrypt(0, [UInt8](repeating: 0, count: encoded.count))
        #expect(zip(encoded, ks).map { $0 ^ $1 } == Array(json.utf8) + [0])
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(object["videoCodec"] as? String == codec.launchName)
        #expect(object["dynamicRange"] as? String == (codec.hdr ? "HDR" : "SDR"))
        #expect(object["handshakeKey"] as? String == Data(0..<16).base64EncodedString())
        let resolutions = try #require(object["streamResolutions"] as? [[String: Any]])
        #expect(resolutions.first?["maxFps"] as? Int == 30)
        let resolution = try #require(resolutions.first?["resolution"] as? [String: Int])
        #expect(resolution == ["width": 1280, "height": 720])
        let network = try #require(object["network"] as? [String: Any])
        #expect(network["bwKbpsSent"] as? Int == 12000)
        #expect(network["mtu"] as? Int == 1400)
        #expect(network["rtt"] as? Int == 5)
        #expect(json.contains("\"audioChannels\":\"5.1\""))
        #expect(json.contains("\"adaptiveStreamMode\": \"resize\""))
        let ps4 = PSControlSession.launchSpecJSON(target: .ps4v10, request: request, handshakeKey: [])
        #expect(!ps4.contains("videoCodec") && !ps4.contains("dynamicRange") && !ps4.contains("adaptiveStreamMode"))
        #expect(PSStreamRequest() == PSStreamRequest(width: 1920, height: 1080, fps: 60, bitrateKbps: 50000, codec: .hevc))
        #expect(codec.streamingType == codec.rawValue)
        #expect(request.hdr == codec.hdr)
    }

    @Test func bigMessageAndControlFrames() throws {
        let key = [UInt8](repeating: 0x42, count: 16)
        let ecdh = PSECDH(privateKey: hex(vector("ecdh"), "client_private"))
        for target in PSTarget.allCases {
            let big = try PSProtoMessage(PSControlSession.big(target: target, sessionKey: "session", launchSpec: "launch", ecdh: ecdh, handshakeKey: key))
            #expect(big.uint(1) == PSMsg.big)
            let body = try #require(try big.message(2))
            #expect(body.uint(1) == UInt64(target.takionVersion))
            #expect(body.string(2) == "session")
            #expect(body.string(3) == "launch")
            #expect(body.bytes(4) == [0, 0, 0, 0])
            #expect(body.bytes(5) == ecdh.publicKey)
            #expect(body.bytes(6) == ecdh.signature(handshakeKey: key))
        }
        let frame = PSControlSession.frame(type: 0x0910, payload: [1, 2, 3])
        #expect(frame == [0, 0, 0, 3, 9, 16, 0, 0, 1, 2, 3])
        let header = try PSControlSession.frameHeader(Array(frame.prefix(8)))
        #expect(header.type == 0x0910 && header.length == 3)
        #expect(PSControlSession.frame(type: 0x01fe, payload: []) == [0, 0, 0, 0, 1, 254, 0, 0])
        #expect(throws: PSControlError.self) { try PSControlSession.frameHeader([0]) }
        #expect(throws: PSControlError.self) { try PSControlSession.frameHeader([128, 0, 0, 0, 0, 0, 0, 0]) }
        #expect(PSControlSession.sessionID(payload: Array("\u{1}session\0\0".utf8)) == "session")
        #expect(PSControlSession.sessionID(payload: []).isEmpty)
    }

    @Test func httpParsing() throws {
        let bytes = Data("HTTP/1.1 200 OK\r\nRP-Nonce: AQID\r\nRP-Application-Reason: 0x80108b02\r\nContent-Length: 3\r\n\r\n".utf8) + Data([0, 255, 1])
        let response = try #require(try PSHTTPResponse.parse(bytes))
        #expect(response.status == 200)
        #expect(response.header("rp-NONCE") == "AQID")
        #expect(response.reason == 0x80108b02)
        #expect(response.rest == Data([0, 255, 1]))
        #expect(try PSHTTPResponse.parse(Data(bytes.prefix(15))) == nil)
        #expect(try PSHTTPResponse.parse(Data("HTTP/1.0 403 Denied\r\nRP-Application-Reason: 80108b10\r\n\r\n".utf8))?.reason == 0x80108b10)
        #expect(throws: PSControlError.self) { try PSHTTPResponse.parse(Data("not HTTP\r\n\r\n".utf8)) }
        #expect(throws: PSControlError.self) { try PSHTTPResponse.parse(Data(repeating: 65, count: 16385)) }
        #expect(PSHTTPResponse.latin1([0xe9]) == "é")
        #expect(PSHTTPResponse.fields([" x : y:z ", "invalid", "x: last"]) == ["x": "last"])
    }

    @Test func accountIDVector() throws {
        let v = vector("account_id")
        let bytes = try PSAccountID.fromUserID(v["user_id"] as! String)
        #expect(bytes == hex(v, "account_id_bytes"))
        #expect(PSAccountID.toBase64(bytes) == v["account_id_base64"] as! String)
        #expect(PSAccountID.fromBase64(" \n" + (v["account_id_base64"] as! String) + " \n") == bytes)
        #expect(try PSAccountID.fromUserID("18446744073709551615") == [UInt8](repeating: 255, count: 8))
        #expect(try PSAccountID.fromUserID("0") == [UInt8](repeating: 0, count: 8))
        #expect(throws: PSControlError.self) { try PSAccountID.fromUserID("18446744073709551616") }
        #expect(throws: PSControlError.self) { try PSAccountID.fromUserID("-1") }
        #expect(PSAccountID.fromBase64("not base64") == nil)
        #expect(PSAccountID.fromBase64("AQID") == nil)
    }

    @Test func oauthRequestsAndResponses() throws {
        let authorize = PSAccount.authorizeURL()
        let components = try #require(URLComponents(url: authorize, resolvingAgainstBaseURL: false))
        let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(components.host == "auth.api.sonyentertainmentnetwork.com")
        #expect(components.path == "/2.0/oauth/authorize")
        #expect(values["client_id"] == "ba495a24-818c-472b-b12d-ff231c1b5745")
        #expect(values["redirect_uri"] == PSAccount.redirect)
        #expect(values["prompt"] == "always")
        #expect(values["scope"]?.hasPrefix("psn:clientapp referenceDataService:") == true)
        #expect(values.count == 12)
        #expect(authorize.absoluteString.contains("scope=psn%3Aclientapp%20referenceDataService%3A"))
        #expect(PSAccount.codeFrom(url: PSAccount.redirect + "?other=1&code=a%2Bb+c%2F#ignored") == "a+b c/")
        #expect(PSAccount.codeFrom(url: "https://example.com/?code=abc") == nil)
        #expect(PSAccount.codeFrom(url: PSAccount.redirect + "?code=") == nil)
        let token = PSAccount.tokenRequest(code: "a+b /é")
        #expect(token.httpMethod == "POST")
        #expect(token.url?.path == "/2.0/oauth/token")
        #expect(token.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        let authorization = try #require(token.value(forHTTPHeaderField: "Authorization"))
        let basic = try #require(Data(base64Encoded: String(authorization.dropFirst(6))))
        #expect(String(decoding: basic, as: UTF8.self) == "ba495a24-818c-472b-b12d-ff231c1b5745:mvaiZkRsAsI1IBkY")
        let form = String(decoding: try #require(token.httpBody), as: UTF8.self)
        #expect(form.hasPrefix("grant_type=authorization_code&code=a%2Bb%20%2F%C3%A9&scope="))
        let user = PSAccount.userRequest(token: "a/b+c")
        #expect(user.httpMethod == "GET")
        #expect(user.url?.absoluteString.hasSuffix("/token/a%2Fb%2Bc") == true)
        #expect(user.value(forHTTPHeaderField: "Authorization") == authorization)
        #expect(try PSAccount.accessToken(from: Data("{\"access_token\":\"test\"}".utf8)) == "test")
        #expect(try PSAccount.accountID(from: Data("{\"user_id\":\"1234567890123456789\"}".utf8)) == hex(vector("account_id"), "account_id_bytes"))
        #expect(try PSAccount.accountID(from: Data("{\"user_id\":1234567890123456789}".utf8)) == hex(vector("account_id"), "account_id_bytes"))
        #expect(throws: PSControlError.self) { try PSAccount.accessToken(from: Data("{}".utf8)) }
        #expect(throws: PSControlError.self) { try PSAccount.accountID(from: Data("{}".utf8)) }
    }

    @Test func discoveryVectorsAndDatagrams() throws {
        let v = vector("wakeup_credential")
        let key = Array((v["regist_key_ascii"] as! String).utf8)
        #expect(try PSDiscovery.credential(key) == v["user_credential_decimal"] as! String)
        #expect(try PSDiscovery.credential(Array("ffffffffignored\0".utf8)) == "4294967295")
        #expect(try PSDiscovery.credential(Array("1a\0ffffffff".utf8)) == "26")
        #expect(throws: PSDiscoveryError.self) { try PSDiscovery.credential([]) }
        for ps5 in [true, false] {
            let version = ps5 ? "00030010" : "00020020"
            #expect(PSDiscovery.searchMessage(ps5: ps5) == Array("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:\(version)\n\0".utf8))
            #expect(try PSDiscovery.wakeMessage(ps5: ps5, registKey: key) == Array(("WAKEUP * HTTP/1.1\nclient-type:vr\nauth-type:R\nmodel:w\napp-type:r\nuser-credential:439041101\n" +
                "device-discovery-protocol-version:\(version)\n\0").utf8))
        }
        #expect(PSDiscovery.socketError("send", EACCES) == .broadcastDenied)
        #expect(PSDiscovery.socketError("send", EPERM) == .broadcastDenied)
        #expect(PSDiscovery.socketError("bind", EADDRINUSE) == .socket(operation: "bind", code: EADDRINUSE))
    }

    /// The same canned PS5 answer as Android's PsStreamPartsTest (host id changed there); no network access.
    @Test func discoveryAnswerOfARealPS5() throws {
        let text = "HTTP/1.1 200 Ok\nhost-id:001122334455\nhost-type:PS5\nhost-name:PS5-113\nhost-request-port:997\n" +
            "device-discovery-protocol-version:00030010\nsystem-version:14230000\n\0"
        let host = try #require(PSDiscovery.parse(address: "console.example", data: Array(text.utf8)))
        #expect(host.ps5 && host.awake && !host.standby)
        #expect(host.hostID == "001122334455")
        #expect(host.name == "PS5-113")
        #expect(host.target == .ps5v1)
        #expect(host.requestPort == 997)
        #expect(host.systemVersion == "14230000")
        #expect(host.protocolVersion == PSDiscovery.ps5Protocol)
        #expect(host.address == "console.example")
    }

    @Test func discoveryParsingVariants() throws {
        let text = "HTTP/1.1 620 Server Standby\r\nHOST-TYPE:PS4\r\nHOST-NAME:PS4\r\nsystem-version:8050001\r\nhost-request-port:invalid\r\nrunning-app-name:Game\r\n\0\0"
        let host = try #require(PSDiscovery.parse(address: "console.example", data: Array(text.utf8)))
        #expect(!host.ps5 && host.standby && !host.awake)
        #expect(host.target == .ps4v10)
        #expect(host.requestPort == 9295)
        #expect(host.runningApp == "Game")
        #expect(PSDiscovery.parse(address: "console.example", data: Array("HTTP/1.1 200 OK\nhost-type:pS5\n".utf8))?.ps5 == true)
        #expect(PSDiscovery.parse(address: "console.example", data: Array("HTTP/1.1 200 OK\n".utf8), length: 4) == nil)
        #expect(PSDiscovery.parse(address: "console.example", data: [], length: -1) == nil)
        for invalid in ["", "SRCH * HTTP/1.1\n", "HTTP/1.0 200 OK\n", "HTTP/1.1 abc OK\n"] {
            #expect(PSDiscovery.parse(address: "console.example", data: Array(invalid.utf8)) == nil)
        }
    }
}

/// iOS refuses the discovery broadcast without the multicast entitlement: the search goes to every address of the device's
/// own network instead.
@Suite struct LocalNetworkSweepTests {
    @Test func aHomeNetworkIsSweptWithoutItsOwnAndSpecialAddresses() {
        let address: UInt32 = 0xC0A8_0117 // 192.168.1.23
        let hosts = PSDiscovery.hosts(address: address, mask: 0xFFFF_FF00)
        #expect(hosts.count == 253)
        #expect(hosts.first.map(PSDiscovery.text) == "192.168.1.1" && hosts.last.map(PSDiscovery.text) == "192.168.1.254")
        #expect(!hosts.contains(address))
    }

    @Test func largeOrDegenerateNetworksAreNotSwept() {
        #expect(PSDiscovery.hosts(address: 0x0A00_0005, mask: 0xFF00_0000).isEmpty) // 10.0.0.0/8 would flood the network
        #expect(PSDiscovery.hosts(address: 0xC0A8_0117, mask: 0xFFFF_FFFF).isEmpty)
        #expect(PSDiscovery.hosts(address: 0xC0A8_0117, mask: 0xFFFF_00FF).isEmpty) // not a contiguous mask
        #expect(PSDiscovery.hosts(address: 0xAC10_0402, mask: 0xFFFF_FC00).count == 1021) // /22: the largest swept
    }
}

/// A PS5 talks on ctrl beyond the session id (its login result first): only a login PIN request ends the session.
@Suite struct ControlMessageTests {
    @Test func otherConsoleMessagesKeepTheSession() {
        #expect(PSSession.controlAction(0x0033) == .sessionID)
        #expect(PSSession.controlAction(0x0004) == .loginPIN)
        for type: UInt16 in [0x0005, 0x0013, 0x0020, 0x0050, 0x0910, 0xBEEF] {
            #expect(PSSession.controlAction(type) == .ignore)
        }
    }
}
