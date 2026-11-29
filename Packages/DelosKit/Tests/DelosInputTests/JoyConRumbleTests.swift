import Testing
@testable import DelosInput

/// JoyConRumbleTest.java of DELOS for Android.
@Suite struct JoyConRumbleTests {
    @Test func eachHalfGetsTheStrongerMotor() {
        #expect(JoyConRumble.stronger(0x8000, 0x1000) == 0x8000)
        #expect(JoyConRumble.stronger(0, 0x6000) == 0x6000)
        // Full strength is 0xFFFF, read unsigned
        #expect(JoyConRumble.stronger(0xFFFF, 0x7FFF) == 0xFFFF)
        #expect(JoyConRumble.stronger(0x4000, 0xC000) == 0xC000)
    }

    @Test func silenceStaysSilent() {
        #expect(JoyConRumble.stronger(0, 0) == 0)
    }

    @Test func onlyTheJoyConHalvesAreNamed() {
        #expect(JoyConRumble.half(productCategory: "Joy-Con (L)", vendorName: nil) == .left)
        #expect(JoyConRumble.half(productCategory: "Nintendo Switch Joy-Con (R)", vendorName: nil) == .right)
        #expect(JoyConRumble.half(productCategory: "Nintendo Switch Joy-Con (L/R)", vendorName: "Joy-Con (L/R)") == .pair)
        #expect(JoyConRumble.half(productCategory: "HID", vendorName: "Joy-Con (R)") == .right)
        #expect(JoyConRumble.half(productCategory: "Switch Pro Controller", vendorName: "Pro Controller") == nil)
        #expect(JoyConRumble.half(productCategory: "DualSense", vendorName: "DualSense Wireless Controller") == nil)
    }

    @Test func aPairIsBothHalvesOrTheCombinedPad() {
        #expect(JoyConRumble.isPair([.left, .right]))
        #expect(JoyConRumble.isPair([.pair]))
        #expect(JoyConRumble.isPair([nil, .right, .left]))
        #expect(!JoyConRumble.isPair([.left]))
        #expect(!JoyConRumble.isPair([.left, .left, nil]))
        #expect(!JoyConRumble.isPair([nil]))
    }
}
