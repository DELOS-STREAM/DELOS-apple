import DelosCore
import Foundation
import Testing
@testable import DelosPlayStation

/// The routes and the session id wait that internet play shares with the LAN (PsRouteTest of DELOS for Android; its LAN route
/// test has no counterpart: ``PSSession`` runs the LAN path itself).
struct RouteTests {
    private let sessionPayload: [UInt8] = [0x4A] + Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8)

    private func ms(since start: UInt64) -> UInt64 { (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 }

    @Test func sessionIdArrivingDuringTheWaitIsReturned() {
        let w = PSSessionIDWait(internet: false)
        let payload = sessionPayload
        Thread.detachNewThread { Thread.sleep(forTimeInterval: 0.05); w.onMessage(type: PSControlSession.sessionID, payload: payload) }
        #expect(w.wait(ms: 5000, shortenOnLogin: true) == "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        // Already there: no wait
        #expect(w.wait(ms: 5000, shortenOnLogin: false) == "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    }

    @Test func noSessionIdTimesOut() {
        let w = PSSessionIDWait(internet: false)
        w.onMessage(type: PSControlSession.login, payload: [0])
        let t = DispatchTime.now().uptimeNanoseconds
        #expect(w.wait(ms: 150, shortenOnLogin: true) == nil)
        #expect(ms(since: t) >= 140)
    }

    @Test func aSuccessfulInternetLoginShortensOnlyTheFirstWait() {
        let w = PSSessionIDWait(internet: true, afterLoginMs: 100)
        w.onMessage(type: PSControlSession.login, payload: [0])
        var t = DispatchTime.now().uptimeNanoseconds
        #expect(w.wait(ms: 10_000, shortenOnLogin: true) == nil)
        #expect(ms(since: t) < 2000)
        t = DispatchTime.now().uptimeNanoseconds
        #expect(w.wait(ms: 200, shortenOnLogin: false) == nil)
        #expect(ms(since: t) >= 190)
    }

    @Test func aFailedLoginOrAnotherMessageDoesNotShorten() {
        let w = PSSessionIDWait(internet: true, afterLoginMs: 10)
        w.onMessage(type: PSControlSession.login, payload: [1])
        w.onMessage(type: PSControlSession.login, payload: [])
        w.onMessage(type: PSControlSession.heartbeatRequest, payload: [])
        let t = DispatchTime.now().uptimeNanoseconds
        #expect(w.wait(ms: 150, shortenOnLogin: true) == nil)
        #expect(ms(since: t) >= 140)
    }

    @Test func ownSessionIdIsSecondsThenBase64Of48Bytes() {
        let id = PSSessionIDWait.ownSessionID()
        // 48 bytes are 64 base64 characters, which may start with a digit too: the seconds are what comes before them
        let digits = id.dropLast(64)
        #expect(!digits.isEmpty && digits.allSatisfy(\.isASCIIDigit))
        #expect(Data(base64Encoded: String(id.suffix(64)))?.count == 48)
        #expect((24...78).contains(id.count))
        #expect(id != PSSessionIDWait.ownSessionID())
    }

    @Test func aConsoleFoundHereAlwaysTakesTheLanAlone() {
        #expect(PSRoutes.plan(found: true, storedOnLink: false, allowed: true, available: true) == [.found])
        #expect(PSRoutes.plan(found: true, storedOnLink: true, allowed: false, available: false) == [.found])
    }

    @Test func atHomeAMissedSearchTriesTheStoredAddressBeforePsn() {
        // The stored address is on this device's subnet: the LAN first, the internet only when it does not answer
        #expect(PSRoutes.plan(found: false, storedOnLink: true, allowed: true, available: true) == [.stored, .internet])
    }

    @Test func awayFromHomeInternetPlayIsTheOnlyRouteWhenItIsOn() {
        #expect(PSRoutes.plan(found: false, storedOnLink: false, allowed: true, available: true) == [.internet])
        // Off (no sign-in kept, a PS4): the stored address, as before internet play
        #expect(PSRoutes.plan(found: false, storedOnLink: false, allowed: true, available: false) == [.stored])
    }

    @Test func aLanSessionReconnectingNeverTakesTheInternet() {
        #expect(PSRoutes.plan(found: false, storedOnLink: false, allowed: false, available: true) == [.stored])
        #expect(PSRoutes.plan(found: false, storedOnLink: true, allowed: false, available: true) == [.stored])
    }

    @Test func theSubnetTestComparesOnlyThePrefixBits() {
        func a(_ s: String) -> [UInt8] { IPBytes.parse(s)! }
        #expect(IPBytes.sameSubnet(own: a("192.168.1.20"), prefix: 24, target: a("192.168.1.200")))
        #expect(!IPBytes.sameSubnet(own: a("192.168.1.20"), prefix: 24, target: a("192.168.2.20")))
        #expect(IPBytes.sameSubnet(own: a("10.1.2.3"), prefix: 8, target: a("10.200.0.1")))
        #expect(IPBytes.sameSubnet(own: a("172.16.0.1"), prefix: 12, target: a("172.31.255.254")))
        #expect(!IPBytes.sameSubnet(own: a("172.16.0.1"), prefix: 12, target: a("172.32.0.1")))
        // Another family or a prefix out of range never matches
        #expect(!IPBytes.sameSubnet(own: a("fe80::1"), prefix: 64, target: a("192.168.1.2")))
        #expect(!IPBytes.sameSubnet(own: a("192.168.1.20"), prefix: 0, target: a("192.168.1.20")))
        #expect(IPBytes.sameSubnet(own: a("2001:db8::1"), prefix: 64, target: a("2001:db8::abcd")))
    }
}
