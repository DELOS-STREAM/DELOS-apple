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

    private static let tick = RazerHaptics.report(left: [RazerPair(amplitude: 63, frequency: 35), RazerPair(amplitude: 63, frequency: 35)],
                                                  right: [RazerPair(amplitude: 63, frequency: 35), RazerPair(amplitude: 63, frequency: 35)])

    @Test func aMoveTicksAndAConfirmationClicksFirmlyTheSameOnBothGrips() {
        // CueHaptics' move (50 ms) and confirmation (70 ms) at full strength: one frame each, both grips alike at ~131 Hz;
        // the tick fills the first two keyframes, the firm click adds a fading third and a ~59 Hz body as a second band
        #expect(RazerHaptics.clicks(timings: [0, 50], amplitudes: [0, 255], sensa: true)
            == [RazerClick(milliseconds: 0, report: Self.tick)])
        let click = RazerPair(amplitude: 63, frequency: 35)
        let body = RazerPair(amplitude: 63, frequency: 10)
        let firm = [[click, click, RazerPair(amplitude: 31, frequency: 35)], [body, body]]
        #expect(RazerHaptics.clicks(timings: [0, 70], amplitudes: [0, 255], sensa: true)
            == [RazerClick(milliseconds: 0, report: RazerHaptics.report(leftBands: firm, rightBands: firm))])
    }

    @Test func anErrorTicksTwiceAtTheStartOfEachPulse() {
        let clicks = RazerHaptics.clicks(timings: [0, 60, 80, 60], amplitudes: [0, 255, 0, 255], sensa: true)
        #expect(clicks == [RazerClick(milliseconds: 0, report: Self.tick), RazerClick(milliseconds: 140, report: Self.tick)])
    }

    @Test func aPulseTooWeakToMoveTheActuatorDoesNotClick() {
        #expect(RazerHaptics.clicks(timings: [0, 50], amplitudes: [0, 0], sensa: true).isEmpty)
        #expect(RazerHaptics.clicks(timings: [0, 50], amplitudes: [0, 2], sensa: false).isEmpty)
    }

    @Test func aKishiWithoutSensaGetsOneFrameOfRumbleOnBothGrips() {
        // The V3 Pro's actuators are not measured: the shortest pulse of the proven frame shape, the heavy frequency on both
        #expect(RazerHaptics.clicks(timings: [0, 70], amplitudes: [0, 255], sensa: false)
            == [RazerClick(milliseconds: 0, report: RazerHaptics.report(left: 255, right: 0))])
    }
}
