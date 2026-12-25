import DelosMedia
import Foundation
import Metal
import QuartzCore
import Synchronization
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Measures the interface while the interface test walks through it (docs/ARCHITECTURE.md, "The interface test"): a display link at
/// the interface's rate and the main run loop's turns tell what the app itself delivered, ``InterfaceTestGlass`` what was on the
/// screen, the kernel the CPU time and the memory. It exists only while a test runs.
@MainActor
final class InterfaceTestMeter: NSObject {
    /// Where a leg began: the totals so far.
    private struct Mark {
        let time: Double
        let busy: Double
        let cpu: Double
    }

    /// The focused item's place, read at every frame to tell when it stands still.
    var focused: (() -> CGRect?)?
    private var link: CADisplayLink?
    private let glass = InterfaceTestGlass()
    private var observers: [CFRunLoopObserver] = []
    private var ticks: [Double] = []
    /// The run loop's turn under way, the turns' total time, and the leg's longest and all of its own (seconds).
    private var turnStart: Double?
    private var busyTotal = 0.0
    private var longestTurn = 0.0
    private var turns: [ClosedRange<Double>] = []
    private var mark: Mark?
    /// Commands whose change is not committed yet, and those waiting for the frame that shows it (the command's and the commit's time).
    private var sent: [Double] = []
    private var committed: [(command: Double, commit: Double)] = []
    private var lastCommand: Double?
    private var lastPlace: CGRect?
    /// When the focused item last moved.
    private var lastMove: Double?
    private var heat = 0

    /// One refresh at the interface's rate, seconds.
    static var period: Double { AmbientSchedule.period(fps: AmbientSchedule.rate, refresh: AmbientSchedule.displayRefresh) }

    func start() {
        stop()
        #if os(macOS)
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick(_:)))
        #else
        link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        #endif
        link?.preferredFrameRateRange = .effect()
        link?.add(to: .main, forMode: .common)
        glass.start()
        InterfaceTestSignals.start()
        // First in line as the loop wakes or begins a turn, last as it goes to sleep: SwiftUI's update and Core Animation's commit, which
        // run as it does, belong to the turn
        observe([.afterWaiting, .beforeTimers], order: .min) { [weak self] in self?.turnBegan() }
        observe([.beforeWaiting, .exit], order: .max) { [weak self] in
            self?.changesCommitted()
            self?.turnEnded()
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        glass.stop()
        InterfaceTestSignals.stop()
        for observer in observers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observers = []
        turnStart = nil
        mark = nil
    }

    private func observe(_ activities: CFRunLoopActivity, order: CFIndex, _ work: @escaping @MainActor () -> Void) {
        guard let observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, order, { _, _ in
            MainActor.assumeIsolated { work() }
        }) else { return }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        observers.append(observer)
    }

    private func turnBegan() {
        turnEnded()
        turnStart = CACurrentMediaTime()
    }

    /// Core Animation commits as the loop goes to sleep: what the commands changed is on its way to the screen.
    private func changesCommitted() {
        guard !sent.isEmpty else { return }
        let now = CACurrentMediaTime()
        committed += sent.map { ($0, now) }
        sent.removeAll(keepingCapacity: true)
    }

    private func turnEnded() {
        let now = CACurrentMediaTime()
        guard let start = turnStart else { return }
        turnStart = nil
        busyTotal += now - start
        // Only what lies in the leg counts for its longest turn
        let from = max(start, mark?.time ?? start)
        longestTurn = max(longestTurn, now - from)
        if mark != nil, now - from > 0.001 { turns.append(from...now) }
    }

    @objc private func tick(_ link: CADisplayLink) {
        ticks.append(link.timestamp)
        glass.draw()
        guard let place = focused?() else { return }
        if place != lastPlace, lastPlace != nil { lastMove = link.timestamp }
        lastPlace = place
    }

    // MARK: Legs

    /// A leg begins now.
    func begin() {
        // One tick before the leg stays: the first frame's interval began at it
        ticks.removeFirst(max(0, ticks.count - 1))
        glass.trim()
        _ = InterfaceTestSignals.take()
        longestTurn = 0
        turns.removeAll(keepingCapacity: true)
        sent.removeAll(keepingCapacity: true)
        committed.removeAll(keepingCapacity: true)
        lastCommand = nil
        lastMove = nil
        lastPlace = focused?()
        heat = ProcessInfo.processInfo.thermalState.rawValue
        let now = CACurrentMediaTime()
        mark = Mark(time: now, busy: busy(at: now), cpu: ProcessCpu.ownCPUSeconds() ?? 0)
    }

    /// The test is about to give a command.
    func command() {
        let now = CACurrentMediaTime()
        lastCommand = now
        sent.append(now)
    }

    /// The leg ends now: what was measured, and what the app told meanwhile.
    func end(_ ending: InterfaceTestEnding) -> (sample: InterfaceTestSample, events: [InterfaceTestSignals.Event]) {
        let now = CACurrentMediaTime()
        let events = InterfaceTestSignals.take()
        guard let mark else { return (InterfaceTestSample(main: InterfaceTestFrames(period: Self.period * 1000)), events) }
        self.mark = nil
        let period = Self.period * 1000
        let shown = glass.shown()
        // The frames' instants, closed by a wait that is not over yet
        let mainTimes = Self.closed(ticks, at: now, after: 1.5 * Self.period)
        let shownTimes = shown.map { Self.closed($0.map(\.shown), at: now, after: InterfaceTestMiss.limit / 1000) }
        var sample = InterfaceTestSample(main: InterfaceTestFrames(times: mainTimes, from: mark.time, to: now, period: period))
        sample.glass = shownTimes.map { InterfaceTestFrames(times: $0, from: mark.time, to: now, period: period) }
        sample.seconds = now - mark.time
        sample.busy = busy(at: now) - mark.busy
        sample.block = max(longestTurn, turnStart.map { now - max($0, mark.time) } ?? 0) * 1000
        sample.cpu = max(0, (ProcessCpu.ownCPUSeconds() ?? 0) - mark.cpu)
        sample.memory = Self.memoryMB()
        sample.heat = max(heat, ProcessInfo.processInfo.thermalState.rawValue)
        let draws = events.filter { $0.kind == .background }
        sample.background = draws.map(\.value)
        sample.backgroundScale = draws.last?.extra
        // The first frame drawn after the change was committed: when the screen showed it, else when it was due
        func frame(after time: Double) -> Double? {
            shown.map { frames in frames.first { $0.drawn >= time }?.shown } ?? ticks.first { $0 >= time }.map { $0 + Self.period }
        }
        if ending != .none {
            sample.first = committed.compactMap { command, commit in frame(after: commit).map { ($0 - command) * 1000 } }
            sample.end = Self.ends(ending, command: lastCommand, first: committed.last.flatMap { frame(after: $0.commit) }, lastMove: lastMove, events: events)
        }
        // The turn under way belongs to the frame it holds up
        let all = turns + (turnStart.map { [max($0, mark.time)...now] } ?? [])
        sample.misses = InterfaceTestMiss.find(times: shownTimes ?? mainTimes, from: mark.time, to: now, turns: all, events: events)
        // The next leg's first wait begins where this one's last was cut
        ticks = mainTimes
        glass.cut(at: shownTimes?.last)
        return (sample, events)
    }

    /// [times] with [now] at the end when the last of them is more than [limit] seconds ago: the leg ends inside a frame that is
    /// overdue, and a freeze that goes on past the leg must not look like no hitch at all. (A frame on its way to the screen is reported
    /// a few refreshes late, so the screen's times get a longer limit.)
    nonisolated static func closed(_ times: [Double], at now: Double, after limit: Double) -> [Double] {
        guard let last = times.last, now - last > limit else { return times }
        return times + [now]
    }

    /// From [command] to the end of its animation, ms, by [ending]; empty where it cannot be told.
    nonisolated static func ends(_ ending: InterfaceTestEnding, command: Double?, first: Double?, lastMove: Double?,
                                 events: [InterfaceTestSignals.Event]) -> [Double] {
        guard let command else { return [] }
        // The place the focused item had before the command does not end it
        let still = lastMove.flatMap { $0 >= command ? $0 : nil }
        let end: Double? = switch ending {
        case .none: nil
        case .still: still ?? first
        case .after(let ms): first.map { max($0 + ms / 1000, still ?? 0) }
        case .signal(let kind): events.last { $0.kind == kind && $0.time >= command }?.time
        }
        return end.map { [($0 - command) * 1000] } ?? []
    }

    /// The main thread's work so far, with the turn under way.
    private func busy(at now: Double) -> Double { busyTotal + (turnStart.map { now - $0 } ?? 0) }

    /// The memory the system counts for the process (`phys_footprint`), MB.
    static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}

/// When the screen really showed the app's frames. The display link only tells that the main thread was in time; what the GPU and the
/// system's render server (blending, blur, Liquid Glass) then miss is invisible to it. So the test puts one transparent 2 x 2 pixel
/// Metal layer into the window, draws it at every tick and reads when the system says each drawing was on the glass
/// (`MTLDrawable.presentedTime`): it is composited into the same frames as everything else, so a frame the render server missed is
/// missing there too. A simulator reports no such times.
///
/// Drawn on a queue of its own: taking a drawable waits for a free one, which must not hold the main thread it measures.
final class InterfaceTestGlass: @unchecked Sendable {
    /// A frame: when it was drawn and when it was on the screen.
    struct Frame: Sendable {
        let drawn: Double
        let shown: Double
    }

    private struct State {
        var frames: [Frame] = []
        var waiting = 0
    }

    /// Placed on the main thread, drawn on ``drawing`` alone.
    private let layer = CAMetalLayer()
    private let queue: (any MTLCommandQueue)?
    private let drawing = DispatchQueue(label: "InterfaceTestGlass", qos: .userInteractive)
    private let state = Mutex(State())
    @MainActor private var placed = false

    init() {
        let device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.drawableSize = CGSize(width: 2, height: 2)
    }

    @MainActor func start() {
        #if !targetEnvironment(simulator)
        #if os(macOS)
        let root = (NSApp?.keyWindow ?? NSApp?.mainWindow)?.contentView?.layer
        #else
        let root = AppScene.window?.layer
        #endif
        guard let root, queue != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
        layer.zPosition = 1000
        root.addSublayer(layer)
        CATransaction.commit()
        placed = true
        #endif
    }

    @MainActor func stop() {
        placed = false
        layer.removeFromSuperlayer()
        state.withLock { $0.frames = [] }
    }

    /// Draws a frame, unless all three drawables are still on their way.
    @MainActor func draw() {
        guard placed else { return }
        let due = CACurrentMediaTime()
        let free = state.withLock { state in
            guard state.waiting < 3 else { return false }
            state.waiting += 1
            return true
        }
        if free { drawing.async { self.draw(at: due) } }
    }

    private func draw(at drawn: Double) {
        guard let drawable = layer.nextDrawable(), let buffer = queue?.makeCommandBuffer() else {
            state.withLock { $0.waiting -= 1 }
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        #if !targetEnvironment(simulator)
        drawable.addPresentedHandler { [weak self] drawable in
            let time = drawable.presentedTime
            self?.presented(drawn: drawn, at: time)
        }
        #endif
        buffer.present(drawable)
        buffer.commit()
    }

    private func presented(drawn: Double, at time: Double) {
        state.withLock {
            $0.waiting -= 1
            // 0: this drawing never reached the screen
            if time > 0 { $0.frames.append(Frame(drawn: drawn, shown: time)) }
        }
    }

    /// The frames shown since ``trim()``, in the order they were on the screen; nil where the system reports none.
    func shown() -> [Frame]? {
        let frames = state.withLock { $0.frames }
        return frames.count > 1 ? frames.sorted { $0.shown < $1.shown } : nil
    }

    /// The wait under way was counted until [time]: the next interval begins there.
    func cut(at time: Double?) {
        guard let time else { return }
        state.withLock { state in
            guard let last = state.frames.map(\.shown).max(), last < time else { return }
            state.frames.append(Frame(drawn: 0, shown: time))
        }
    }

    /// Forgets all frames but the last, where the next interval begins.
    func trim() {
        state.withLock { $0.frames.removeFirst(max(0, $0.frames.count - 1)) }
    }
}
