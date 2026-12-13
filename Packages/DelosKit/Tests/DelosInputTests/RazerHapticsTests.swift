import Testing
@testable import DelosInput

/// DELOS for Android's RazerHapticsTest.kt, ported 1:1: the frames the Razer Kishi's haptics interface gets.
struct RazerHapticsTests {
    private static func bytes(_ values: Int...) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: RazerHaptics.reportSize)
        for (i, value) in values.enumerated() { out[i] = UInt8(value) }
        return out
    }

    // rumblebridge frames.stream_frame(128, 128, 30, 10, 35), the frame that vibrated the XL on the Mac and the Odin
    private let on = bytes(0x02, 0x13, 0x00, 0x01, 0x0e, 0x3d, 0x7c, 0x53, 0xe2, 0x9f, 0x14, 0xf8, 0xa2, 0xfa, 0x37, 0xd1, 0xbe, 0x8d, 0xf4, 0x60)
    private let off = bytes(0x02, 0x13, 0x00, 0x01, 0x0e, 0x3d, 0x01, 0x18, 0x08, 0xc0, 0x46, 0x02, 0x32, 0x00, 0xa0, 0x05, 0x00, 0x28, 0x01, 0x40)

    @Test func mediumRumbleMatchesTheFrameThatVibratedTheXl() {
        #expect(RazerHaptics.report(left: 128, right: 128) == on)
    }

    @Test func silentFrameMatchesTheStopFrameThatWasTested() {
        #expect(RazerHaptics.silentReport() == off)
    }

    @Test func oneMotorShakesBothChannels() {
        // Only the heavy motor: both channels at full strength, the heavy frequency on both
        #expect(RazerHaptics.report(left: 255, right: 0)
            == Self.bytes(0x02, 0x13, 0x00, 0x01, 0x0e, 0x3d, 0xfc, 0x57, 0xe2, 0xbf, 0x15, 0xf8, 0xa3, 0xf8, 0xaf, 0xc5, 0x7e, 0x2b, 0xf1, 0x40))
        // Only the light motor: both channels at full strength, the light frequency on both
        #expect(RazerHaptics.report(left: 0, right: 255)
            == Self.bytes(0x02, 0x13, 0x00, 0x01, 0x0e, 0x3d, 0xfd, 0x1f, 0xe8, 0xff, 0x47, 0xfa, 0x33, 0xfa, 0x3f, 0xd1, 0xfe, 0x8f, 0xf4, 0x60))
    }

    @Test func everyReportIsAFullFrameReportAndNothingElse() {
        for left in stride(from: 0, through: 255, by: 17) {
            for right in stride(from: 0, through: 255, by: 17) {
                let report = RazerHaptics.report(left: left, right: right)
                #expect(report.count == 64)
                #expect(report[0] == 0x02)
                #expect(report[1] == 0x13)
                #expect(report[4] == 0x0e)
                // 117 bits after the 5-byte header: the frame ends in byte 19, the rest stays zero
                #expect(report[20...].allSatisfy { $0 == 0 })
            }
        }
    }

    @Test func hostStrengthMapsToSixBitAmplitude() {
        #expect(RazerHaptics.amplitude(0) == 0)
        #expect(RazerHaptics.amplitude(0xFFFF) == 255)
        #expect(RazerHaptics.amplitude(128 * 257) == 128)
        #expect(RazerHaptics.frameAmplitude(255) == 63)
        #expect(RazerHaptics.frameAmplitude(128) == 31)
        // Below one step of the pad's 6-bit amplitude nothing would play: it counts as silence
        #expect(!RazerHaptics.audible(left: 4, right: 4))
        #expect(RazerHaptics.audible(left: 5, right: 0))
    }

    @Test func kishiIdsAndHapticsInterfaces() {
        #expect(RazerHaptics.isKishi(vendorID: 0x1532, productID: 0x0724))
        #expect(RazerHaptics.isKishi(vendorID: 0x1532, productID: 0x0728))
        #expect(RazerHaptics.isKishi(vendorID: 0x1532, productID: 0x0729))
        #expect(!RazerHaptics.isKishi(vendorID: 0x1532, productID: 0x0a00))
        #expect(!RazerHaptics.isKishi(vendorID: 0x054c, productID: 0x0729))
        #expect(RazerHaptics.hapticsInterface(productID: 0x0724) == 4)
        #expect(RazerHaptics.hapticsInterface(productID: 0x0729) == 4)
        #expect(RazerHaptics.hapticsInterface(productID: 0x0728) == 2)
    }

    /// Which controllers the Mac and the iPad route to the Kishi's haptics (GameController names them, without USB ids).
    @Test func aKishiWithHapticsIsKnownByItsName() {
        #expect(RazerHaptics.isKishi(productCategory: "Razer Kishi V3 Pro XL", vendorName: nil))
        #expect(RazerHaptics.isKishi(productCategory: "Controller", vendorName: "Razer Kishi V3 Pro"))
        // Other Kishis are not the pads whose haptics DELOS drives: no driver notice, no frames
        #expect(!RazerHaptics.isKishi(productCategory: "Razer Kishi V2", vendorName: "Razer Kishi V2"))
        #expect(!RazerHaptics.isKishi(productCategory: "Controller", vendorName: "Razer Kishi V3"))
        #expect(!RazerHaptics.isKishi(productCategory: "DualSense Wireless Controller", vendorName: "DualSense"))
        #expect(!RazerHaptics.isKishi(productCategory: "Xbox One", vendorName: "Razer Wolverine V2"))
    }

    @Test func echoIsInputReportOneWithTheFrameCommand() {
        var echo = on
        echo[0] = 0x01
        #expect(RazerHaptics.isEcho(echo, length: 64))
        #expect(!RazerHaptics.isEcho(on, length: 64))
        #expect(!RazerHaptics.isEcho(echo, length: 4))
    }

    @Test func everyClickFrameIsOneTheDriverAcceptsTheSameOnBothGrips() throws {
        for kind in RazerClickKind.allCases {
            for sensa in [true, false] {
                let frames = RazerHaptics.clickFrames(kind, sensa: sensa)
                #expect(!frames.isEmpty, "\(kind)")
                for frame in frames {
                    let channels = try #require(SensaAnalyserTests.decode(frame), "\(kind) sensa \(sensa)")
                    #expect(channels[0] == channels[1], "\(kind) sensa \(sensa)")
                }
            }
            // A V3 Pro's click lasts as long as the XL's
            #expect(RazerHaptics.clickFrames(kind, sensa: false).count == RazerHaptics.clickKeyframes(kind).count, "\(kind)")
        }
    }

    @Test func theClicksDifferInLengthPitchAndEnvelope() {
        func keys(_ kind: RazerClickKind) -> [RazerPair] { RazerHaptics.clickKeyframes(kind).flatMap { $0.flatMap { $0 } } }
        func sounding(_ kind: RazerClickKind) -> [RazerPair] { keys(kind).filter { $0.amplitude > 0 } }
        let frames = Dictionary(uniqueKeysWithValues: RazerClickKind.allCases.map { ($0, RazerHaptics.clickKeyframes($0).count) })
        // A tick and a buzz take one frame, a click and a swipe two, a soft click three
        #expect(frames == [.tick: 1, .buzz: 1, .firm: 2, .swipe: 2, .soft: 3])
        // A tick: only the first two keyframes, at full strength, higher than any click, buzz or soft click
        let tick = RazerHaptics.clickKeyframes(.tick)[0]
        #expect(tick.allSatisfy { $0.count == 2 && $0.allSatisfy { $0.amplitude == RazerHaptics.maxFrameAmplitude } })
        let tickLowest = sounding(.tick).map(\.frequency).min()!
        for kind in [RazerClickKind.firm, .buzz, .soft] {
            #expect(sounding(kind).allSatisfy { $0.frequency < tickLowest }, "\(kind)")
        }
        // A buzz is full through the whole frame
        #expect(keys(.buzz).allSatisfy { $0.amplitude == RazerHaptics.maxFrameAmplitude })
        // A click's body is lower than its attack and rings on into the second frame
        let firm = RazerHaptics.clickKeyframes(.firm)
        #expect(firm[0][1][0].frequency < firm[0][0][0].frequency && firm[1][0][0].amplitude == RazerHaptics.maxFrameAmplitude)
        // A soft click is the lowest and gentlest, swelling up and back down
        let soft = keys(.soft).map(\.amplitude)
        #expect(sounding(.soft).allSatisfy { $0.frequency < firm[0][1][0].frequency && $0.amplitude < 50 })
        let peak = soft.firstIndex(of: soft.max()!)!
        #expect(peak > 0 && peak < soft.count - 1 && soft.first! < soft.max()! / 2 && soft.last! < soft.max()! / 2)
        // A swipe's pitch rises keyframe by keyframe across both frames
        let swipe = keys(.swipe)
        #expect(zip(swipe, swipe.dropFirst()).allSatisfy { $0.frequency < $1.frequency })
    }
}
