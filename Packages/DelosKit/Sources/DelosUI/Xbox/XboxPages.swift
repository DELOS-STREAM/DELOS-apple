#if DELOS_XBOX
import DelosInput
import DelosXbox
import SwiftUI

/// What the player signs in for: it leads on to the account's consoles, or straight back to the start screen with its card.
public enum XboxWant: Hashable, Sendable { case console, cloud }

/// The pages of the XBOX side (``Screen/xbox(_:)``; `XboxPages.kt`).
public enum XboxStep: Hashable, Sendable {
    /// What signing in means, before anything is asked for.
    case notice(XboxWant)
    /// The code to approve on another device, and how that ended.
    case code(XboxWant)
    /// The account's consoles, to put on the start screen.
    case consoles
    /// A start that failed or a stream that ended by itself; [console]: which one, [details]: the technical line; [target]: what it wanted to start
    /// (``DelosXbox/XboxTarget``), for another try; nil: nothing was started.
    case problem(XboxProblemPage, console: String, details: String?, target: String? = nil)
}

/// The pages' numbers (`XboxPages.kt · PageSize`), stage px.
private enum PageSize {
    static let disc = 140.0, discLeast = 96.0
    static let facts = 1360.0, factsBeside = 1200.0
    /// On the lowest stages narrower columns are better than a page that scrolls.
    static let factsBesideTight = 920.0
    static let factDisc = 64.0
    /// The code carries its own quiet zone, so the whole card is the code's.
    static let qr = 360.0, qrLow = 280.0, qrLeast = 220.0
    static let steps = 900.0, stepsLeast = 560.0
    /// In iPhone Duo's tent: under the code its steps would need scrolling.
    static let stepsLeastTent = 500.0
    /// The narrowest steps card whose code stands under the steps' texts; narrower, it starts at the numbers.
    static let stepsIndent = 660.0
    static let cardsGap = 56.0
    static let code = 60.0, codeSmall = 56.0
    /// Between the blocks of a page, and the least of it.
    static let gap = 44.0, gapLeast = 28.0
    static let stepLine = 42.0
    /// Under this height a page leaves out what is only an explanation, and its panels stand tighter.
    static let lowStage = 900.0
    /// Under this height the code's steps stand as tight as they can, so that the page still needs no scrolling.
    static let tightStage = 800.0
    /// The least air inside a card (`FocusSpacing.AIR`).
    static let air = FocusSpacing.air
    static let problemFace = 200.0
    /// The furthest a page makes its blocks smaller.
    static let shrinkMost = 140.0
}

struct XboxPages: View {
    nonisolated static let first = "xbox-page-first", second = "xbox-page-second", copy = "xbox-page-copy"
    let step: XboxStep
    let focus: FocusModel
    let actions: ShellActions
    @Environment(XboxWorld.self) private var xbox: XboxWorld?
    @Environment(ShellSide.self) private var side: ShellSide?

    var body: some View {
        Group {
            if let xbox {
                switch step {
                case .notice(let want): XboxNoticePage(want: want, focus: focus, actions: actions)
                case .code(let want): XboxCodePage(want: want, xbox: xbox, focus: focus, actions: actions)
                case .consoles: XboxConsolesPage(xbox: xbox, focus: focus, actions: actions)
                case .problem(let problem, let console, let details, let target):
                    XboxProblemView(problem: problem, console: console, details: details, target: target, xbox: xbox, focus: focus, actions: actions)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { side?.active = .xbox }
    }
}

/// A page of the side: centred, its blocks as far apart as the area allows. What does not fit makes the blocks smaller step by step ([content] is given
/// how much the page has to give, Android `LocalCenterShrink`); it scrolls only where not even the least sizes fit.
private struct Page<Content: View>: View {
    @ViewBuilder let content: (Double) -> Content
    @Environment(\.stage) private var stage

    private static var steps: [Double] { [0, 20, 44, 72, 100, PageSize.shrinkMost] }

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(Self.steps, id: \.self) { over in
                VStack(spacing: stage.px(over == 0 ? CenterColumnLayout.gap(PageSize.gap, min: PageSize.gapLeast, stage) : PageSize.gapLeast)) { content(over) }
                    .compactVariant(stage, pad: 0)
            }
            CenterColumn(gap: PageSize.gapLeast, minGap: PageSize.gapLeast) { content(Self.steps.last!) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The two steps to a console, over the pages that lead there: a filled disc for the current one, a tick for a done one.
private struct StepLine: View {
    let current: Int
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(28)) {
            ForEach(Array([L("xbox_step_sign_in"), L("xbox_step_console")].enumerated()), id: \.offset) { i, label in
                let on = i + 1 == current, done = i + 1 < current
                HStack(spacing: stage.px(12)) {
                    NumberDisc(number: i + 1, side: PageSize.stepLine, look: on ? .on : done ? .done : .next)
                    Text(label).font(DelosFonts.figtree(stage.tpx(23)))
                        .foregroundStyle((on ? colors.text : done ? colors.accentText : colors.text3).color).fixedSize()
                }
            }
        }
        .staggerEntrance(index: 0)
    }
}

private struct NumberDisc: View {
    enum Look { case on, done, next }
    let number: Int
    let side: Double
    var look = Look.on
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack {
            if look == .on { Circle().fill(colors.fill.color) } else {
                Circle().fill(colors.surface.color).overlay(Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1.5)))
            }
            if look == .done { SymbolView(symbol: Symbols.check, size: 24, color: colors.accentText) } else {
                Text(verbatim: "\(number)").font(DelosFonts.figtree(stage.tpx(22), .bold)).foregroundStyle((look == .on ? colors.onFill : colors.text2).color)
            }
        }
        .frame(width: stage.px(side), height: stage.px(side))
    }
}

/// The pages' two actions, breathing apart; the first takes the focus.
private struct Actions: View {
    let focus: FocusModel
    let primary: String
    let icon: String
    var isPrimary = true
    let onPrimary: @MainActor () -> Void
    /// Copies the sign-in code; nil: nothing to copy.
    var onCopy: (@MainActor () -> Void)?
    let onBack: @MainActor () -> Void
    @Environment(\.stage) private var stage

    var body: some View {
        Group {
            if let onCopy {
                // iPhone Duo's narrow columns have no room for three, and a second row would push the page into scrolling; the address there
                // still opens the page with the code in it
                ViewThatFits(in: .horizontal) {
                    row { main; copy(onCopy); back }
                    row { main; back }
                }
            } else {
                row { main; back }
            }
        }
        .staggerEntrance(index: 4)
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        FocusRow(gap: stage.compact ? Compact.buttonGap : 24, content: content)
    }

    private var main: some View {
        FocusItem(id: XboxPages.first, model: focus, action: onPrimary) { PillButton(label: primary, icon: icon, primary: isPrimary, focused: $0) }
    }

    private func copy(_ action: @escaping @MainActor () -> Void) -> some View {
        FocusItem(id: XboxPages.copy, model: focus, action: action) { PillButton(label: L("sign_in_code_copy"), icon: Symbols.copySummary, focused: $0) }
    }

    private var back: some View {
        FocusItem(id: XboxPages.second, model: focus, clickCue: .back, action: onBack) { PillButton(label: L("shell_hint_back"), icon: Symbols.arrowBack, focused: $0) }
    }
}

/// A page that says one thing: its glyph in a disc, the heading, the text and two actions.
private struct MessagePage: View {
    let icon: String
    let title: String
    let text: String
    let action: String
    let actionIcon: String
    let focus: FocusModel
    let onAction: @MainActor () -> Void
    let onBack: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Page { over in
            let side = max(PageSize.disc - over, PageSize.discLeast)
            ZStack {
                Circle().fill(colors.faceFill.color).overlay(Circle().strokeBorder(colors.faceLine.color, lineWidth: stage.px(2)))
                SymbolView(symbol: icon, size: side * 0.54, color: colors.accentText, filled: true)
            }
            .frame(width: stage.px(side), height: stage.px(side))
            .staggerEntrance(index: 0)
            Heading(title: title, sub: text, small: true).staggerEntrance(index: 1)
            Actions(focus: focus, primary: action, icon: actionIcon, onPrimary: onAction, onBack: onBack)
        }
        .onAppear { focus.focus(XboxPages.first) }
    }
}

// MARK: The notice

private struct XboxNoticePage: View {
    let want: XboxWant
    let focus: FocusModel
    let actions: ShellActions
    @Environment(\.stage) private var stage

    var body: some View {
        // A low stage (a phone) leaves the note under the heading out: the panel says what counts
        let low = stage.height < PageSize.lowStage
        Page { over in
            // What the page overflows goes in this order: the step line, the note, the panel's air (L12); the panel itself says what counts
            if want == .console, over == 0 { StepLine(current: 1) }
            Heading(title: L("xbox_sign_in_title"), sub: low || over > PageSize.stepLine + PageSize.gapLeast ? nil : note, small: true).staggerEntrance(index: 1)
            FactsPanel(low: low || over > 0)
            Actions(focus: focus, primary: L("xbox_continue"), icon: Symbols.check, onPrimary: {
                go { actions.navigator.push(.xbox(.code(want)), focus: XboxPages.first) }
            }, onBack: { go { actions.navigator.back() } })
        }
        .onAppear { focus.focus(XboxPages.first) }
    }

    private var note: String {
        #if DELOS_XBOX_CLOUD
        if want == .cloud { return L("xbox_sign_in_note_cloud") }
        #endif
        return L("xbox_sign_in_note_console")
    }
}

private extension Stage {
    /// What stands between the bar's ends.
    var pageWidth: Double {
        let sides = CenterColumnLayout.sides(self)
        return min(width - StatusBarLayout.edge(safe: safe.leading) - StatusBarLayout.edge(safe: safe.trailing), width - sides.left - sides.right)
    }
}

/// What signing in means: the password stays with Microsoft, the account is the player's risk. Two columns, or stacked where they would be narrow.
private struct FactsPanel: View {
    let low: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let width = min(PageSize.facts, stage.pageWidth)
        let shape = RoundedRectangle(cornerRadius: stage.px(34)), line = colors.line.color
        let password = fact(Symbols.public, colors.accent2Text, L("xbox_fact_password"), L("xbox_fact_password_text"))
        let risk = fact(Symbols.warning, StatusColors.warnText(colors.dark), L("xbox_fact_risk"), L("xbox_fact_risk_text"))
        Group {
            if width >= (stage.height < PageSize.tightStage ? PageSize.factsBesideTight : PageSize.factsBeside) {
                HStack(alignment: .top, spacing: 0) {
                    password
                    Rectangle().fill(line).frame(width: stage.px(1)).frame(maxHeight: .infinity)
                    risk
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    password
                    Rectangle().fill(line).frame(height: stage.px(1))
                    risk
                }
            }
        }
        .frame(width: stage.px(width))
        .background { GlassShape(shape, tint: colors.surface2, role: .panel).overlay(shape.strokeBorder(line, lineWidth: stage.px(1))) }
        .staggerEntrance(index: 2)
    }

    private func fact(_ icon: String, _ ink: RGBA, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: stage.px(PageSize.air)) {
            SymbolView(symbol: icon, size: 34, color: ink, filled: true)
                .frame(width: stage.px(PageSize.factDisc), height: stage.px(PageSize.factDisc))
                .background(Circle().fill(ink.opacity(0.13).color))
            VStack(alignment: .leading, spacing: stage.px(6)) {
                Text(title).font(DelosFonts.figtree(stage.tpx(26), .semibold)).foregroundStyle(colors.text.color)
                Text(text).font(DelosFonts.figtree(stage.tpx(low ? 22 : 24))).foregroundStyle(colors.text2.color).lineSpacing(stage.tpx(low ? 22 : 24) * 0.2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(stage.px(low ? PageSize.air : 36))
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: The code

private struct XboxCodePage: View {
    let want: XboxWant
    let xbox: XboxWorld
    let focus: FocusModel
    let actions: ShellActions
    @State private var asked = false

    var body: some View {
        let account = xbox.source.account
        Group {
            switch account.signIn {
            case .expired:
                message(Symbols.timer, L("xbox_code_expired_title"), L("xbox_code_expired"), L("xbox_code_new"))
            case .refused:
                message(Symbols.warning, L("xbox_sign_in_refused_title"), L("xbox_sign_in_refused"), L("stream_result_try_again"))
            case .failed:
                message(Symbols.wifiOff, L("xbox_sign_in_failed_title"), L("xbox_sign_in_failed"), L("stream_result_try_again"))
            case .idle, .asking, .finishing:
                CodeCards(want: want, code: nil, fixed: xbox.preview, focus: focus, onNew: renew, onCopy: copy, onBack: back)
            case .waiting(let code):
                CodeCards(want: want, code: code, fixed: xbox.preview, focus: focus, onNew: renew, onCopy: copy, onBack: back)
            }
        }
        // The sign-in lives as long as this page; one that was approved goes on
        .onAppear { if account.signIn == .idle { xbox.source.signIn() } }
        .onDisappear { xbox.source.cancelSignIn() }
        .onChange(of: account.signIn, initial: true) { _, now in
            if now != .idle { asked = true } else if asked, xbox.source.account.signedIn == true {
                // Straight to what he signed in for
                if xbox.offersCloud { xbox.cloud = want == .cloud }
                go { actions.navigator.toStart(then: want == .console ? .xbox(.consoles) : nil) }
            }
        }
    }

    private func message(_ icon: String, _ title: String, _ text: String, _ action: String) -> some View {
        MessagePage(icon: icon, title: title, text: text, action: action, actionIcon: Symbols.refresh, focus: focus, onAction: { xbox.source.signIn() }, onBack: back)
    }

    private func renew() {
        // Approved while the button was pressed: there is nothing to ask for any more
        guard xbox.source.account.signIn != .finishing else { return }
        xbox.source.signIn()
        actions.toasts.show(L("xbox_code_new_toast"), icon: Symbols.refresh)
    }

    /// For the player who signs in on this very device: the letters as he would type them.
    private func copy(_ code: XboxDeviceCode) {
        DiagnosticsExport.copy(codeHalves(code.userCode).joined())
        actions.toasts.show(L("sign_in_code_copied"), icon: Symbols.checkCircle)
    }

    private func back() { go { actions.navigator.back() } }
}

/// The code: a QR card for the phone beside the steps, the letters to type and how long they are good for. Without one yet the same page waits.
private struct CodeCards: View {
    let want: XboxWant
    let code: XboxDeviceCode?
    let fixed: Bool
    let focus: FocusModel
    let onNew: @MainActor () -> Void
    let onCopy: @MainActor (XboxDeviceCode) -> Void
    let onBack: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @State private var stepsHeight = 0.0

    var body: some View {
        let low = stage.height < PageSize.lowStage, width = stage.pageWidth
        Page { over in
            if want == .console, !low, over == 0 { StepLine(current: 1) }
            // The tent has no room for the title beside what the steps say themselves
            if duo?.pose != .tent || over < PageSize.shrinkMost { Heading(title: L("xbox_code_title"), small: true).staggerEntrance(index: 1) }
            let qr = max((low ? PageSize.qrLow : PageSize.qr) - over, PageSize.qrLeast)
            let beside = width - qr - PageSize.cardsGap
            if beside >= (duo?.pose == .tent ? PageSize.stepsLeastTent : PageSize.stepsLeast) {
                HStack(spacing: stage.px(PageSize.cardsGap)) {
                    // Both cards are as tall as the taller one
                    card(max(qr, min(stepsHeight, qr + PageSize.gapLeast)))
                    CodeSteps(code: code, fixed: fixed, width: min(PageSize.steps, beside), low: low, height: qr)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { stepsHeight = $0 / stage.scale }
                }
            } else {
                VStack(spacing: stage.px(PageSize.gapLeast)) {
                    card(qr)
                    CodeSteps(code: code, fixed: fixed, width: min(PageSize.steps, width), low: low)
                }
            }
            Actions(focus: focus, primary: L("xbox_code_new"), icon: Symbols.refresh, isPrimary: false, onPrimary: onNew, onCopy: copying, onBack: onBack)
        }
        .onAppear { focus.focus(XboxPages.first) }
    }

    /// Nothing to copy before there is a code, and nowhere to paste it on an Apple TV.
    private var copying: (@MainActor () -> Void)? {
        guard let code, DiagnosticsExport.canHandOver else { return nil }
        return { onCopy(code) }
    }

    private func card(_ side: Double) -> some View {
        // The light card needs its edge on the light look's background
        PhoneKeyQRCard(url: code?.qr, active: code != nil, size: side, pad: 0)
            .overlay(RoundedRectangle(cornerRadius: stage.px(32), style: .continuous).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            .staggerEntrance(index: 2)
    }
}

private struct CodeSteps: View {
    let code: XboxDeviceCode?
    let fixed: Bool
    let width: Double
    let low: Bool
    /// The least height, beside the code.
    var height = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let tight = stage.height < PageSize.tightStage
        let shape = RoundedRectangle(cornerRadius: stage.px(32)), font = DelosFonts.figtree(stage.tpx(24))
        VStack(alignment: .leading, spacing: stage.px(tight ? 8 : low ? 14 : 26)) {
            step(1, scan, tight)
            step(2, Text(L("xbox_code_enter")), tight)
            HStack(spacing: stage.px(36)) {
                ForEach(Array((code.map { codeHalves($0.userCode) } ?? [" "]).enumerated()), id: \.offset) { _, half in
                    Text(verbatim: half).font(DelosFonts.unbounded(stage.tpx(low || width < PageSize.steps ? PageSize.codeSmall : PageSize.code)))
                        .tracking(stage.tpx(PageSize.codeSmall) * 0.08).foregroundStyle(colors.text.color).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .padding(.leading, stage.px(width < PageSize.stepsIndent ? 0 : 64))
            // Read out letter by letter
            .accessibilityElement()
            .accessibilityLabel(code.map { codeHalves($0.userCode).joined().map(String.init).joined(separator: " ") } ?? "")
            HStack(spacing: stage.px(14)) {
                Spinner()
                Text(L(code == nil ? "xbox_code_asking" : "xbox_code_waiting")).font(font).foregroundStyle(colors.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let code { TimeLeft(code: code, fixed: fixed) }
            }
        }
        .padding(.horizontal, stage.px(width < PageSize.steps ? 36 : 52))
        .padding(.vertical, stage.px(tight ? 16 : low ? PageSize.air : 44))
        .frame(width: stage.px(width), alignment: .leading)
        .frame(minHeight: stage.px(height))
        .background { GlassShape(shape, tint: colors.surface2, role: .panel).overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
        .staggerEntrance(index: 3)
    }

    /// The address stands out in every language, wherever the sentence has it, never broken after its slash (a word joiner). It opens the
    /// page that already holds the code, where the device has a browser.
    private var scan: some View {
        let address = L("xbox_link_address").replacing("/", with: "/\u{2060}")
        var text = AttributedString(L("xbox_code_scan", address))
        if let at = text.range(of: address) {
            text[at].foregroundColor = colors.accent2Text.color
            text[at].font = DelosFonts.figtree(stage.tpx(24), .semibold)
            if DiagnosticsExport.canHandOver, let code { text[at].link = signInPage(code) }
        }
        return Text(text).tint(colors.accent2Text.color)
    }

    private func step(_ number: Int, _ text: some View, _ tight: Bool) -> some View {
        HStack(spacing: stage.px(20)) {
            NumberDisc(number: number, side: tight ? 38 : 44)
            text.font(DelosFonts.figtree(stage.tpx(24))).foregroundStyle(colors.text.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct TimeLeft: View {
    let code: XboxDeviceCode
    let fixed: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        TimelineView(.periodic(from: .now, by: fixed ? 3600 : 1)) { _ in
            Text(L("xbox_code_valid", codeTime(code.secondsLeft)))
                .font(DelosFonts.figtree(stage.tpx(24), .semibold).monospacedDigit()).foregroundStyle(colors.text2.color).lineLimit(1).fixedSize()
        }
    }
}

// MARK: The consoles

/// The account's consoles; choosing one puts it on the start screen.
private struct XboxConsolesPage: View {
    let xbox: XboxWorld
    let focus: FocusModel
    let actions: ShellActions

    var body: some View {
        Group {
            switch XboxListPage.of(xbox.source.account) {
            case .none:
                MessagePage(icon: Symbols.search, title: L("xbox_consoles_none_title"), text: L("xbox_consoles_none"), action: L("xbox_consoles_again"),
                            actionIcon: Symbols.refresh, focus: focus, onAction: { xbox.source.refresh(all: true) }, onBack: { go { actions.navigator.back() } })
            case .consoles(let consoles): ConsoleList(listed: consoles.map { $0.named(xbox.source.kept) }, account: xbox.source.account, focus: focus, actions: actions, onPick: pick)
            case .failed(let problem):
                XboxProblemView(problem: problem, console: "", details: nil, xbox: xbox, focus: focus, actions: actions, onRetry: { xbox.source.refresh(all: true) })
            case .searching: ConsoleList(listed: nil, account: xbox.source.account, focus: focus, actions: actions) { _ in }
            }
        }
        .onAppear { if xbox.source.account.listed == nil || !xbox.source.account.loading { xbox.source.refresh(all: false) } }
    }

    private func pick(_ console: XboxConsole) {
        xbox.source.add(console)
        actions.startFocusMemory.lastXbox = XboxStartFocus.console(console.id)
        #if DELOS_XBOX_CLOUD
        xbox.pick(false, focus)
        #endif
        go { actions.navigator.toStart() }
        actions.toasts.show(L("xbox_added", console.name), icon: Symbols.checkCircle, kind: .success)
    }
}

/// [listed] nil: still searching, with ghosts in the circles' places and nothing to focus.
private struct ConsoleList: View {
    let listed: [XboxConsole]?
    let account: XboxAccountState
    let focus: FocusModel
    let actions: ShellActions
    let onPick: @MainActor (XboxConsole) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    var body: some View {
        // Where Apple's low stages are iPhones the texts stand beside the circles; iPhone Duo's columns are narrow, there they stand under them
        let low = stage.height < PageSize.lowStage && duo == nil
        Page { over in
            // What the page overflows: the circles get smaller, then the step line goes (L12)
            let full = low ? StartFit.smallCircle : stage.compact ? CircleRowLayout.circle : CircleRowLayout.bigCircle
            let side = max(full - over, min(StartFit.smallCircle, full))
            if over <= full - side { StepLine(current: 2) }
            Heading(title: L(listed == nil ? "xbox_consoles_searching_title" : "xbox_consoles_title"),
                    sub: L(listed == nil ? "xbox_consoles_searching_note" : "xbox_consoles_note"), small: true).staggerEntrance(index: 1)
            if let listed {
                CircleRow(beside: low ? side : nil, side: side, item: duo == nil ? nil : CircleRowLayout.itemWidth) {
                    ForEach(Array(listed.enumerated()), id: \.element.id) { index, console in
                        let entry = xboxListed(console)
                        FocusItem(id: XboxStartFocus.console(console.id), model: focus, action: { onPick(console) }) { focused in
                            CircleItem(icon: xboxIcon(console.type), label: console.name, element: console.id, meta: entry.model,
                                       labelGap: CircleRowLayout.labelGap(side), beside: low, scale: side / CircleRowLayout.bigCircle,
                                       status: XboxLine.of(entry, account).status(colors), iconAlpha: glyphAlpha(entry.status), focused: focused)
                        }
                        .staggerEntrance(index: min(index + 2, Motion.staggerCap))
                    }
                }
                .environment(\.circlesInOneRow, true)
                if !low {
                    Text(L("xbox_consoles_missing")).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text3.color)
                        .lineSpacing(stage.tpx(20) * 0.2).multilineTextAlignment(.center).frame(maxWidth: stage.px(min(1000, stage.pageWidth)))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .top, spacing: stage.px(CircleRowLayout.gap)) {
                    ForEach(0..<3, id: \.self) { _ in XboxGhostCircle(side: side, beside: low) }
                }
                HStack(spacing: stage.px(18)) {
                    Spinner()
                    Text(L("xbox_consoles_searching")).font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
                }
            }
        }
        .onChange(of: listed == nil, initial: true) { _, searching in actions.navigator.setHints(ScreenHints(searching: searching), from: focus) }
        // The focused console can leave the account's list while the page is open: the first one takes the focus then
        .onChange(of: listed?.map(\.id), initial: true) { before, ids in
            guard let ids, let first = ids.first else { return }
            // As the page opens the focus begins on the first one
            if let before, before != ids, let now = focus.focused as? String, ids.contains(where: { XboxStartFocus.console($0) == now }) { return }
            focus.focus(XboxStartFocus.console(first))
        }
    }
}

// MARK: A problem

/// A start that failed or a stream that ended by itself, on the stream result's page (``ResultColumn``); [onRetry]: another way to try again.
private struct XboxProblemView: View {
    let problem: XboxProblemPage
    let console: String
    let details: String?
    var target: String?
    let xbox: XboxWorld
    let focus: FocusModel
    let actions: ShellActions
    var onRetry: (@MainActor () -> Void)?
    @Environment(\.xboxLauncher) private var launcher

    var body: some View {
        let action = problem.action
        ResultColumn(page: ResultPage(title: problem.title, sentence: problem.text(console), details: details, retry: action.label, retryIcon: action.icon,
                                      back: L("ps_back_to_start"), backIcon: Symbols.arrowBack, face: problem.face, faceSize: PageSize.problemFace),
                     focus: focus, onRetry: again, onBack: { go { actions.navigator.toStart() } })
            .onAppear { focus.focus(ResultFocus.retry) }
    }

    private func again() {
        if problem != .signIn, let onRetry { onRetry() } else { XboxHandOver.again(problem, target, console, xbox, launcher, actions) }
    }
}
#endif
