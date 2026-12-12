import Foundation
import Testing
@testable import DelosData

/// MetricKit's hang call stack tree cut to where the main thread stood (AnrTraceTest of DELOS for Android, #81).
@Suite struct HangTraceTests {
    /// Shaped as `MXCallStackTree.jsonRepresentation()` of a real main runloop hang: the outermost frame first, a sample count at
    /// every frame, kernel frames of no known binary at the leaves (left out), a frame with a UUID but no name, and a thread
    /// the hang is not attributed to.
    private let tree = Data("""
    {
      "callStackPerThread": true,
      "callStacks": [
        {
          "threadAttributed": false,
          "callStackRootFrames": [
            {"binaryUUID": "11111111-2222-3333-4444-555555555555", "binaryName": "libdispatch.dylib", "offsetIntoBinaryTextSegment": 4096,
             "address": 7400000000, "sampleCount": 10}
          ]
        },
        {
          "threadAttributed": true,
          "callStackRootFrames": [
            {"binaryUUID": "CD2E758D-E1A2-3B92-AAE7-75D38F66EC54", "binaryName": "dyld", "offsetIntoBinaryTextSegment": 257799,
             "address": 7489183496, "sampleCount": 10, "subFrames": [
              {"binaryUUID": "9E8D8DE6-EEC1-3199-8720-9ED68EE3F967", "binaryName": "DELOS", "offsetIntoBinaryTextSegment": 28327,
               "address": 4312798220, "sampleCount": 10, "subFrames": [
                {"binaryUUID": "0B5D2C3A-7E1F-3C55-9A7D-2B0F7E3C1D11", "offsetIntoBinaryTextSegment": 1051175,
                 "address": 7000000000, "sampleCount": 7, "subFrames": [
                  {"binaryUUID": "9E8D8DE6-EEC1-3199-8720-9ED68EE3F967", "binaryName": "DELOS", "offsetIntoBinaryTextSegment": 1185927,
                   "address": 4313955820, "sampleCount": 7, "subFrames": [
                    {"binaryUUID": "5A1C7E2B-3D4F-3A6B-8C9D-0E1F2A3B4C5D", "binaryName": "libsystem_kernel.dylib",
                     "offsetIntoBinaryTextSegment": 3300, "address": 7100000000, "sampleCount": 6, "subFrames": [
                      {"offsetIntoBinaryTextSegment": 18503, "address": 7488899592, "sampleCount": 4},
                      {"offsetIntoBinaryTextSegment": 15603, "address": 7488895792, "sampleCount": 2}
                    ]}
                  ]}
                ]},
                {"binaryUUID": "6F7E8D9C-0B1A-3928-8746-5A4B3C2D1E0F", "binaryName": "CoreFoundation", "offsetIntoBinaryTextSegment": 72411,
                 "address": 6900000000, "sampleCount": 3}
              ]}
            ]}
          ]
        }
      ]
    }
    """.utf8)

    private let mainStack = """
        Main thread (4 of 10 samples)
          at libsystem_kernel.dylib + 0xce4
          at DELOS + 0x121887
          at ??? + 0x100a27
          at DELOS + 0x6ea7
          at dyld + 0x3ef07
        """

    @Test func aHangGivesTheMainThreadStackItStoodInForTheMostSamples() {
        #expect(HangTrace.mainThread(tree) == mainStack)
    }

    @Test func theStackReachesTheReportAndTheIssueDraftUnharmedByTheScrubber() throws {
        let hang = ExitRecord(timestamp: 1_800_000_000_000, pid: 7, kind: .hang, description: "hang of 2.5 s", stack: HangTrace.mainThread(tree))
        let signals = StartSignals(nowMs: 1_800_000_060_000, exitRecordsAvailable: true, currentPid: 8, crash: nil, exits: [hang],
                                   previousSession: nil)
        let problem = try #require(ProblemDetector.atStart(signals, ledger: ProblemLedger()).problem)
        #expect(problem.kind == .hang && problem.summary == "Not responding: hang of 2.5 s")
        #expect(problem.detail == "hang of 2.5 s\n\n" + mainStack)
        #expect(ProblemIssue.logsText(problem) == "Not responding: hang of 2.5 s\n\nhang of 2.5 s\n\n" + mainStack)
        #expect(ProblemIssue.section(problem, detectedAt: "now").hasSuffix(mainStack))
        #expect(LogScrubber().scrub(problem.detail) == problem.detail)
    }

    @Test func aDeepStackKeepsItsInnermostFrames() throws {
        var frame: [String: Any] = ["binaryName": "DELOS", "offsetIntoBinaryTextSegment": 200, "sampleCount": 1]
        for offset in stride(from: 199, through: 1, by: -1) {
            frame = ["binaryName": "DELOS", "offsetIntoBinaryTextSegment": offset, "sampleCount": 1, "subFrames": [frame]]
        }
        let json = try JSONSerialization.data(withJSONObject: ["callStackPerThread": true,
                                                               "callStacks": [["threadAttributed": true, "callStackRootFrames": [frame]]]])
        let lines = HangTrace.mainThread(json).components(separatedBy: "\n")
        #expect(lines.count == 1 + HangTrace.maxThreadLines)
        #expect(lines[1] == "  at DELOS + 0xc8" && lines.last == "  at DELOS + 0x8d")
    }

    @Test func aTreeWithoutAStackGivesNothing() {
        #expect(HangTrace.mainThread(Data()) == "")
        #expect(HangTrace.mainThread(Data("not json".utf8)) == "")
        #expect(HangTrace.mainThread(Data(#"{"callStackPerThread": true, "callStacks": []}"#.utf8)) == "")
        #expect(HangTrace.mainThread(Data(#"{"callStacks": [{"threadAttributed": true, "callStackRootFrames": []}]}"#.utf8)) == "")
    }

    @Test func aHangStoredBeforeStacksExistedStillReads() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"[{"timestamp": 5, "pid": 2, "kind": "hang", "description": "hang of 1.0 s"}]"#.utf8)
            .write(to: folder.appendingPathComponent(ProblemMonitor.exitsFile))
        #expect(ProblemMonitor.readExits(folder) == [ExitRecord(timestamp: 5, pid: 2, kind: .hang, description: "hang of 1.0 s")])
        ProblemMonitor.store([ExitRecord(timestamp: 6, pid: 3, kind: .hang, description: "hang of 2.0 s", stack: "Main thread\n  at DELOS + 0x10")],
                             directory: folder)
        #expect(ProblemMonitor.readExits(folder).last?.stack == "Main thread\n  at DELOS + 0x10")
    }
}
