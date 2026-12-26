import DelosData
import DelosHost
import DelosPlayStation
import SwiftUI

/// The start screen's column in iPhone Duo's main area, stage pixels: the PC | PlayStation switch, the heading, the circles, the settings pill
/// and the notice share the area down to the footer, in the middle of the display (the rail has only the status and the side menu's button
/// here). The circles take what the texts leave, then the gaps; no text gets smaller.
struct DuoStartFit: Equatable {
    /// Where the profile's chip may begin: after DELOS's name.
    static let chipLeading = 270.0
    static let bigSide = 184.0, leastSide = 100.0, leastOpen = 76.0, leastGap = 32.0, mostGap = 60.0

    /// Above the fold of the clamshell: the most circles in one row over their names, and the pill's distance from the fold.
    static let lowItems = 4, lowBottom = 36.0

    /// The circles' diameter, the gap between two blocks, and the internet play line's room.
    let side: Double, gap: Double, status: Double
    /// Where the heading begins and how high it is with its status line.
    let top: Double, headingHeight: Double
    /// A circle with its label.
    let item: Double
    let height: Double

    /// The content's width.
    /// The closed display's, unfolded too, so no line wraps anew.
    static let width = Duo.mainSize.width * Duo.pixelsPerPoint - 2 * Duo.margin
    /// An item's width in a row of [count]: three stand side by side; of more the third one is cut, so the row shows that it goes on.
    /// [wide]: as wide as three can be in the unfolded column, for a long name.
    static func itemWidth(_ count: Int, wide: Bool = false) -> Double { count <= 3 ? wide ? 215 : 204 : 236 }
    /// The first line under the switch, and the footer's.
    static func start(unfolded: Bool) -> Double { switchTop(unfolded: unfolded) + SettingsLayout.tabsHeight + 28 }
    /// Where the switch begins: unfolded with the whole gap under the profile's chip.
    static func switchTop(unfolded: Bool) -> Double { unfolded ? DuoRailLayout.headerTop + (DuoRailLayout.header + chip) / 2 + ScreenInsets.gapTop : Duo.contentTop }
    /// The chip's height.
    private static let chip = 68.0
    /// The unfolded notice's lines.
    static let noticeWidth = 620.0

    /// The gap between two items of a row of [count], [item] wide around circles [side] across: unfolded the outer circles' rings keep to the column.
    static func gap(_ count: Int, side: Double, item: Double, unfolded: Bool) -> Double {
        guard unfolded, count == 3 else { return CircleRowLayout.duoGap }
        return min(CircleRowLayout.duoGap, (toFold - 2 * Duo.margin - 2 * CircleRowLayout.reach(side) - 2 * item - side) / 2)
    }
    /// The unfolded column's width to the fold.
    private static let toFold = 797.0

    init(stage: Stage, heading: Double, status: Double, label: Double, notice: Double, unfolded: Bool = false) {
        let area = stage.height - stage.contentArea().bottom - Self.start(unfolded: unfolded)
        self.status = max(status, StartFit.statusLine)
        headingHeight = heading + StartFit.statusGap + self.status
        let texts = headingHeight + label + FocusSpacing.pillHeight + notice
        func item(_ side: Double) -> Double { side + CircleRowLayout.labelGap(side) + label }
        func rest(_ side: Double) -> Double { area - (texts - label) - item(side) }
        var side = Self.bigSide
        while side > (unfolded ? Self.leastOpen : Self.leastSide), rest(side) < 3 * Self.leastGap { side -= 2 }
        self.side = side
        self.item = item(side)
        gap = min(max(rest(side) / 3, Self.leastGap), Self.mostGap)
        height = texts - label + self.item + 3 * gap
        top = Self.start(unfolded: unfolded) + max(area - height, 0) / 2
    }
}

/// The start screen in the panel of the unfolded iPhone Duo: the PC or console the focus is on. A PC with its state, the games last played on
/// it, more of its library and the video the profile streams at.
struct StartDuoSide: View {
    let focus: FocusModel
    let actions: ShellActions
    @Environment(HostStore.self) private var hosts
    @Environment(PlayStationWorld.self) private var world
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    /// Under the fold of the clamshell: low and wide.
    private var low: Bool { duo?.pose == .clamshell }
    /// The circle the focus was on last: the settings pill and the profile keep it.
    @State private var pcKey: String?
    @State private var consoleKey: String?

    /// Covers in a row.
    static let columns = 3

    var body: some View {
        let playStation = world.showsPlayStation
        let paired = hosts.startOrder, consoles = world.store.consoles
        let pc = StartScreen.cardKey(focus.focused) ?? pcKey ?? paired.first?.id ?? "pair"
        let console = Self.consoleKey(focus.focused) ?? consoleKey ?? consoles.first?.id ?? "pair"
        ZStack(alignment: .topLeading) {
            Group {
                if playStation {
                    if let shown = consoles.first(where: { $0.id == console }) { consolePanel(shown) } else {
                        centred(wide: low) { ConsoleSteps() }
                    }
                } else if let shown = paired.first(where: { $0.id == pc }) {
                    pcPanel(shown)
                } else {
                    note(Symbols.addDevice, L("pairing_pc_with_pin"), L("pairing_pin_note"))
                }
            }
            .id(playStation ? "ps-\(console)" : pc)
            .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeInOut(duration: reduced ? Motion.fade / 1000 : 0.28), value: playStation ? "ps-\(console)" : pc)
        .onChange(of: focus.focused) { _, now in
            if let key = StartScreen.cardKey(now) { pcKey = key }
            if let key = Self.consoleKey(now) { consoleKey = key }
        }
        .task(id: LoadKey(id: pc, online: paired.first { $0.id == pc }?.reachability == .online)) {
            guard let shown = paired.first(where: { $0.id == pc }), shown.reachability == .online, hosts.apps[shown.id] == nil else { return }
            _ = try? await hosts.loadApps(shown.id)
        }
    }

    private struct LoadKey: Equatable {
        let id: String
        let online: Bool
    }

    /// The console a focus id of the PlayStation side names, "pair" on "Add console", nil elsewhere.
    nonisolated static func consoleKey(_ focused: AnyHashable?) -> String? {
        guard let id = focused as? String, id.hasPrefix("ps-"), id != StartFocus.psSettings else { return nil }
        return String(id.dropFirst(3))
    }

    private var insets: EdgeInsets { DuoSettings.panel(stage, low: low) }

    // MARK: PC

    private func pcPanel(_ pc: HostRecord) -> some View {
        let library = actions.libraryOrder(hostID: pc.id, apps: hosts.apps[pc.id] ?? [])
        let recent = actions.recentApps(hostID: pc.id, count: Self.columns), shown = Set(recent.map(\.id))
        let rest = library.filter { !shown.contains($0.id) }.prefix((recent.isEmpty ? 2 : 1) * Self.columns)
        return Group {
            if library.isEmpty {
                // The circle has its name and state: here is what brings its apps
                note(Symbols.desktopWindows, nil, L(pc.reachability == .online ? "home_empty_note" : "home_offline_devices_note"))
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    // Whole where it fits: a rounding difference cut its last letter
                    ViewThatFits(in: .horizontal) {
                        Text(pc.name).fixedSize()
                        Text(pc.name).lineLimit(1)
                    }
                        .font(DelosFonts.unbounded(stage.tpx(40), .semibold))
                        .foregroundStyle(colors.text.color)
                        .duoTravel("pc")
                        .frame(height: stage.px(DuoRailLayout.header))
                    if low {
                        // One row: the last played ones come first in the library's order
                        StartSection(title: L("shell_hint_library_label"), note: ShellHints.libraryNote(apps: library.count, pc: pc.name)) {
                            StartCovers(pc: pc, apps: Array(library.prefix(StartDuoShelf.columns)), columns: StartDuoShelf.columns)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: stage.px(24)) {
                            StartTitle(text: L("settings_section_video"))
                            HStack(spacing: stage.px(24)) { ForEach(actions.videoLines(), id: \.self) { StartFact(text: $0) } }
                        }
                        .duoTravel("video")
                    } else {
                        if !recent.isEmpty { StartSection(title: L("home_badge_last_played")) { StartCovers(pc: pc, apps: recent) } }
                        Spacer(minLength: 0)
                        StartSection(title: L("shell_hint_library_label"), note: ShellHints.libraryNote(apps: library.count, pc: pc.name)) { StartCovers(pc: pc, apps: Array(rest)) }
                        Spacer(minLength: 0)
                        StartSection(title: L("settings_section_video")) { facts(actions.videoLines()).duoTravel("facts") }
                    }
                }
                .padding(.leading, stage.px(insets.leading))
                .padding(.trailing, stage.px(insets.trailing))
                .padding(.top, stage.px(insets.top))
                .padding(.bottom, stage.px(insets.bottom))
            }
        }
    }

    /// The facts in one line, in two where their texts are longer.
    private func facts(_ texts: [String]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: stage.px(24)) { ForEach(texts, id: \.self) { StartFact(text: $0).fixedSize() } }
            VStack(alignment: .leading, spacing: stage.px(24)) {
                HStack(spacing: stage.px(24)) { ForEach(texts.prefix(1), id: \.self) { StartFact(text: $0) } }
                HStack(spacing: stage.px(24)) { ForEach(texts.dropFirst(), id: \.self) { StartFact(text: $0) } }
            }
        }
    }

    // MARK: Consoles and pairing

    /// The circle has its name and model: here is the video it streams.
    private func consolePanel(_ console: PSConsoleRecord) -> some View {
        centred {
            glyph(PlayStationConsoleIcon.glyph(console)).duoTravel("glyph")
            StartTitle(text: L("settings_section_video")).duoTravel("video").padding(.top, stage.px(low ? 32 : 52))
            ConsoleFacts(console: console).duoTravel("facts").padding(.top, stage.px(24))
        }
    }

    /// A symbol, a name and a line in the middle of the panel.
    private func note(_ icon: String, _ title: String?, _ line: String) -> some View {
        centred {
            glyph(icon).duoTravel("glyph")
            if let title {
                Text(title)
                    .font(DelosFonts.unbounded(stage.tpx(40), .semibold))
                    .foregroundStyle(colors.text.color)
                    .duoTravel("note", wraps: true, anchor: .top)
                    .padding(.top, stage.px(low ? 32 : 52))
            }
            Text(line)
                .font(DelosFonts.figtree(stage.tpx(26)))
                .lineSpacing(stage.tpx(26) * 0.25)
                .foregroundStyle(colors.text2.color)
                .duoTravel("note-line", wraps: true, anchor: .top)
                .padding(.top, stage.px(title == nil ? low ? 32 : 52 : 24))
        }
    }

    private func glyph(_ icon: String) -> some View {
        SymbolView(symbol: icon, size: low ? 96 : 132, color: colors.text)
            .frame(width: stage.px(low ? 200 : 280), height: stage.px(low ? 200 : 280))
            .background { ChromeGlass(Circle()) }
    }

    /// In the middle of the content area, as the column.
    private func centred(wide: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0, content: content)
            .multilineTextAlignment(.center)
            .frame(maxWidth: wide ? nil : stage.px(600))
            .padding(.horizontal, stage.px(insets.leading))
            .padding(.top, stage.px(low ? ScreenInsets.gapBottom : stage.contentArea().top))
            .padding(.bottom, stage.px(insets.bottom))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Upright the PlayStation side has a card in the shelf's place: the console the focus is on and the video it streams.
struct StartConsoleCard: View {
    let focus: FocusModel
    let consoles: [PSConsoleRecord]
    @State private var key: String?
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let shown = StartDuoSide.consoleKey(focus.focused) ?? key ?? consoles.first?.id
        ZStack {
            if let console = consoles.first(where: { $0.id == shown }) {
                DuoCard(name: "console") {
                    HStack(spacing: stage.px(48)) {
                        SymbolView(symbol: PlayStationConsoleIcon.glyph(console), size: 96, color: colors.text)
                            .frame(width: stage.px(200), height: stage.px(200))
                            .background { ChromeGlass(Circle()) }
                        VStack(alignment: .leading, spacing: stage.px(24)) {
                            StartTitle(text: L("settings_section_video"))
                            ConsoleFacts(console: console)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .id(console.id)
                .transition(.opacity)
            } else {
                ConsoleSteps().transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.28), value: shown)
        .onChange(of: focus.focused) { _, now in if let next = StartDuoSide.consoleKey(now) { key = next } }
    }
}

/// A fact of the start screen's panel: its short text in a glass capsule.
private struct StartFact: View {
    let text: String
    static let height = 56.0
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(24), .semibold))
            .foregroundStyle(colors.text.color)
            .lineLimit(1)
            .padding(.horizontal, stage.px(24))
            .frame(height: stage.px(Self.height))
            .background { ChromeGlass(Capsule()) }
    }
}

/// How a console is added.
private struct ConsoleSteps: View {
    var body: some View {
        DuoCard(title: L("ps_pair_new")) {
            VStack(spacing: 0) {
                DuoLine(icon: Symbols.search, label: L("ps_step_find"))
                DuoLine(icon: Symbols.accountCircle, label: L("ps_step_sign_in"))
                DuoLine(icon: Symbols.dialpad, label: L("ps_step_pin"))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The video [console] streams.
private struct ConsoleFacts: View {
    let console: PSConsoleRecord
    @Environment(\.stage) private var stage

    var body: some View {
        let video = PlayStationSettings(ps5: PlayStationConsoleIcon.isPS5(console))
        HStack(spacing: stage.px(24)) {
            StartFact(text: "\(video.height)p")
            StartFact(text: "\(video.framesPerSecond) FPS")
            if video.hdr { StartFact(text: "HDR") }
        }
    }
}

private struct StartTitle: View {
    let text: String
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        Text(text.uppercased())
            .font(DelosFonts.figtree(stage.tpx(20), .bold))
            .tracking(stage.tpx(20) * 0.12)
            .foregroundStyle(colors.accentText.color)
    }
}

/// Over a section's title, its line, and from it to the content (the line's text ends 5 over its foot).
private enum StartSectionLayout { static let top = 24.0, title = 26.0, gap = 19.0 }

/// A part of the start screen's panel under its heading, with a [note] after it.
private struct StartSection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: stage.px(StartSectionLayout.gap)) {
            HStack(alignment: .firstTextBaseline, spacing: stage.px(20)) {
                StartTitle(text: title)
                if let note { Text(note).font(DelosFonts.figtree(stage.tpx(21))).foregroundStyle(colors.text3.color) }
            }
            .lineLimit(1)
            .duoTravel("section-\(title)")
            .frame(height: stage.px(StartSectionLayout.title))
            content()
        }
        .padding(.top, stage.px(StartSectionLayout.top))
    }
}

/// Rows of [columns] covers over the whole width of a part of iPhone Duo.
private struct StartCovers: View {
    let pc: HostRecord
    let apps: [HostApp]
    var columns = StartDuoSide.columns
    /// The room left and right of them, stage pixels.
    var margins: Double?
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    private static let gap = 24.0

    static func width(_ room: Double, columns: Int) -> Double { (room - Double(columns - 1) * gap) / Double(columns) }

    var body: some View {
        let width = Self.width(stage.width - (margins ?? 2 * (stage.duoSide ?? Duo.margin)), columns: columns)
        VStack(alignment: .leading, spacing: stage.px(Self.gap)) {
            ForEach(Array(stride(from: 0, to: apps.count, by: columns)), id: \.self) { row in
                HStack(spacing: stage.px(Self.gap)) {
                    ForEach(apps[row..<min(row + columns, apps.count)], id: \.id) { app in
                        let shape = RoundedRectangle(cornerRadius: stage.px(24), style: .continuous)
                        DuoSized(rest: CGSize(width: stage.px(width), height: stage.px(width * 1.5))) { size in
                            CardArt(hostID: pc.id, app: app, onScreen: true)
                                .frame(width: size.width, height: size.height)
                                .clipShape(shape)
                                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                        }
                            .duoTravel("game-\(app.id)")
                            .accessibilityElement()
                            .accessibilityLabel(app.title)
                    }
                }
            }
        }
    }
}

/// Upright on the inner display the start screen shows one row of the focused PC's games under its column: the last played ones, then the library's.
struct StartDuoShelf: View {
    let focus: FocusModel
    let actions: ShellActions
    @Environment(HostStore.self) private var hosts
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @State private var key: String?

    static let columns = 4

    static func height(_ stage: Stage) -> Double {
        StartSectionLayout.top + StartSectionLayout.title + StartSectionLayout.gap + StartCovers.width(stage.width - 2 * (stage.duoSide ?? Compact.side), columns: columns) * 1.5
    }

    var body: some View {
        let shown = StartScreen.cardKey(focus.focused) ?? key ?? hosts.startOrder.first?.id
        ZStack {
            if let pc = hosts.startOrder.first(where: { $0.id == shown }) {
                let library = actions.libraryOrder(hostID: pc.id, apps: hosts.apps[pc.id] ?? [])
                if !library.isEmpty {
                    StartSection(title: L("shell_hint_library_label"), note: ShellHints.libraryNote(apps: library.count, pc: pc.name)) {
                        StartCovers(pc: pc, apps: Array(library.prefix(Self.columns)), columns: Self.columns, margins: 2 * (stage.duoSide ?? Compact.side))
                    }
                    .id(pc.id)
                    .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: reduced ? Motion.fade / 1000 : 0.28), value: shown)
        .onChange(of: focus.focused) { _, now in if let next = StartScreen.cardKey(now) { key = next } }
    }
}
