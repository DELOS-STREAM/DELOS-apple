#if DELOS_XBOX_CLOUD
import DelosMercury
import CryptoKit
import DelosInput
import DelosXbox
import SwiftUI

/// One way to play a game (owner, 2026-12-29, decisions 55 to 57 and 61; `XboxCloudWays.kt`): from the cloud (`console` nil) or on one of the player's
/// consoles.
struct CloudWay: Equatable, Identifiable {
    let console: XboxEntry?
    /// It can be pressed; what does not go stays in its place and says why.
    let open: Bool
    /// Nothing known speaks against it, so it may have the focus first.
    let goes: Bool
    /// The game is not on the console: it opens the page to download it there.
    var download = false

    /// Stays the same whatever the console or the service answers.
    var id: String { console?.id ?? Self.cloud }
    static let cloud = "cloud"

    /// The cloud first, then each console; nil where the account has no console: there is nothing to choose.
    static func of(_ game: CloudGame, _ verdict: CloudStart, _ consoles: [XboxEntry], _ account: XboxAccountState, _ installed: [String: Set<String>]) -> [CloudWay]? {
        if consoles.isEmpty { return nil }
        return [CloudWay(console: nil, open: verdict.starts || verdict == .offline, goes: verdict.starts)] + consoles.map { console in
            CloudWay(console: console, open: true, goes: XboxHandOver.problem(console.status, account) == nil, download: installed.on(console.id, game.id) == .no)
        }
    }

    /// Where the focus begins: on what the player used `last` for this game, else on the first way that goes, else on the first he can press.
    static func first(_ ways: [CloudWay], last: (CloudWay) -> Bool) -> CloudWay { ways.first { $0.open && last($0) } ?? next(ways) }

    /// The one that takes the focus of a way that closed.
    static func next(_ ways: [CloudWay]) -> CloudWay { ways.first(where: \.goes) ?? ways.first(where: \.open) ?? ways[0] }
}

/// How the player started each game last; kept on the device. A console is only recognised again, its id is not written.
struct CloudWayMemory {
    var defaults = UserDefaults(suiteName: "xbox_cloud") ?? .standard

    func last(_ game: CloudGame, _ way: CloudWay) -> Bool { defaults.string(forKey: key(game)) == mark(way) }
    func use(_ game: CloudGame, _ way: CloudWay) { defaults.set(mark(way), forKey: key(game)) }

    private func key(_ game: CloudGame) -> String { "way_\(game.id)" }
    private func mark(_ way: CloudWay) -> String {
        way.console.map { SHA256.hash(data: Data("delos-way-\($0.id)".utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() } ?? CloudWay.cloud
    }
}

/// What a way says: its `title`, the fact `first` and what goes with it.
struct WayText: Equatable {
    let title: String
    let first: String?
    let second: String?
    var warn = false
    var line: String { [first, second].compactMap(\.self).joined(separator: " · ") }

    init(_ title: String, _ first: String?, _ second: String?, warn: Bool = false) { (self.title, self.first, self.second, self.warn) = (title, first, second, warn) }

    init(_ way: CloudWay, _ account: XboxAccountState, _ verdict: CloudStart, _ answer: CloudAnswer?, _ time: CloudTime?) {
        guard let console = way.console else { self.init(verdict, answer, time); return }
        if way.download {
            self.init(L("xbox_way_get"), console.name, L("xbox_way_confirm"))
        } else {
            let line = XboxLine.of(console, account)
            self.init(L("xbox_way_console"), console.name, line.text, warn: line.warns)
        }
    }

    private init(_ verdict: CloudStart, _ answer: CloudAnswer?, _ time: CloudTime?) {
        let title = L("xbox_cloud_start"), left = time.map { $0.unlimited ? L("xbox_cloud_hours_free") : L("xbox_cloud_hours_left", xboxTime($0.leftMinutes)) }
        switch verdict {
        case .outside: self.init(title, L("xbox_cloud_not_in_plan"), nil)
        case .noHours: self.init(title, L("xbox_cloud_hours_none"), time.flatMap { cloudRenewal($0, narrow: false) }.map { L($0) })
        case .offline: self.init(title, L("xbox_sign_in_failed_title"), L("stream_result_try_again"), warn: true)
        case .other:
            let running = answer?.running, game = running?.sessions == 1 ? running?.game?.name : nil
            self.init(title, game.map { L("xbox_way_ends", $0) } ?? L("xbox_way_ends_unknown"), L("xbox_way_lost"), warn: true)
        case .wait: self.init(title, L("xbox_cloud_queue", answer?.wait ?? 0), left)
        case .now: self.init(title, L("xbox_cloud_no_wait"), left)
        case .unknown: self.init(title, nil, left)
        }
    }

    /// What the rows of these ways can say at most while the card is open: a console may turn out not to have the game, so its form is chosen for both
    /// answers and nothing moves when it comes.
    static func atMost(_ ways: [CloudWay], _ texts: [WayText], _ account: XboxAccountState) -> [WayText] {
        texts + ways.filter { $0.console != nil }.map { WayText($0.turned, account, .unknown, nil, nil) } + [WayText(L("xbox_cloud_start"), L("xbox_cloud_queue", 120), nil)]
    }
}

extension CloudWay {
    /// With the console's other answer.
    var turned: CloudWay { CloudWay(console: console, open: open, goes: goes, download: !download) }
}

/// How the rows stand in a card (prototype B): the facts at the row's end; where a label and its facts do not fit beside each other they go under it in
/// every row (`stack`); where the card gets too high the rows are lower and a fact is one line (`low`). Stage px.
struct CloudWaysFit: Equatable {
    let stack: Bool, low: Bool
    var padding: Double { low ? 30 : 40 }
    var gap: Double { low ? 24 : 26 }
    var disc: Double { low ? 52 : 64 }
    var least: Double { low ? 76 : 108 }

    /// A row's height with these text lines.
    func row(_ label: Double, _ first: Double, _ second: Double) -> Double {
        let facts = low ? max(first, second) : first + 4 + second
        return max(least, (low ? 16 : 28) + max(disc, stack ? label + 4 + facts : max(label, facts))).rounded(.up)
    }

    /// What a row has besides its texts: the paddings, the disc and the gap after it.
    var sides: Double { (low ? 38 : 46) + disc + 22 }

    /// `fits`: whether every row holds its texts side by side, with the facts on two lines or (low) on one; `height`: the card's with this form; `room`:
    /// what it may take.
    static func of(fits: (_ low: Bool) -> Bool, height: (CloudWaysFit) -> Double, room: Double) -> CloudWaysFit {
        let whole = CloudWaysFit(stack: !fits(false), low: false)
        return height(whole) <= room ? whole : CloudWaysFit(stack: !fits(true), low: true)
    }
}

/// How the ways stand in Game info: beside each other; where they do not fit one under the other with the fact ``beside`` the button, or ``under`` it.
enum WaysForm {
    case row, beside, under

    static let gap = 54.0, factBeside = 56.0, factInset = 6.0

    /// `buttons`, `facts`: their widths; `column`: the room. Stage px.
    static func of(_ buttons: [Double], _ facts: [Double], _ column: Double) -> WaysForm {
        let pairs = zip(buttons, facts)
        if pairs.reduce(gap * Double(buttons.count - 1), { $0 + max($1.0, $1.1 + factInset) }) <= column { return .row }
        return pairs.allSatisfy { $0 + factBeside + $1 <= column } ? .beside : .under
    }
}

/// The rows' texts and their measures.
enum WayStyle {
    static let label = 29.0, first = 25.0, second = 24.0
    /// A way's button in Game info.
    static let button = 26.0

    /// The width of `text` in stage px.
    static func width(_ text: String?, _ size: Double, _ weight: Double, _ stage: Stage) -> Double {
        text.map { Double(DelosFonts.width($0, DelosFonts.figtreeFont(stage.tpx(size), weight: weight))) / stage.scale } ?? 0
    }
}

/// The start card with a row for each way to play ("Cloud or console", variant B; `WaysCard`): the cover, the name and the rows, which scroll where the
/// card has no room for all. On a narrow part of iPhone Duo's window the rows stand under the cover and the name.
struct CloudWaysCard<Cover: View>: View {
    let sheet: XboxCloudSheet
    let game: CloudGame
    let ways: [CloudWay]
    let texts: [WayText]
    let account: XboxAccountState
    let asking: Bool
    let onWay: @MainActor (CloudWay) -> Void
    /// The flying cover, at a width.
    @ViewBuilder let cover: (Double) -> Cover
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static var widest: Double { 1180 }
    private static var beside: Double { 44 }

    private struct Measures {
        let card: Double, cover: Double, stacked: Bool, title: Double, fit: CloudWaysFit
        /// A row's height, and what all may take.
        let row: Double, room: Double
        /// All of it stands in the room there is.
        let whole: Bool
    }

    /// On a narrow stage the rows stand under the cover, but beside it where that would hide some of them (iPhone Duo's tent).
    private var measures: Measures {
        guard XboxCloudLayout(stage, hasRecent: false).stripRows else { return measured(stacked: false) }
        let under = measured(stacked: true)
        return under.whole ? under : measured(stacked: false)
    }

    private func measured(stacked: Bool) -> Measures {
        let layout = XboxCloudLayout(stage, hasRecent: false), area = stage.contentArea(.statusBar, .hintBar)
        let card = min(Self.widest, stage.width - (layout.stripRows ? 2 * Duo.margin : 80)), cover = stacked ? 130 : min(layout.narrow ? 200 : 250, (area.height - 60) / 1.5)
        let title = game.name.count > 40 || layout.narrow ? 32.0 : 42, wide = Double(DelosFonts.width(game.name, DelosFonts.unboundedFont(stage.tpx(title)))) / stage.scale
        func inner(_ fit: CloudWaysFit) -> Double { card - 2 * fit.padding - (stacked ? 0 : cover + Self.beside) }
        // At most two lines of the name
        func name(_ fit: CloudWaysFit) -> Double { stage.textStagePx(title) * 1.24 * (wide <= inner(fit) - (stacked ? cover + 30 : 0) ? 1 : 2) }
        func row(_ fit: CloudWaysFit) -> Double {
            fit.row(stage.textStagePx(WayStyle.label) * 1.2, stage.textStagePx(WayStyle.first) * 1.25, stage.textStagePx(WayStyle.second) * 1.25)
        }
        func head(_ fit: CloudWaysFit) -> Double { stacked ? max(cover * XboxCloudLayout.coverRatio, name(fit)) : name(fit) }
        let most = WayText.atMost(ways, texts, account), n = Double(ways.count)
        func height(_ form: CloudWaysFit) -> Double {
            2 * form.padding + max(stacked ? 0 : cover * XboxCloudLayout.coverRatio, head(form) + form.gap + n * row(form) + (n - 1) * form.gap)
        }
        let fit = CloudWaysFit.of(fits: { low in
            let form = CloudWaysFit(stack: false, low: low)
            return most.allSatisfy { text in
                let one = WayStyle.width(text.first, WayStyle.first, 600, stage), two = WayStyle.width(text.second.map { low ? " · \($0)" : $0 }, WayStyle.second, 400, stage)
                return WayStyle.width(text.title, WayStyle.label, 600, stage) + FocusSpacing.air + (low ? one + two : max(one, two)) + form.sides <= inner(form)
            }
        }, height: height, room: area.height)
        return Measures(card: card, cover: cover, stacked: stacked, title: title, fit: fit, row: row(fit), room: area.height - 2 * fit.padding - head(fit) - fit.gap, whole: height(fit) <= area.height)
    }

    var body: some View {
        let m = measures
        Group {
            if m.stacked {
                VStack(alignment: .leading, spacing: stage.px(m.fit.gap)) {
                    HStack(spacing: stage.px(30)) { cover(m.cover); name(m) }
                    rows(m)
                }
            } else {
                HStack(spacing: stage.px(Self.beside)) {
                    cover(m.cover)
                    VStack(alignment: .leading, spacing: stage.px(m.fit.gap)) { name(m); rows(m) }
                }
            }
        }
        .padding(stage.px(m.fit.padding))
        .frame(width: stage.px(m.card))
        // The service's answer can close the way that has the focus: the next one that is open takes it before a press can reach the page behind
        .onChange(of: ways.filter(\.open).map(\.id)) { _, open in
            guard let focused = sheet.focus.focused as? String, !open.contains(where: { XboxCloudSheetIDs.way($0) == focused }) else { return }
            sheet.focus.focus(XboxCloudSheetIDs.way(CloudWay.next(ways).id))
        }
    }

    private func name(_ m: Measures) -> some View {
        // The room over the name is measured to its capitals: the font's own above them does not count as padding
        let font = DelosFonts.unboundedFont(stage.tpx(m.title)), over = m.stacked ? 0 : CTFontGetAscent(font) - CTFontGetCapHeight(font)
        return Text(game.name).font(DelosFonts.unbounded(stage.tpx(m.title), .semibold)).foregroundStyle(colors.text.color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .padding(.top, -over).frame(maxWidth: .infinity, alignment: .leading).staggerEntrance(index: 0, base: Motion.menuDelay).modifier(CloudCardFade(shown: sheet.shown))
    }

    @ViewBuilder private func rows(_ m: Measures) -> some View {
        let content = Double(ways.count) * m.row + Double(ways.count - 1) * m.fit.gap
        let list = VStack(spacing: stage.px(m.fit.gap)) {
            ForEach(Array(zip(ways, texts).enumerated()), id: \.element.0.id) { i, pair in row(pair.0, pair.1, m, i) }
        }
        Group {
            if content <= m.room + 1 { list } else {
                FocusScroll(axis: .vertical, fades: FadeEdges(46), outset: 60, dissolves: .items) { list }.frame(height: stage.px(max(m.room, m.row)))
            }
        }
        .modifier(CloudCardFade(shown: sheet.shown))
    }

    @ViewBuilder private func row(_ way: CloudWay, _ text: WayText, _ m: Measures, _ index: Int) -> some View {
        let busy = sheet.busy && way.console == nil, asks = asking && way.console == nil
        Group {
            if way.open {
                FocusItem(id: XboxCloudSheetIDs.way(way.id), model: sheet.focus, clickCue: nil, action: { onWay(way) }) { focused in
                    CloudWayRow(way: way, text: text, asking: asks, busy: busy, fit: m.fit, height: m.row, focused: focused)
                }
            } else {
                CloudWayRow(way: way, text: text, asking: asks, busy: busy, fit: m.fit, height: m.row, focused: false)
            }
        }
        .edgeDissolveItem()
        // Apple TV's focus engine passes over what is not seen yet: the rows come with the card
        .staggerEntrance(index: LightLook.on ? nil : 1 + index, base: Motion.menuDelay)
    }
}

/// The card's content comes and goes with it.
struct CloudCardFade: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).animation(LightLook.on ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: (shown ? 300 : Motion.exit) / 1000), value: shown)
    }
}

private struct CloudWayRow: View {
    let way: CloudWay
    let text: WayText
    let asking: Bool, busy: Bool
    let fit: CloudWaysFit
    let height: Double
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.pressed) private var pressed
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(26), style: .continuous), ink = way.open ? colors.text : colors.text2
        // A finger needs no light where it is
        let lit = focused && ControllerGlyphs.shared.kind != .touch
        HStack(spacing: stage.px(22)) {
            Circle().fill((way.open ? colors.fill.opacity(colors.dark ? 0.34 : 0.14) : colors.text.opacity(0.1)).color)
                .overlay {
                    if busy { RingSpinner(size: 30) } else {
                        SymbolView(symbol: way.console == nil ? Symbols.cloud : Symbols.xboxMark, size: fit.low ? 28 : 34, color: way.open ? colors.accentText : colors.text2, filled: way.console == nil)
                    }
                }
                .frame(width: stage.px(fit.disc), height: stage.px(fit.disc))
            if fit.stack {
                VStack(alignment: .leading, spacing: stage.px(4)) { label(ink); facts(ink, .leading) }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                label(ink).frame(maxWidth: .infinity, alignment: .leading)
                facts(ink, .trailing).layoutPriority(1)
            }
        }
        .padding(.leading, stage.px(fit.low ? 14 : 20)).padding(.trailing, stage.px(fit.low ? 24 : 26)).padding(.vertical, stage.px(fit.low ? 8 : 14))
        .frame(maxWidth: .infinity, minHeight: stage.px(height))
        .background {
            ZStack {
                shape.fill(colors.text.opacity(0.05).color)
                ZStack {
                    shape.fill(colors.fill.opacity(0.34).color).opacity(lit ? 1 : 0)
                    FocusBorder(corner: stage.px(26), band: 4, drops: Mercury.letter, shown: lit)
                }
                .animation(LightLook.on || reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: lit)
            }
        }
        .contentShape(shape)
        .scaleEffect(pressed ? 0.985 : 1)
        .animation(.focusScale(pressed: pressed, reduced: reduced), value: pressed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([text.title, text.first, text.second].compactMap(\.self).joined(separator: ", "))
    }

    private func label(_ ink: RGBA) -> some View {
        Text(text.title).font(DelosFonts.figtree(stage.tpx(WayStyle.label), .semibold)).foregroundStyle(ink.color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    private func second(_ words: String) -> some View {
        Text(words).font(DelosFonts.figtree(stage.tpx(WayStyle.second))).monospacedDigit().foregroundStyle(colors.text2.color)
    }

    @ViewBuilder private func facts(_ ink: RGBA, _ side: HorizontalAlignment) -> some View {
        let tint = text.warn ? StatusColors.warnText(colors.dark) : ink
        let first = text.first.map { Text($0).font(DelosFonts.figtree(stage.tpx(WayStyle.first), .semibold)).monospacedDigit().foregroundStyle(tint.color).lineLimit(1) }
        if fit.low {
            let sinks = stage.px(2)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if asking { RingSpinner(size: 24).alignmentGuide(.firstTextBaseline) { $0[.bottom] - sinks } }
                first
                if let words = text.second { second(text.first != nil || asking ? " · \(words)" : words).lineLimit(1).layoutPriority(1) }
            }
        } else {
            VStack(alignment: side, spacing: stage.px(4)) {
                if asking { RingSpinner(size: 24).frame(height: stage.px(31)) }
                first
                if let words = text.second { second(words).lineLimit(2).multilineTextAlignment(side == .trailing ? .trailing : .leading).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

/// The ways to play as buttons with what is to know under each (docs/DESIGN_SYSTEM.md, "Cloud or console"; `XboxCloudInfo.kt · WayButtons`). A button says
/// what it does, the line under it on which console. The form is chosen for every answer a console can give, so nothing moves when it comes.
struct CloudWayButtons: View {
    let ways: [CloudWay]
    let texts: [WayText]
    let account: XboxAccountState
    let session: OverviewSession
    let id: (CloudWay) -> String
    let lead: String
    let column: Double
    let active: Bool
    let ring: Namespace.ID
    let onWay: @MainActor (CloudWay) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// How wide each button and its fact are, whatever a console answers.
    static func widths(_ ways: [CloudWay], _ texts: [WayText], _ account: XboxAccountState, _ stage: Stage) -> [(button: Double, fact: Double)] {
        zip(ways, texts).map { way, text in
            let other = way.console == nil ? WayText(text.title, L("xbox_cloud_queue", 120), text.second) : WayText(way.turned, account, .unknown, nil, nil)
            let both = [text, other]
            // The button's paddings, its symbol and the gap after it
            return ((both.map { WayStyle.width($0.title, WayStyle.button, 700, stage) }.max() ?? 0) + 2 * 54 + 32 + 14, both.map { WayStyle.width($0.line, WayStyle.second, 400, stage) }.max() ?? 0)
        }
    }

    var body: some View {
        let widths = Self.widths(ways, texts, account, stage), form = WaysForm.of(widths.map(\.button), widths.map(\.fact), column), widest = widths.map(\.button).max() ?? 0
        let arrange = form == .row ? AnyLayout(HStackLayout(alignment: .top, spacing: stage.px(WaysForm.gap))) : AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(form == .under ? 54 : 37)))
        // Under its button a fact stands clearly closer to it than to the next one (owner's review, 2026-12-29)
        let each = form == .beside ? AnyLayout(HStackLayout(spacing: stage.px(WaysForm.factBeside))) : AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(form == .under ? 18 : 38)))
        arrange {
            ForEach(Array(zip(ways, texts)), id: \.0.id) { way, text in
                each {
                    // Beside their buttons the facts begin on one line
                    button(way, text).fixedSize().frame(minWidth: form == .beside ? stage.px(widest) : nil, alignment: .leading)
                    Text(text.line).font(DelosFonts.figtree(stage.tpx(WayStyle.second))).monospacedDigit()
                        .foregroundStyle((text.warn ? StatusColors.warnText(colors.dark) : colors.text2).color)
                        .lineLimit(form == .under ? 2 : 1).fixedSize(horizontal: false, vertical: true).padding(.leading, form == .beside ? 0 : stage.px(WaysForm.factInset))
                }
            }
        }
        .padding(.top, stage.px(14))
        // The facts belong to their buttons: what follows stands clearly further from them
        .padding(.bottom, stage.px(form == .beside ? 14 : 44))
    }

    @ViewBuilder private func button(_ way: CloudWay, _ text: WayText) -> some View {
        let icon = way.console == nil ? Symbols.cloud : Symbols.xboxMark, name = id(way)
        if way.open {
            OverviewButton(id: name, focus: session.focus, icon: icon, label: text.title, primary: name == lead, active: active, ringNamespace: ring) { onWay(way) }
        } else {
            // It stays in its place, quiet and without the focus
            HStack(spacing: stage.px(14)) {
                SymbolView(symbol: icon, size: 32, color: colors.text)
                Text(text.title).font(DelosFonts.figtree(stage.tpx(WayStyle.button), .bold)).foregroundStyle(colors.text.color).lineLimit(1)
            }
            .padding(.horizontal, stage.px(54))
            .frame(height: stage.px(OverviewSpacing.buttonHeight))
            .background { GlassShape(Capsule(), tint: colors.surface).overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
            .opacity(0.5)
        }
    }
}
#endif
