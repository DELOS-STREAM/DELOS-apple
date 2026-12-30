import Synchronization
import Testing
@testable import DelosCore

/// The notice that the PC does not allow an input of this device (InputPermissionTest.java): which permission, which input, once, and
/// never for a host that does not say.
@Suite struct InputPermissionTests {
    private static let all = 0x071F_1F00
    /// What Apollo gives a device paired after the first one: list and view, no input.
    private static let newDevice = 0x0300_0000

    private final class Told: Sendable {
        private let list = Mutex<[HostInput]>([])
        var inputs: [HostInput] { list.withLock { $0 } }
        func tell(_ input: HostInput) { list.withLock { $0.append(input) } }
    }

    private func watch() -> (InputPermissionWatch, Told) {
        let told = Told()
        return (InputPermissionWatch { told.tell($0) }, told)
    }

    private func useEverything(_ watch: InputPermissionWatch) { HostInput.allCases.forEach(watch.used) }

    @Test(arguments: [(0x100, HostInput.controller), (0x200, .touch), (0x400, .pen), (0x800, .mouse), (0x1000, .keyboard)])
    func eachMissingBitIsToldForItsInputAlone(bit: Int, input: HostInput) {
        let (watch, told) = watch()
        watch.streamStarted(permission: Self.all & ~bit)
        useEverything(watch)
        #expect(told.inputs == [input])
    }

    @Test func anInputIsToldOnceAStreamAndOnlyWhenItIsUsed() {
        let (watch, told) = watch()
        watch.streamStarted(permission: Self.newDevice)
        #expect(told.inputs.isEmpty)
        for _ in 0..<3 { watch.used(.controller) }
        #expect(told.inputs == [.controller])
        watch.used(.mouse)
        watch.used(.controller)
        #expect(told.inputs == [.controller, .mouse])
    }

    @Test func allAllowedUnknownAndNotYetStreamingAreSilent() {
        let (watch, told) = watch()
        useEverything(watch)
        watch.streamStarted(permission: -1)
        useEverything(watch)
        watch.streamStarted(permission: Self.all)
        useEverything(watch)
        #expect(told.inputs.isEmpty)
    }

    @Test func aDeviceWithoutAnyPermissionIsToldForEveryInput() {
        let (watch, told) = watch()
        watch.streamStarted(permission: 0)
        useEverything(watch)
        #expect(told.inputs == HostInput.allCases)
    }

    @Test func severalThreadsTellAnInputOnce() async {
        let (watch, told) = watch()
        watch.streamStarted(permission: 0)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { for _ in 0..<1000 { watch.used(.controller) } } }
        }
        #expect(told.inputs == [.controller])
    }

    /// Every way a session sends an input counts as that input. Without a connection the core refuses each, which changes nothing here.
    @Test func everyWayToSendAnInputCountsAsThatInput() async {
        typealias Send = (StreamSession) throws(InputError) -> Void
        let sends: [(HostInput?, Send)] = [
            // Neither what is sent without the player doing anything nor what ends an input counts
            (nil, { session throws(InputError) in try session.sendController(number: 0, activeGamepadMask: 1, state: ControllerState()) }),
            (nil, { session throws(InputError) in
                try session.sendControllerArrival(number: 0, activeGamepadMask: 1, type: .xbox, supportedButtons: [], capabilities: [])
            }),
            (nil, { session throws(InputError) in try session.sendKey(code: 0x41, pressed: false, modifiers: []) }),
            (nil, { session throws(InputError) in try session.sendMouseButton(.left, pressed: false) }),
            (nil, { session throws(InputError) in try session.sendTouch(.cancelAll, pointerID: 0, x: 0, y: 0, pressureOrDistance: 0) }),
            (.controller, { session throws(InputError) in try session.sendController(number: 0, activeGamepadMask: 1, state: ControllerState(buttons: .a)) }),
            (.controller, { session throws(InputError) in try session.sendController(number: 0, activeGamepadMask: 1, state: ControllerState(leftStickX: 0x4000)) }),
            (.mouse, { session throws(InputError) in try session.sendMouseMove(deltaX: 4, deltaY: 0) }),
            (.mouse, { session throws(InputError) in try session.sendMousePosition(x: 1, y: 1, referenceWidth: 10, referenceHeight: 10) }),
            (.mouse, { session throws(InputError) in try session.sendMouseMoveAsMousePosition(deltaX: 1, deltaY: 1, referenceWidth: 10, referenceHeight: 10) }),
            (.mouse, { session throws(InputError) in try session.sendMouseButton(.left, pressed: true) }),
            (.mouse, { session throws(InputError) in try session.sendScroll(clicks: 1) }),
            (.mouse, { session throws(InputError) in try session.sendHighResolutionScroll(amount: 120) }),
            (.mouse, { session throws(InputError) in try session.sendHorizontalScroll(clicks: 1) }),
            (.mouse, { session throws(InputError) in try session.sendHighResolutionHorizontalScroll(amount: 120) }),
            (.keyboard, { session throws(InputError) in try session.sendKey(code: 0x41, pressed: true, modifiers: []) }),
            (.keyboard, { session throws(InputError) in try session.sendText("a") }),
            (.touch, { session throws(InputError) in try session.sendTouch(.down, pointerID: 0, x: 0.5, y: 0.5, pressureOrDistance: 1) }),
            (.pen, { session throws(InputError) in
                try session.sendPen(.down, tool: .pen, buttons: [], x: 0.5, y: 0.5, pressureOrDistance: 1, contactAreaMajor: 0, contactAreaMinor: 0, rotation: nil, tilt: nil)
            }),
        ]
        for (index, (input, send)) in sends.enumerated() {
            let session = StreamSession()
            session.inputPermission(Self.newDevice)
            try? send(session)
            await session.stop()
            var events: [StreamEvent] = []
            for await event in session.events { events.append(event) }
            #expect(events == (input.map { [.inputDenied($0)] } ?? []), "send \(index)")
        }
    }
}
