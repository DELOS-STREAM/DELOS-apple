import Testing
@testable import DelosInput

@Suite struct WindowsBackGestureTests {
    @Test func tapBeforeThresholdRequestsGuide() {
        var gesture = WindowsBackGesture()
        #expect(gesture.press(at: 100) == true)
        #expect(gesture.press(at: 200) == false)
        #expect(gesture.timeout(at: 399) == .none)
        #expect(gesture.release(at: 399) == .guideTap)
        #expect(gesture.timeout(at: 400) == .none)
    }
    @Test func holdAtThresholdRequestsTaskViewExactlyOnce() {
        var gesture = WindowsBackGesture()
        #expect(gesture.press(at: 100) == true)
        #expect(gesture.timeout(at: 400) == .taskView)
        #expect(gesture.timeout(at: 500) == .none)
        #expect(gesture.release(at: 600) == .none)
    }
    @Test func delayedTimerAndCancellationAreSafe() {
        var gesture = WindowsBackGesture()
        #expect(gesture.press(at: 0) == true)
        #expect(gesture.release(at: 300) == .taskView)
        #expect(gesture.press(at: 500) == true)
        gesture.reset()
        #expect(gesture.timeout(at: 900) == .none)
        #expect(gesture.release(at: 900) == .none)
    }
}
