import Synchronization
import Testing
@testable import DelosMedia

/// A fake engine: a flag the system can clear, and a count of the starts.
private final class FakeEngine: Sendable {
    let running = Mutex(false)
    let starts = Mutex(0)
    let startFails = Mutex(false)
    let activationFails = Mutex(false)
    let activations = Mutex(0)

    func restarter() -> AudioRestarter {
        AudioRestarter(isRunning: { self.running.withLock { $0 } }, activate: {
            self.activations.withLock { $0 += 1 }
            return !self.activationFails.withLock { $0 }
        }, restart: {
            self.starts.withLock { $0 += 1 }
            if self.startFails.withLock({ $0 }) { return false }
            self.running.withLock { $0 = true }
            return true
        })
    }
    func systemStops() { running.withLock { $0 = false } }
}

@Suite struct AudioRestarterTests {
    @Test(arguments: [AudioRestarter.Event.configurationChange, .routeChange])
    func aStoppedEngineIsStartedAfterAChange(event: AudioRestarter.Event) {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        engine.systemStops()

        #expect(restarter.handle(event))
        #expect(engine.running.withLock { $0 })
    }

    @Test func aRunningEngineIsLeftAlone() {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        engine.running.withLock { $0 = true }

        #expect(!restarter.handle(.routeChange))
        #expect(engine.starts.withLock { $0 } == 0)
        #expect(engine.activations.withLock { $0 } == 0)
    }

    @Test(arguments: [AudioRestarter.Event.start, .configurationChange, .routeChange, .appBecameActive, .retry,
                      .interruptionEnded(shouldResume: true), .interruptionEnded(shouldResume: false)])
    func afterStopNothingStartsTheEngine(event: AudioRestarter.Event) {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        restarter.setWanted(false)

        #expect(!restarter.handle(event))
        #expect(engine.starts.withLock { $0 } == 0)
        #expect(engine.activations.withLock { $0 } == 0)
    }

    @Test(arguments: [true, false])
    func theEngineWaitsForTheEndOfACallAndThenStarts(shouldResume: Bool) {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        engine.running.withLock { $0 = true }

        restarter.handle(.interruptionBegan)
        engine.systemStops()
        // Route changes during the call do not try to start it
        #expect(!restarter.handle(.routeChange))
        #expect(!restarter.handle(.configurationChange))
        #expect(engine.starts.withLock { $0 } == 0)

        #expect(restarter.handle(.interruptionEnded(shouldResume: shouldResume)))
        #expect(engine.running.withLock { $0 })
    }

    @Test func aFailedStartIsTriedAgainByTheNextEvent() {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        engine.startFails.withLock { $0 = true }

        #expect(!restarter.handle(.configurationChange))
        engine.startFails.withLock { $0 = false }
        #expect(restarter.handle(.routeChange))
        #expect(engine.starts.withLock { $0 } == 2)
    }

    @Test func returningToTheAppRecoversAnInterruptionWithoutAnEnd() {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        restarter.handle(.interruptionBegan)
        engine.systemStops()

        #expect(restarter.handle(.appBecameActive))
        engine.systemStops()
        #expect(restarter.handle(.routeChange))
        #expect(engine.starts.withLock { $0 } == 2)
    }

    @Test func aProbeRecoversAnInterruptionWithoutAnEndOrAppTransition() {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        restarter.handle(.interruptionBegan)

        #expect(restarter.handle(.retry))
        engine.systemStops()
        #expect(restarter.handle(.configurationChange))
    }

    @Test func aCallRefusingActivationNeverStartsTheEngine() {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        restarter.handle(.interruptionBegan)
        engine.activationFails.withLock { $0 = true }

        #expect(!restarter.handle(.appBecameActive))
        #expect(!restarter.handle(.retry))
        #expect(!restarter.handle(.interruptionEnded(shouldResume: true)))
        #expect(engine.starts.withLock { $0 } == 0)
        #expect(engine.activations.withLock { $0 } == 3)

        engine.activationFails.withLock { $0 = false }
        #expect(restarter.handle(.retry))
        #expect(engine.starts.withLock { $0 } == 1)
    }

    @Test func theProbeLeavesTheSoundToAnInterruption() {
        // Another app's interruption does not refuse activation like a call; the probe must still not take the sound back
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        restarter.handle(.interruptionBegan)

        #expect(!restarter.handle(.probe(samples: 0, callbacks: 0)))
        #expect(!restarter.handle(.probe(samples: 0, callbacks: 0)))
        #expect(engine.activations.withLock { $0 } == 0 && engine.starts.withLock { $0 } == 0)
        #expect(restarter.handle(.interruptionEnded(shouldResume: true)))
    }

    @Test func aProbeRecoversAnEngineStoppedWithoutANotification() {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        #expect(restarter.handle(.start))
        engine.systemStops()

        #expect(restarter.handle(.retry))
        #expect(!restarter.handle(.retry))
        #expect(engine.starts.withLock { $0 } == 2)
    }

    @Test func aFailedStartIsRetriedWithoutAnotherSystemNotification() {
        let engine = FakeEngine()
        let restarter = engine.restarter()
        restarter.setWanted(true)
        engine.startFails.withLock { $0 = true }

        #expect(!restarter.handle(.start))
        engine.startFails.withLock { $0 = false }
        #expect(restarter.handle(.retry))
        #expect(engine.starts.withLock { $0 } == 2)
    }

    @Test func stalledCallbacksRebuildEvenWhenTheEngineReportsRunning() {
        let rebuilds = Mutex(0)
        let starts = Mutex(0)
        let restarter = AudioRestarter(isRunning: { true }, activate: { true }, restart: {
            starts.withLock { $0 += 1 }
            return true
        }, rebuild: {
            rebuilds.withLock { $0 += 1 }
            return true
        })
        restarter.setWanted(true)
        #expect(!restarter.handle(.probe(samples: 480, callbacks: 10)))
        #expect(restarter.handle(.probe(samples: 960, callbacks: 10)))
        #expect(rebuilds.withLock { $0 } == 1)
        #expect(starts.withLock { $0 } == 0)
        #expect(!restarter.handle(.probe(samples: 960, callbacks: 10)))
        #expect(!restarter.handle(.probe(samples: 1440, callbacks: 11)))
    }

    @Test func mediaServicesResetRebuildsInsteadOfStartingTheOldEngine() {
        let rebuilds = Mutex(0)
        let starts = Mutex(0)
        let activationAllowed = Mutex(false)
        let restarter = AudioRestarter(isRunning: { true }, activate: {
            activationAllowed.withLock { $0 }
        }, restart: {
            starts.withLock { $0 += 1 }
            return true
        }, rebuild: {
            rebuilds.withLock { $0 += 1 }
            return true
        })
        restarter.setWanted(true)
        #expect(!restarter.handle(.mediaServicesReset))
        #expect(rebuilds.withLock { $0 } == 0)
        activationAllowed.withLock { $0 = true }
        #expect(restarter.handle(.retry))
        #expect(rebuilds.withLock { $0 } == 1)
        #expect(starts.withLock { $0 } == 0)
        restarter.setWanted(false)
        #expect(!restarter.handle(.mediaServicesReset))
        #expect(!restarter.handle(.probe(samples: 480, callbacks: 0)))
        #expect(rebuilds.withLock { $0 } == 1)
    }

    @Test func failedRebuildIsRetriedEvenIfTheOldEngineReportedRunning() {
        let attempts = Mutex(0)
        let restarter = AudioRestarter(isRunning: { true }, activate: { true }, restart: { false }, rebuild: {
            attempts.withLock { $0 += 1; return $0 > 1 }
        })
        restarter.setWanted(true)
        #expect(!restarter.handle(.mediaServicesReset))
        #expect(restarter.handle(.retry))
        #expect(attempts.withLock { $0 } == 2)
    }
}
