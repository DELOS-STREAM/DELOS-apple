import DelosData
import DelosPlayStation
import Foundation
import Testing
@testable import DelosUI

/// A diagnostic report never contains a paired console or the PSN account (ReportPrivacyTest of DELOS for Android, edbbdc4cc).
@Suite struct ScrubFactsPlayStationTests {
    @Test func aPairedConsoleAndThePSNAccountLeaveTheLog() throws {
        let mac: [UInt8] = [0xa1, 0xb2, 0xc3, 0xd4, 0xe5, 0xf6]
        let regist = Array("4f1d2c3b".utf8)
        let morning: [UInt8] = Array(0..<16)
        let record = PSConsoleRecord(id: "a1b2c3d4e5f6", name: "Living Room PS5", address: "192.168.0.77", mac: mac,
                                     targetRawValue: "1.0", nickname: "PS5-123")
        let console = PSRegisteredConsole(target: .ps5v1, registKey: regist, morning: morning, mac: mac)
        let account: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let context = ScrubFacts.playStation(consoles: [(record, console)], account: Data(account).base64EncodedString())
        let line = """
        PS: console Living Room PS5 (PS5-123) at 192.168.0.77 id a1b2c3d4e5f6 mac a1:b2:c3:d4:e5:f6 regist 4f1d2c3b \
        \(Data(regist).base64EncodedString()) morning \(Data(morning).base64EncodedString()) \
        account \(Data(account).base64EncodedString()) 0102030405060708 578437695752307201
        """
        let scrubbed = LogScrubber(context: context).scrub(line)
        for secret in ["Living Room PS5", "PS5-123", "192.168.0.77", "a1b2c3d4e5f6", "a1:b2:c3:d4:e5:f6", "4f1d2c3b",
                       Data(regist).base64EncodedString(), Data(morning).base64EncodedString(), Data(account).base64EncodedString(),
                       "0102030405060708", "578437695752307201"] {
            #expect(!scrubbed.contains(secret), "\(secret) in \(scrubbed)")
        }
    }
}
