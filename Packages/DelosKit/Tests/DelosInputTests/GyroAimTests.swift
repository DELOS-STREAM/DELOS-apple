import DelosInput
import Testing

/// ConsoleAudioTest.gyroAimingKeepsNoiseOutAndStoresWhatTheMenuChanges of DELOS for Android, without the storing.
struct GyroAimTests {
    @Test func noiseIsKeptOutAndTheEndOfTheStickIsTheEnd() {
        var aim = GyroAim()
        #expect(!aim.on)
        aim.set(mode: "sometimes", horizontal: 100, vertical: 180)
        #expect(!aim.on, "there is no such mode")
        aim.set(mode: "always", horizontal: 100, vertical: 180)
        aim.pad(x: 100, y: -200, leftTrigger: 0)
        aim.turn(x: 0.5, y: 0.5, z: 0.5)
        #expect([aim.x, aim.y] == [100, -200])
        aim.turn(x: 0, y: 0, z: 90)
        #expect(aim.x == 32767)
        aim.turn(x: 0, y: 0, z: 10)
        let normal = aim.x
        aim.set(mode: "always", horizontal: 200, vertical: 180)
        aim.turn(x: 0, y: 0, z: 10)
        #expect(aim.x > normal)
    }

    @Test func theTriggerAimsPastAQuarter() {
        var aim = GyroAim()
        aim.set(mode: "aim", horizontal: 100, vertical: 100)
        aim.turn(x: -10, y: 0, z: 0)
        aim.pad(x: 0, y: 0, leftTrigger: 64)
        #expect(aim.on && !aim.aiming && aim.y == 0)
        aim.pad(x: 0, y: 0, leftTrigger: 65)
        #expect(aim.aiming && aim.y > 6000 && aim.x == 0)
    }
}
