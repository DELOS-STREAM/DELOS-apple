import Foundation

/// The part of the system's hang diagnostic (MetricKit's `MXHangDiagnostic.callStackTree`, delivered at a later start) that tells
/// where the app stopped responding (`AnrTrace` of DELOS for Android, diag/AnrTrace.kt): the main thread's stack. MetricKit samples
/// the main thread while it hangs and merges the samples into a tree, the outermost frame first and each frame with the samples
/// that passed through it; the stack the thread stood in for the most samples is kept, innermost frame first as in a thread dump.
/// A frame is `at <binary> + 0x<offset into its text segment>`, unsymbolicated as the system delivers it (the build's dSYM and
/// `atos` resolve it). Frames of no known binary (no name and no UUID: the kernel's, mostly) are left out, as Android leaves out
/// the `native:` frames: their bare addresses say nothing that can be resolved. The system records no locks, so unlike Android's
/// there is never a second thread that holds the main thread's lock.
public enum HangTrace {
    /// The tree is walked no further than this many frames (a real hang has a few thousand; `AnrTrace.MAX_LINES`).
    public static let maxFrames = 50_000

    /// Frames kept of the stack (`AnrTrace.MAX_THREAD_LINES`).
    public static let maxThreadLines = 60

    struct Tree: Decodable {
        let callStackPerThread: Bool?
        let callStacks: [CallStack]?
    }

    struct CallStack: Decodable {
        let threadAttributed: Bool?
        let callStackRootFrames: [Frame]?
    }

    struct Frame: Decodable {
        let binaryUUID: String?
        let binaryName: String?
        let offsetIntoBinaryTextSegment: UInt64?
        let sampleCount: Int?
        let subFrames: [Frame]?
    }

    /// The main thread's stack from the tree's JSON (`MXCallStackTree.jsonRepresentation()`), or blank when it has no stack.
    public static func mainThread(_ json: Data) -> String {
        guard let tree = try? JSONDecoder().decode(Tree.self, from: json) else { return "" }
        let threads = tree.callStacks ?? []
        guard let thread = threads.first(where: { $0.threadAttributed == true }) ?? threads.first,
              let roots = thread.callStackRootFrames, !roots.isEmpty else { return "" }

        // Depth first in the tree's order; each frame keeps the index of its caller, so the stack is read back from its innermost
        // frame. A frame's own samples are the ones none of its callees took: the thread stood there.
        var frames: [(frame: Frame, caller: Int)] = []
        var pending: [(frame: Frame, caller: Int)] = roots.reversed().map { ($0, -1) }
        var best = -1, bestOwn = -1
        while frames.count < maxFrames, let next = pending.popLast() {
            let index = frames.count, frame = next.frame
            frames.append(next)
            let callees = frame.subFrames ?? []
            let own = (frame.sampleCount ?? 0) - callees.reduce(0) { $0 + ($1.sampleCount ?? 0) }
            if (callees.isEmpty || own > 0) && own > bestOwn {
                best = index
                bestOwn = own
            }
            pending.append(contentsOf: callees.reversed().map { ($0, index) })
        }

        var lines: [String] = []
        var index = best
        while index >= 0 && lines.count < maxThreadLines {
            let frame = frames[index].frame, name = frame.binaryName.flatMap { $0.isEmpty ? nil : $0 }
            if name != nil || frame.binaryUUID != nil {
                lines.append("  at \(name ?? "???") + 0x\(String(frame.offsetIntoBinaryTextSegment ?? 0, radix: 16))")
            }
            index = frames[index].caller
        }
        let name = tree.callStackPerThread == false ? "All threads (merged by the system)" : thread.threadAttributed == true ? "Main thread" : "Thread"
        let total = roots.reduce(0) { $0 + ($1.sampleCount ?? 0) }
        let header = total > 0 && bestOwn > 0 ? "\(name) (\(bestOwn) of \(total) samples)" : name
        return ([header] + lines).joined(separator: "\n")
    }
}
