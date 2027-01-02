#if os(macOS)
import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// What a settings list draws while it is built a row in each frame (``PacedRows``; iPhone, iPad, Apple TV).
extension CountedDrawing {
@MainActor @Suite(.serialized) struct SettingsRowCostTests {
    @Observable final class Growing { var built = 1 }

    struct Growth: View {
        let growing: Growing
        let rows: [SettingRow]
        let focus: FocusModel
        let actions: SettingsRowActions
        @Environment(\.stage) private var stage

        var body: some View {
            ScrollView {
                SettingsRows(rows: rows, focus: focus) {
                    SettingsPagedRows(rows: PagedRows(rows), focus: focus, built: growing.built) { index, row in
                        SettingsListRow(row: row, index: index, focus: focus, actions: actions).equatable().id(row.id).rowPlace(row, stage)
                    }
                }
                .settingsListContent()
                .entranceScope(anchored: true)
                .rowStack(rows, width: nil)
            }
            .settingsListScroll(focus: focus, contains: { _ in true }, resetKey: 0, fade: 40, compact: true)
        }
    }

    private static let rows: [SettingRow] = (0..<12).map { i in
        let value: SettingValue = switch i % 4 {
        case 0: .toggle(true)
        case 1: .choice(label: "Balanced", options: ["Balanced", "Low"], selected: 0)
        case 2: .slider(value: 20, range: 0...100, step: 5, divisor: 1, unit: " %")
        default: .action(label: nil)
        }
        return SettingRow(id: "row-\(i)", tab: .stream, section: "", icon: Symbols.tune, label: "Row \(i)", value: value, help: "")
    }

    @Test func aRowThatIsAddedDrawsNoOther() async {
        let growing = Growing(), focus = FocusModel(initial: "row-0"), fixture = ShellFixture()
        let host = ScreenHost(size: CGSize(width: 932, height: 430)) {
            fixture.environment(Growth(growing: growing, rows: Self.rows, focus: focus, actions: SettingsRowActions()))
        }
        await host.until { focus.registeredFrames.count == 1 }
        BodyCount.start(of: focus)
        defer { BodyCount.stop() }
        for count in 2...Self.rows.count {
            growing.built = count
            await host.until { focus.registeredFrames.count == count }
        }
        let counts = BodyCount.take()
        #expect(counts["item"] == Self.rows.count - 1, "\(counts)")
        #expect(counts.filter { $0.key.hasPrefix("row ") }.values.allSatisfy { $0 == 1 }, "\(counts)")
    }

    /// The stacks around a scroll view ask it at several widths, and it would lay out every row at each of them.
    @Test func theListTakesItsRoomUnasked() async {
        final class Asked { var widths: [CGFloat?] = [] }
        struct Recorder: Layout {
            let asked: Asked
            func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
                asked.widths.append(proposal.width)
                return CGSize(width: proposal.width ?? 10, height: 900)
            }
            func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
        }
        let asked = Asked(), focus = FocusModel(), fixture = ShellFixture()
        let host = ScreenHost(size: CGSize(width: 932, height: 430)) {
            fixture.environment(HStack(alignment: .top, spacing: 32) {
                ScrollView { Recorder(asked: asked) { Color.clear } }
                    .settingsListScroll(focus: focus, contains: { _ in true }, resetKey: 0, fade: 40, compact: true)
                Color.clear.frame(width: 300)
            })
        }
        await host.until { !asked.widths.isEmpty }
        #expect(Set(asked.widths) == [600], "\(asked.widths)")
    }

    /// A finger's scroll tells SwiftUI's graph nothing of the rows: they stand where they are in the content, and where that is on the screen is
    /// worked out when somebody asks.
    @Test func aScrollReportsNoRowAndTheFramesFollowIt() async throws {
        let growing = Growing(), focus = FocusModel(initial: "row-0"), fixture = ShellFixture()
        growing.built = Self.rows.count
        let host = ScreenHost(size: CGSize(width: 932, height: 430)) {
            fixture.environment(Growth(growing: growing, rows: Self.rows, focus: focus, actions: SettingsRowActions()))
        }
        await host.until { focus.registeredFrames.count == Self.rows.count }
        let page = try #require(host.page), before = focus.registeredFrames
        BodyCount.start(of: focus)
        defer { BodyCount.stop() }
        page.scroll(down: 200)
        var turns = 0
        await host.until { turns += 1; return turns > 10 }
        #expect(BodyCount.take().isEmpty)
        for (id, frame) in focus.registeredFrames {
            #expect(abs(frame.minY - (before[id]?.minY ?? 0) + 200) < 0.5, "\(id)")
            #expect(frame.minX == before[id]?.minX)
        }
        #expect(focus.registeredClips["row-0"]?.height == 430)
    }

    @Test func onlyRowsNearAFadedEdgeFollowTheScroll() {
        func near(_ y: Double) -> Bool { SettingsRowFrames.near(CGRect(x: 0, y: y, width: 600, height: 80), offset: 2000, viewport: 1000, fade: 60) }
        // Far over the list, coming in at its top, in its middle, at its end, far under it
        #expect([near(1500), near(1900), near(2000), near(2460), near(2900), near(3100), near(3300)] == [false, true, true, false, true, true, false])
    }
}
}
#endif
