import DelosCore
import Testing
@testable import DelosInput

/// `PadArrivalTest` of DELOS for Android: what a controller's arrival tells the PC.
@Suite struct PadArrivalTests {
    /// The PC's choice under Sunshine's automatic gamepad type: a PlayStation pad for a PlayStation type or announced motion,
    /// else Xbox 360.
    private func pcShowsPlayStation(_ type: ControllerType, motion: Bool) -> Bool {
        let reported = PadArrival.reportedType(type, motion: motion)
        return reported == .playStation || (reported != .xbox && motion)
    }

    private func arrival(
        _ pad: PadDescriptor, motionSensors: Bool = true, otherPads: Bool = false
    ) -> (type: ControllerType, motion: Bool) {
        let type = PadArrival.type(pad.family)
        let motion = PadArrival.ownMotion(type: type, motionSensors: motionSensors, otherPads: otherPads)
        return (PadArrival.reportedType(type, motion: motion), motion)
    }

    static let xbox = PadDescriptor(profile: .xbox, productCategory: "Xbox One", vendorName: "Xbox Wireless Controller")
    static let switchPro = PadDescriptor(profile: .other, productCategory: "Switch Pro Controller", vendorName: "Pro Controller")
    static let generic = PadDescriptor(profile: .other, productCategory: "HID", vendorName: "Backbone One")
    static let dualSense = PadDescriptor(profile: .dualSense, productCategory: "DualSense", vendorName: "DualSense Wireless Controller")
    static let dualShock = PadDescriptor(profile: .dualShock, productCategory: "DualShock 4", vendorName: "Wireless Controller")

    @Test func otherPadsStayTheirOwnTypeWithoutMotionByDefault() {
        #expect(arrival(Self.xbox) == (.xbox, false))
        #expect(arrival(Self.switchPro) == (.nintendo, false))
        #expect(arrival(Self.generic) == (.unknown, false))
        for pad in [Self.xbox, Self.switchPro, Self.generic] {
            let (type, motion) = arrival(pad)
            #expect(!pcShowsPlayStation(type, motion: motion), "\(pad)")
        }
    }

    @Test func anotherPadsGyroscopeIsTheirChoiceAndThenThePcSeesAPlayStationPad() {
        for pad in [Self.xbox, Self.switchPro, Self.generic] {
            let (type, motion) = arrival(pad, otherPads: true)
            #expect(motion && type == .unknown, "\(pad)")
            #expect(pcShowsPlayStation(type, motion: motion), "\(pad)")
        }
        // The gyroscope switch itself still turns every pad's motion off
        #expect(arrival(Self.xbox, motionSensors: false, otherPads: true) == (.xbox, false))
    }

    @Test func playStationPadsKeepTheirMotionByClassOrByName() {
        #expect(arrival(Self.dualSense) == (.playStation, true))
        #expect(arrival(Self.dualShock) == (.playStation, true))
        // A DualSense re-created without its class keeps only its name
        #expect(arrival(PadDescriptor(profile: .other, vendorName: "DualSense Wireless Controller")) == (.playStation, true))
        #expect(arrival(Self.dualSense, otherPads: true) == (.playStation, true))
        #expect(arrival(Self.dualSense, motionSensors: false) == (.playStation, false))
    }
}
