import DelosCore
import DelosData
import DelosPlayStation
import Observation
import SwiftUI

/// The PlayStation pairing flow, and ``Step/internetSignIn``: internet play's sign-in from the PlayStation settings, the same
/// sign-in screen without the steps, so every PSN sign-in in DELOS opens the same way (PsPairStep.InternetSignIn of DELOS for
/// Android).
@MainActor @Observable final class PlayStationPairing {
    enum Step { case find, account, pin, done, internetSignIn }
    var step: Step = .find
    var hosts: [PSHost] = []
    var selected: PSHost?
    var pairedConsole: PSConsoleRecord?
    var busy = false
    var error: String?
    /// The local network could not be searched (the system refused it, there is none, or it is too large to ask every address).
    private(set) var searchFailed = false
    var pin = ""
    var showSignIn = false
    var address = ""
    var manualAccount = ""
    /// The client duid Sony's page is opened with when the sign-in keeps the PSN tokens for internet play; nil for pairing's
    /// plain sign-in.
    private(set) var duid: String?
    /// Internet play's sign-in ended: whether its tokens were kept (the settings' toast).
    var internetKept: ((Bool) -> Void)?
    /// Pairing's "Also play over the internet" box (``PlayStationPairInternet``): ticked, the sign-in keeps the PSN tokens.
    var internetTicked = false
    /// The sign-in of a ticked box ended: whether its tokens were kept (the toast; pairing goes on either way).
    var pairingInternetKept: ((Bool) -> Void)?
    private var work: Task<Void, Never>?
    /// The searches, of one typed address and of the local network; tests put their own in.
    private let searchAddress: @Sendable (String) async throws -> [PSHost]
    private let searchNetwork: @Sendable () async throws -> [PSHost]
    init(step: Step = .find, searchAddress: @escaping @Sendable (String) async throws -> [PSHost] = { try await PSDiscovery().search(target: $0) },
         searchNetwork: @escaping @Sendable () async throws -> [PSHost] = { try await PSDiscovery().searchLocalNetwork() }) {
        self.step = step
        self.searchAddress = searchAddress
        self.searchNetwork = searchNetwork
    }
    /// The PIN step's entry (``PinEntry``) over the model's typed PIN, its pairing and its failure: typing a digit clears the failure.
    var pinEntry: PinEntry {
        get { PinEntry(pin: pin, busy: busy, error: error) }
        set { pin = newValue.pin; error = newValue.error }
    }
    func cancel() { work?.cancel(); work = nil }
    func back() -> Bool {
        cancel()
        busy = false
        error = nil
        if showSignIn { showSignIn = false; return true }
        switch step {
        case .find, .done, .internetSignIn: return false
        // Another console is picked next: its sign-in starts unticked (Android's sign-in step is a new screen each time)
        case .account: step = .find; internetTicked = false
        case .pin: step = .account; pin = ""
        }
        return true
    }
    /// Opens Sony's page. With internet play on (or for its own sign-in) the sign-in keeps the PSN tokens again, bound to a
    /// new client duid (the account may change); without, it is pairing's plain sign-in.
    func openSignIn(internet: Bool) {
        error = nil
        duid = internet ? PSNAuth.newDUID() : nil
        showSignIn = true
    }
    func search() {
        cancel()
        busy = true; error = nil; searchFailed = false
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        work = Task {
            var found: [PSHost] = []
            if !typed.isEmpty {
                do { found = try await searchAddress(typed) }
                catch is CancellationError { return }
                // As an address that does not answer: the page says that no console did
                catch { DiagLog.w("PlayStation", "search of the typed address failed: \(type(of: error))") }
            }
            do {
                // The broadcast, or where the system refuses it, a search of every address of this device's network
                let network = try await searchNetwork()
                for host in network where !found.contains(where: { $0.address == host.address }) { found.append(host) }
            } catch is CancellationError { return }
            catch {
                DiagLog.w("PlayStation", "search of the local network failed: \(error)")
                searchFailed = true
            }
            guard !Task.isCancelled else { return }
            hosts = found; busy = false
        }
    }
    func signIn(code: String, store: PSConsoleStore) {
        cancel(); busy = true; error = nil; showSignIn = false
        let duid = duid
        let ticked = step == .account && internetTicked
        work = Task {
            do {
                // Pairing never fails for internet play: an answer that cannot keep a sign-in still gives the account id
                let (tokens, id): (PSNTokens?, [UInt8]) = if let duid {
                    try await PSNAuth.signIn(code: code, duid: duid)
                } else {
                    try await (nil, PSAccount().accountID(code: code))
                }
                // Kept tokens turn internet play on; another account without them signs the old one out
                let kept = PSNTokenStore.shared.signedIn(tokens, accountID: id)
                guard !Task.isCancelled else { return }
                store.accountID = PSAccountID.toBase64(id)
                if step == .internetSignIn { busy = false; internetKept?(kept); return }
                if ticked { pairingInternetKept?(kept) }
                step = .pin
            } catch is CancellationError { return }
            catch { self.error = L("ps_sign_in_failed", error.localizedDescription) }
            busy = false
        }
    }
    func register(store: PSConsoleStore) {
        guard pin.count == 8, pin.utf8.allSatisfy({ (48...57).contains($0) }), let number = UInt32(pin),
              let host = selected, let account = store.accountID.flatMap(PSAccountID.fromBase64), !busy else { return }
        cancel(); busy = true; error = nil
        work = Task {
            do {
                let console = try await PSRegistration().register(host: host.address, target: host.target, accountID: account, pin: number)
                guard !Task.isCancelled else { return }
                try store.add(name: console.nickname ?? host.name ?? "PlayStation", address: host.address, console: console, hostID: host.hostID)
                pairedConsole = store.consoles.first { $0.mac == console.mac }
                step = .done
            } catch is CancellationError { return }
            catch { self.error = L("ps_pin_failed", error.localizedDescription); pin = "" }
            busy = false
        }
    }
}

struct PlayStationPairingScreen: View {
    let model: PlayStationPairing
    let focus: FocusModel
    let actions: ShellActions
    let onClose: @MainActor @Sendable () -> Void
    @Environment(PlayStationWorld.self) private var world
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.playStationLauncher) private var launcher
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        Group {
            // The PIN step lays itself out in the content area (PinStepFit); the other steps stand in a centred column
            if model.step == .pin { pinStep } else { column }
        }
        // Sony's page fades in and out over the shell like the rest of DELOS (Motion.fade, Theme.Delos.PsSignIn of DELOS for
        // Android), never a sheet sliding up; the same for every PSN sign-in
        .overlay {
            #if canImport(WebKit) && !os(tvOS)
            if model.showSignIn {
                PlayStationSignIn(duid: model.duid, onCancel: { model.showSignIn = false }) { code in
                    model.signIn(code: code, store: world.store)
                }
                .transition(.opacity)
            }
            #endif
        }
        .animation(.easeInOut(duration: Motion.fade / 1000), value: model.showSignIn)
        .onAppear {
            installInput()
            focus.focus(firstFocus)
            if model.pairingInternetKept == nil {
                model.pairingInternetKept = { [actions] kept in
                    if kept { actions.toasts.show(L("ps_internet_play_on"), icon: Symbols.public, kind: .success) }
                    else { actions.toasts.show(L("ps_internet_play_not_kept"), icon: Symbols.error, kind: .error) }
                }
            }
            #if DEBUG
            if PlayStationPreview.page != nil { return }
            #endif
            if model.step == .find, model.hosts.isEmpty { model.search() }
        }
        .onChange(of: model.step) { _, _ in installInput(); focus.focus(firstFocus) }
        .onChange(of: model.hosts) { _, _ in if model.step == .find { focus.focus(firstFocus) } }
        .onDisappear {
            model.cancel()
            actions.navigator.releaseInput(model)
            if actions.navigator.screenModal === focus { actions.navigator.screenModal = nil }
        }
        // Digits typed on a keyboard go into the boxes too; Delete erases (PinEntry.key)
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard model.step == .pin, let next = model.pinEntry.key(characters: press.characters, delete: press.key == .delete) else { return .ignored }
            model.pinEntry = next
            if next.complete { model.register(store: world.store) }
            return .handled
        }
    }

    @ViewBuilder private var column: some View {
        if model.step == .find && stage.compact {
            // Smaller before scrolling (L12): the column scrolls only when no variant fits
            let variants = PlayStationPairingLayout.findVariants(scale: duo.map { $0.lowCircles ?? 1 } ?? stage.compactScale, wraps: duo != nil) { side in
                duo == nil && PlayStationPairingLayout.besideFits(findTexts, side: side, stage)
            }
            ViewThatFits(in: .vertical) {
                ForEach(variants.indices, id: \.self) {
                    findColumn(variants[$0]).compactVariant(stage, pad: variants[$0].tight ? PlayStationPairingLayout.tightPad : CenterColumnLayout.scrollPad)
                }
                CenterColumn(gap: 40, minGap: FocusSpacing.pillLineGap) { findColumn(variants[variants.count - 1]) }
            }
        } else {
            steppedColumn
        }
    }

    /// The label and the status line of every circle of the find step.
    private var findTexts: [(label: String, meta: String)] {
        model.hosts.map { ($0.name ?? $0.address, L($0.awake ? "ps_find_on" : "ps_find_rest")) } + [(L("ps_search_again"), L("ps_search_meta"))]
    }

    /// The find step's column for a compact [variant].
    private func findColumn(_ variant: PlayStationPairingLayout.FindVariant) -> some View {
        VStack(spacing: stage.px(CenterColumnLayout.gap(40, min: FocusSpacing.pillLineGap, stage))) {
            switch variant.steps {
            case .apart:
                stepper
                find(variant)
            case .close:
                VStack(spacing: stage.px(PlayStationPairingLayout.tightStepsGap)) {
                    stepper
                    findHeading
                }
                find(variant, heading: false)
            case .none:
                find(variant)
            }
            if model.busy { ProgressView().tint(colors.accent.color).duoTravel("busy") }
            if let error = model.error {
                Text(error).foregroundStyle(colors.text2.color).font(DelosFonts.figtree(stage.tpx(22)))
                    .multilineTextAlignment(.center).duoTravel("error", wraps: true, anchor: .top).frame(maxWidth: stage.px(1300))
            }
        }
    }

    private var steppedColumn: some View {
        // Android's CenterColumn (PsScreens.kt): on a short compact stage (an iPhone) what is too tall scrolls instead of
        // squeezing the note to one cut line, as the sign-in step with its internet option did
        CenterColumn(gap: 40, minGap: FocusSpacing.pillLineGap) {
            if model.step == .find || model.step == .account { stepper }
            switch model.step {
            case .find: find(.full)
            case .account: account
            case .pin: EmptyView()
            case .internetSignIn: internetSignIn
            case .done:
                Heading(title: L("ps_paired_title", model.pairedConsole?.name ?? model.selected?.name ?? "PlayStation"), sub: L("ps_paired_note"))
                // Play now and Back to start breathe apart around the focused one, resting at the focus air (Android PsScreens.kt
                // `PsPills.DONE_GAP`, a FocusRow)
                FocusRow(gap: 18) {
                    if let console = model.pairedConsole {
                        FocusItem(id: "ps-play", model: focus, action: {
                            onClose()
                            (launcher ?? PendingPlayStationLauncher(toasts: actions.toasts)).start(console: console)
                        }) { focused in
                            PillButton(label: L("ps_play_now"), icon: Symbols.playArrow, primary: true, focused: focused)
                        }
                        .duoTravel("button-ps-play")
                    }
                    button("ps-done", L("ps_back_to_start"), icon: Symbols.checkCircle, onClose)
                }
            }
            if model.busy { ProgressView().tint(colors.accent.color).duoTravel("busy") }
            if let error = model.error {
                Text(error).foregroundStyle(colors.text2.color).font(DelosFonts.figtree(stage.tpx(22)))
                    .multilineTextAlignment(.center).duoTravel("error", wraps: true, anchor: .top).frame(maxWidth: stage.px(1300))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The column stands in the content area (CenterColumn); the sides keep their margins
        .padding(.horizontal, stage.compact ? 0 : stage.px(72))
    }
    /// Whether Sony's page opens inside DELOS here (WebKit, not tvOS): only then can a sign-in keep the PSN tokens.
    private static var webSignIn: Bool {
        #if canImport(WebKit) && !os(tvOS)
        true
        #else
        false
        #endif
    }
    private var firstFocus: String {
        switch model.step {
        case .find: PlayStationPairingFocus.find(address: model.hosts.first?.address)
        case .account:
            // The saved account is first unless the ticked box hides it (PsScreens.kt SignInPrompt's first focus)
            PlayStationPairingFocus.account(saved: PlayStationPairInternet.saved(world.store.accountID, offered: pairInternetOffered,
                                                                                 ticked: model.internetTicked), webSignIn: Self.webSignIn)
        case .pin: "ps-digit-1"
        case .internetSignIn: "ps-sign-in"
        case .done: model.pairedConsole == nil ? "ps-done" : "ps-play"
        }
    }
    /// Pairing's "Also play over the internet" is offered for the picked console.
    private var pairInternetOffered: Bool {
        PlayStationPairInternet.offered(platform: Self.webSignIn, ps5: model.selected?.ps5 == true, internetOn: PSNTokenStore.shared.isOn)
    }
    /// The pairing's three steps (Android `Steps`); [mini]: the compact line, the done and coming steps as discs only.
    /// The compact line of them, the done and coming ones as discs alone.
    private var miniSteps: some View { steps(mini: true).duoTravel("steps", look: "mini") }
    private var stepper: some View { steps().duoTravel("steps") }

    private func steps(mini: Bool = false) -> some View {
        let current = model.step == .find ? 1 : model.step == .account ? 2 : 3
        let quiet = colors.text3
        return HStack(spacing: stage.px(mini ? 14 : 28)) {
            ForEach(0..<3) { index in
                let n = index + 1
                let active = n == current
                let done = n < current
                HStack(spacing: stage.px(12)) {
                    Text(done ? "✓" : String(n))
                        .font(DelosFonts.figtree(stage.tpx(21), .bold))
                        .foregroundStyle((active ? colors.onAccent : done ? colors.accent2Text : quiet).color)
                        .frame(width: stage.px(42), height: stage.px(42))
                        .background(active ? colors.accent.color : .clear, in: Circle())
                        .overlay(Circle().strokeBorder((active ? colors.accent : colors.line).color, lineWidth: stage.px(1.5)))
                    if !mini || active {
                        Text(L(Self.stepKeys[index]))
                            .font(DelosFonts.figtree(stage.tpx(23)))
                            .foregroundStyle((active ? colors.text : done ? colors.accent2Text : quiet).color)
                            .fixedSize()
                    }
                }
            }
        }
    }
    private var findHeading: some View {
        Heading(title: L("ps_find_title"), sub: L(model.busy ? "ps_find_searching" : model.hosts.isEmpty ? "ps_find_none" : "ps_find_found"))
    }

    /// The find step: its [heading] (false: the compact variant set it under the step line), the consoles in [variant]'s circles, the
    /// address and the broadcast note.
    private func find(_ variant: PlayStationPairingLayout.FindVariant, heading: Bool = true) -> some View {
        let big = variant.big, scale = variant.side / (big ? CircleRowLayout.bigCircle : CircleRowLayout.circle)
        let circles = duo?.circles(model.hosts.count + 1)
        let item = duo == nil ? PlayStationPairingLayout.item(variant, count: model.hosts.count + 1, stage) : circles?.item
        return VStack(spacing: stage.px(PlayStationPairingLayout.findGap(variant, stage))) {
            if heading { findHeading }
                CircleRow(beside: variant.beside ? variant.side : nil, gap: variant.wide ? PlayStationPairingLayout.wideGap : CircleRowLayout.gap,
                          duoGap: circles?.gap ?? CircleRowLayout.duoGap, side: variant.side, item: item) {
                    ForEach(model.hosts, id: \.address) { host in
                        FocusItem(id: "ps-found-\(host.address)", model: focus, action: {
                            model.selected = host; model.step = .account
                        }) { focused in
                            CircleItem(icon: PlayStationConsoleIcon.glyph(ps5: host.ps5), label: host.name ?? host.address, element: host.address,
                                       meta: L(host.awake ? "ps_find_on" : "ps_find_rest"),
                                       metaDot: host.awake ? colors.status.online : nil, big: big, pulse: host.awake, width: item,
                                       beside: variant.beside, scale: scale, sentence: true, focused: focused)
                        }
                    }
                    FocusItem(id: "ps-search", model: focus, action: { model.search() }) { focused in
                        CircleItem(icon: Symbols.search, label: L("ps_search_again"),
                                   meta: L("ps_search_meta"), big: big, width: item, beside: variant.beside, scale: scale, focused: focused)
                    }
                }
                .environment(\.circlesInOneRow, variant.oneRow)
            HStack(spacing: stage.px(48)) {
                button("ps-address", L("pairing_pc_address"), icon: Symbols.edit) {
                    actions.layers.openDialog(DialogSpec(title: L("pairing_pc_address"), note: L("ps_address_note"),
                        fields: [DialogField(icon: Symbols.edit, initial: model.address, maxLength: 253, address: true)],
                        confirm: L("ps_search_again")) { values in
                            model.address = values[0]; model.search(); return true
                        })
                }
            }
            if model.searchFailed {
                Text(L("ps_search_failed")).font(DelosFonts.figtree(stage.tpx(22)))
                    .foregroundStyle(colors.text2.color).multilineTextAlignment(.center).duoTravel("denied", wraps: true, anchor: .top).frame(maxWidth: stage.px(1300))
            }
        }
    }
    private var account: some View {
        VStack(spacing: stage.px(40)) {
            #if os(tvOS)
            Heading(title: L("ps_sign_in_title"), sub: L("ps_account_manual_note"))
            #else
            Heading(title: L("ps_sign_in_title"), sub: L("ps_sign_in_note"))
            #endif
            // With internet play on, the sign-in keeps its PSN tokens again (the account may change); while it is off, a PS5
            // offers "Also play over the internet", whose ticked box makes this sign-in internet play's (PsScreens.kt · SignInStep)
            let internetOn = PSNTokenStore.shared.isOn
            let offered = pairInternetOffered
            let saved = PlayStationPairInternet.saved(world.store.accountID, offered: offered, ticked: model.internetTicked).flatMap { PSAccountID.fromBase64($0) != nil ? $0 : nil }
            if let id = saved {
                VStack(spacing: stage.px(40)) {
                    button("ps-account-keep", L("ps_sign_in_keep"), icon: Symbols.checkCircle, primary: true) { model.step = .pin }
                    Group {
                        #if os(tvOS)
                        Text(id)
                        #else
                        Text(id).textSelection(.enabled)
                        #endif
                    }.font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color).duoTravel("account")
                }
                // It gives way while the box is ticked: only a new sign-in gives the tokens
                .transition(.opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.exit / 1000)))
            }
            #if canImport(WebKit) && !os(tvOS)
            // The first choice while no saved account is offered (PsScreens.kt SignInPrompt: primary = saved == null)
            button("ps-sign-in", L("ps_sign_in_button"), icon: Symbols.playstationMark, primary: saved == nil) {
                model.openSignIn(internet: PlayStationPairInternet.keepsTokens(internetOn: internetOn, offered: offered, ticked: model.internetTicked))
            }
            #endif
            if offered {
                FocusItem(id: "ps-pair-internet", model: focus, action: { model.internetTicked.toggle() }) { focused in
                    CheckOption(checked: model.internetTicked, label: L("ps_pair_internet"),
                                note: L(model.internetTicked ? "ps_pair_internet_on" : "ps_pair_internet_off"),
                                tag: L("ps_pair_internet_tag"), focused: focused)
                }
                .duoTravel("internet", wraps: true, anchor: .top)
                // 60 px under the sign-in button (the column's 40 and 20 more): the option is not one of the buttons
                .padding(.top, stage.px(20))
            }
            button("ps-account-manual", L("ps_account_manual"), icon: Symbols.edit) {
                actions.layers.openDialog(DialogSpec(title: L("ps_account_manual"), note: L("ps_account_manual_note"),
                    // The id is case-sensitive base64: nothing capitalized (inventory G-19)
                    fields: [DialogField(icon: Symbols.edit, initial: world.store.accountID ?? "", maxLength: 12, keyboard: .ascii)],
                    confirm: L("ps_sign_in_keep")) { values in
                        guard PSAccountID.fromBase64(values[0]) != nil else {
                            model.error = L("ps_account_invalid"); return false
                        }
                        world.store.accountID = values[0].trimmingCharacters(in: .whitespacesAndNewlines)
                        model.step = .pin; return true
                    })
            }
        }
        .animation(reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.exit / 1000), value: model.internetTicked)
    }
    /// Internet play's sign-in (PlayStation settings › Network): pairing's sign-in screen without the steps, never the saved
    /// account (only a new sign-in gives the tokens).
    private var internetSignIn: some View {
        VStack(spacing: stage.px(40)) {
            Heading(title: L("ps_sign_in_title"), sub: L("ps_sign_in_note"))
            #if canImport(WebKit) && !os(tvOS)
            button("ps-sign-in", L("ps_sign_in_button"), icon: Symbols.playstationMark, primary: true) { model.openSignIn(internet: true) }
            #endif
        }
    }
    private static let stepKeys = ["ps_step_find", "ps_step_sign_in", "ps_step_pin"]

    /// The PIN step (Android PsScreens.kt `PinStep`, audit P1 #20): the layout PinStepFit picks from the texts as Core Text measures
    /// them at the content area's width; the content area (L1–L2) holds the steps, the boxes and the pad.
    private var pinStep: some View {
        let side = stage.compact ? Compact.side : 120
        let width = stage.width - 2 * side - stage.safe.leading - stage.safe.trailing
        let fit = pinStepFit(width: width, height: stage.contentArea().height, texts: pinTexts(width: width))
        return Group {
            switch fit.layout {
            case .today:
                HStack(alignment: .center, spacing: stage.px(PinStepSize.todaySplit)) {
                    VStack(alignment: .leading, spacing: stage.px(PinStepSize.todayGap)) {
                        steps().duoTravel("steps")
                        pinEyebrow.padding(.top, stage.px(PinStepSize.eyebrowTop))
                        pinTitle
                        pinNote
                        pinBoxes(grid: false)
                        pinLine
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    pinPad(columns: 3, fit: fit)
                }
            case .oneColumn:
                // One column (prototype B): the text at full width, the boxes in one row, the pad as two rows of six keys
                VStack(alignment: .leading, spacing: stage.px(PinStepSize.oneColumnGap)) {
                    if fit.titleBesideSteps {
                        HStack(spacing: stage.px(PinStepSize.besideGap)) {
                            pinTitle.frame(maxWidth: .infinity, alignment: .leading)
                            miniSteps
                        }
                    } else {
                        miniSteps
                        pinEyebrow.padding(.top, stage.px(PinStepSize.eyebrowTop))
                        pinTitle
                    }
                    pinNote
                    HStack(spacing: stage.px(PinStepSize.besideGap)) {
                        pinBoxes(grid: false)
                        if fit.lineBeside { pinLine.padding(.top, stage.px(PinStepSize.boxTop)) }
                    }
                    if !fit.lineBeside && (model.busy || model.error != nil) { pinLine }
                    pinPad(columns: 6, fit: fit).frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            case .scroll:
                // The pad right, sized to the area; the text scrolls beside it (prototype C), the boxes kept in view
                HStack(alignment: .center, spacing: stage.px(PinStepSize.scrollSplit)) {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: stage.px(PinStepSize.scrollGap)) {
                                if !fit.stepsAtEnd { miniSteps }
                                pinTitle
                                pinBoxes(grid: fit.boxGrid).id("ps-pin-boxes")
                                pinLine
                                pinNote
                                if fit.stepsAtEnd { miniSteps }
                                pinEyebrow
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, stage.px(PinStepSize.scrollFade))
                            // The steps, the boxes and the notes dissolve in the faded edges (``EdgeDissolve``)
                            .edgeDissolveItem()
                        }
                        .scrollEdgeFade(.vertical, FadeEdges(PinStepSize.scrollFade))
                        .onChange(of: model.pinEntry) { _, _ in withAnimation { proxy.scrollTo("ps-pin-boxes") } }
                    }
                    .frame(maxHeight: .infinity)
                    pinPad(columns: 3, fit: fit)
                }
            }
        }
        // The content area (L1–L2) holds the steps, the boxes and the pad, centred between the status bar and the hint bar
        .padding(.leading, stage.px(side + stage.safe.leading))
        .padding(.trailing, stage.px(side + stage.safe.trailing))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentAreaPadding()
    }

    private var pinEyebrowText: String { L("ps_pin_eyebrow", model.selected?.name ?? "PlayStation").uppercased() }
    private var pinLineText: String { model.error ?? L(model.busy ? "ps_pin_pairing" : "ps_pin_hint") }
    private var pinTitleSize: Double { stage.compact ? 40 : 48 }

    /// The texts as drawn, measured with Core Text for the fit.
    private func pinTexts(width: Double) -> PinTexts {
        let k = stage.scale
        func height(_ text: String, _ font: CTFont, _ w: Double) -> Double {
            Double(DelosFonts.height(text, font, width: CGFloat(max(w, 1) * k))) / k
        }
        func lineWidth(_ text: String, _ font: CTFont) -> Double { Double(DelosFonts.width(text, font)) / k }
        let stepFont = DelosFonts.figtreeFont(stage.tpx(23))
        let labels = Self.stepKeys.map { lineWidth(L($0), stepFont) }
        let title = DelosFonts.unboundedFont(stage.tpx(pinTitleSize), weight: 600)
        let note = DelosFonts.figtreeFont(stage.tpx(26)), line = DelosFonts.figtreeFont(stage.tpx(22))
        let titleText = L("ps_pin_title"), noteText = L("ps_pin_note"), lineText = pinLineText
        return PinTexts(
            stepsWidth: 3 * (PinStepSize.stepDisc + 12) + labels.reduce(0, +) + 2 * 28,
            stepsMiniWidth: 3 * PinStepSize.stepDisc + 2 * 14 + 12 + labels[2],
            eyebrow: height(pinEyebrowText, DelosFonts.figtreeFont(stage.tpx(20), weight: 700), width),
            title: { height(titleText, title, $0) },
            note: { height(noteText, note, $0) },
            line: { height(lineText, line, $0) },
            status: model.busy || model.error != nil)
    }

    private var pinEyebrow: some View {
        Text(pinEyebrowText)
            .font(DelosFonts.figtree(stage.tpx(20), .bold)).tracking(stage.tpx(20) * 0.08).foregroundStyle(colors.accent2Text.color)
            .fixedSize(horizontal: false, vertical: true)
            .duoTravel("pin-eyebrow", wraps: true)
    }

    private var pinTitle: some View {
        Text(L("ps_pin_title")).font(DelosFonts.unbounded(stage.tpx(pinTitleSize), .semibold)).tracking(-stage.tpx(pinTitleSize) * 0.01)
            .foregroundStyle(colors.text.color).fixedSize(horizontal: false, vertical: true)
            .duoTravel("pin-title", wraps: true)
    }

    private var pinNote: some View {
        Text(L("ps_pin_note")).font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
            .fixedSize(horizontal: false, vertical: true)
            .duoTravel("pin-note", wraps: true)
    }

    private var pinLine: some View {
        Text(pinLineText).font(DelosFonts.figtree(stage.tpx(22)))
            .foregroundStyle((model.error != nil ? colors.text : colors.text3).color)
            .fixedSize(horizontal: false, vertical: true)
            .duoTravel("pin-line", wraps: true)
    }

    /// The eight PIN boxes in two groups of four (one row), or in 2 × 4 ([grid]); the next one to fill is outlined in the accent.
    private func pinBoxes(grid: Bool) -> some View {
        let digits = Array(model.pin)
        func box(_ index: Int) -> some View {
            let next = index == digits.count && !model.busy
            return Text(index < digits.count ? String(digits[index]) : "–")
                .font(DelosFonts.unbounded(stage.tpx(40), .semibold))
                .foregroundStyle((index < digits.count ? colors.text : colors.text3).color)
                .frame(width: stage.px(PinStepSize.boxW), height: stage.px(PinStepSize.boxH))
                .background { GlassShape(RoundedRectangle(cornerRadius: stage.px(18)), tint: colors.surface2, role: .badge) }
                .overlay(RoundedRectangle(cornerRadius: stage.px(18)).strokeBorder(
                    (next ? colors.accent : colors.line).color, lineWidth: stage.px(next ? 2 : 1)))
                .duoTravel("pin-box-\(index)")
        }
        return Group {
            if grid {
                VStack(spacing: stage.px(PinStepSize.boxGap)) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: stage.px(PinStepSize.boxGap)) { ForEach(0..<4, id: \.self) { box(row * 4 + $0) } }
                    }
                }
            } else {
                HStack(spacing: stage.px(PinStepSize.boxGap)) {
                    ForEach(0..<8, id: \.self) { index in
                        if index == 4 { Color.clear.frame(width: stage.px(PinStepSize.boxGap), height: 1) }
                        box(index)
                    }
                }
            }
        }
        .padding(.top, stage.px(PinStepSize.boxTop))
    }

    /// The PIN pad (prototype F): 1–9, then Clear, 0 and erase ([columns] 3); or two rows of six, 1–5 Clear and 6–0 erase
    /// ([columns] 6, the one-column layout). Keys at the fit's size.
    private func pinPad(columns: Int, fit: PinFit) -> some View {
        VStack(spacing: stage.px(PinKey.gap)) {
            ForEach(pinPadKeys(columns: columns), id: \.self) { row in
                HStack(spacing: stage.px(PinKey.gap)) {
                    ForEach(Array(row), id: \.self) { key in
                        switch key {
                        case "C":
                            pinKey("ps-clear", label: L("ps_clear"), function: true, fit: fit) { model.pinEntry = model.pinEntry.clear() }
                        case "⌫":
                            pinKey("ps-erase", label: "", symbol: Symbols.backspace, function: true, fit: fit) { model.pinEntry = model.pinEntry.erase() }
                        default:
                            pinKey("ps-digit-\(key)", label: String(key), fit: fit) {
                                model.pinEntry = model.pinEntry.type(key)
                                if model.pinEntry.complete { model.register(store: world.store) }
                            }
                        }
                    }
                }
            }
        }
        .padding(stage.px(PinKey.pad))
        .background { GlassShape(RoundedRectangle(cornerRadius: stage.px(36)), tint: colors.surface, role: .panel) }
        .overlay(RoundedRectangle(cornerRadius: stage.px(36)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        .duoTravel("pin-pad", look: [Double(columns), fit.keyWidth, fit.keyHeight], anchor: .top)
    }

    private func pinKey(_ id: String, label: String, symbol: String? = nil, function: Bool = false, fit: PinFit,
                        action: @escaping @MainActor @Sendable () -> Void) -> some View {
        FocusItem(id: id, model: focus, action: action) { focused in
            Group {
                if let symbol {
                    SymbolView(symbol: symbol, size: 38, color: focused ? colors.onAccent : colors.text, filled: focused)
                } else {
                    Text(label).font(DelosFonts.figtree(stage.tpx(function ? 26 : 42), .semibold))
                        .foregroundStyle((focused ? colors.onAccent : colors.text).color)
                        .lineLimit(1)
                }
            }
                .frame(width: stage.px(fit.keyWidth), height: stage.px(fit.keyHeight))
                .background {
                    // The accent at the glass's half share is too pale on the light pad for its white digit: whole there, as on Android
                    GlassShape(RoundedRectangle(cornerRadius: stage.px(PinKey.corner)), tint: focused ? colors.accent : function ? colors.surface2 : colors.surface3,
                               share: focused && !colors.dark ? 1 : nil)
                }
                .overlay(RoundedRectangle(cornerRadius: stage.px(PinKey.corner)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                // The focused key is the accent fill alone, faded in (Android PinKey: its ring lies inside the key's edge in
                // the fill's own color); the pill-shaped ring drawn around the rectangular key here looked bent at its ends
                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: focused)
        }
    }
    private func button(_ id: String, _ title: String, icon: String, primary: Bool = false, _ action: @escaping @MainActor @Sendable () -> Void) -> some View {
        FocusItem(id: id, model: focus, action: action) { focused in PillButton(label: title, icon: icon, primary: primary, focused: focused) }
            .duoTravel("button-\(id)")
    }
    private func installInput() {
        actions.navigator.screenModal = focus
        actions.navigator.setHints(ScreenHints(playStationPairing: true), from: model)
        actions.navigator.takeInput(model) { command in
            if command == .back { if !model.back() { onClose() }; return true }
            if [.menu, .previousTab, .nextTab, .previousSubTab, .nextSubTab].contains(command) { return true }
            return false
        }
    }
}

/// Pairing's "Also play over the internet" (PsPairInternet of DELOS for Android, owner's prototype A, 2026-12-12): one Sony
/// sign-in pairs the console and turns internet play on. The choice binds the sign-in to a client duid, so it is made before
/// Sony's page opens.
enum PlayStationPairInternet {
    /// Offered where Sony's page opens inside DELOS, for a PS5 (a PS4 keeps the LAN path), while internet play is off.
    static func offered(platform: Bool, ps5: Bool, internetOn: Bool) -> Bool { platform && ps5 && !internetOn }
    /// Whether the sign-in keeps the PSN tokens: internet play is on (the account may change), or the offered box is ticked.
    static func keepsTokens(internetOn: Bool, offered: Bool, ticked: Bool) -> Bool { internetOn || (offered && ticked) }
    /// The saved account offered first; none while the box is ticked: only a new sign-in gives the tokens.
    static func saved(_ account: String?, offered: Bool, ticked: Bool) -> String? { offered && ticked ? nil : account }
}

/// The numbers of the pairing steps' layout.
enum PlayStationPairingLayout {
    /// The find step's step line over its heading in the compact variant that sets it close (L12, Android
    /// `PsScreens.kt` `FIND_TIGHT_STEPS_GAP`), stage pixels.
    static let tightStepsGap = 18.0

    /// A layout of the find step: where the step line stands, the circles' [side] and whether their labels stand [beside] them.
    struct FindVariant: Hashable {
        enum Steps { case apart, close, none }
        var steps: Steps, side: Double, beside = false
        /// The big circles, their icon and the room for two lines under them.
        var big = false
        /// The places under the circles take the width the row has left, so the states need fewer lines.
        var wide = false
        /// The gaps and the room at the column's ends at their floor.
        var tight = false
        /// iPhone Duo's rows do not fit: all circles in one that scrolls (``EnvironmentValues/circlesInOneRow``).
        var oneRow = false

        /// The one of a stage that is not compact.
        static let full = FindVariant(steps: .apart, side: CircleRowLayout.bigCircle, big: true)
    }

    /// The find step's compact layouts from the largest down, their circles by [scale]. The first three are Android's (PsScreens.kt
    /// `FindVariant`): the big circles, the normal ones with the step line close over the heading, then without the step line, as the
    /// heading says the step. The pill for an address, which only DELOS for Apple has, needs more room on a phone: then the labels stand
    /// beside the circles where the whole row fits so ([besideFits] for a circle's size), and the circles get smaller down to
    /// ``StartFit/minCircle``, as on the start screen; a longer row keeps its labels under the circles in wider places. Last the gaps give
    /// way (L12: text never shrinks). On iPhone Duo, whose circles stand in several rows ([wraps]), all of them in one row that scrolls come
    /// after that, large ones again.
    static func findVariants(scale: Double, wraps: Bool = false, besideFits: (Double) -> Bool) -> [FindVariant] {
        let circle = CircleRowLayout.circle * scale, least = min(StartFit.minCircle, circle)
        let small = max(StartFit.smallCircle * scale, least)
        var variants = [
            FindVariant(steps: .apart, side: CircleRowLayout.bigCircle * scale, big: true),
            FindVariant(steps: .close, side: circle), FindVariant(steps: .none, side: circle),
        ]
        for side in [circle, small, least] {
            let beside = besideFits(side), variant = FindVariant(steps: .none, side: side, beside: beside, wide: !beside)
            if !variants.contains(variant) { variants.append(variant) }
        }
        var tightest = variants[variants.count - 1]
        tightest.tight = true
        return variants + [tightest] + (wraps ? variants.prefix(3).map { var row = $0; row.oneRow = true; return row } : [])
    }

    /// The gap between two wide places: their circles are small, so it is only the air between two texts.
    static let wideGap = 20.0

    /// The room above and under the tightest column: the focused pill's reach.
    static let tightPad = FocusSpacing.pillReach().rounded(.up)

    /// The width of one of [count] places: a circle's own, or in a [variant] with wide ones what the row has for each on [stage], at most a
    /// text's beside its circle.
    static func item(_ variant: FindVariant, count: Int, _ stage: Stage) -> Double? {
        guard variant.wide else { return nil }
        let room = stage.width - 2 * (CenterColumnLayout.side(stage) + CenterColumnLayout.scrollPad)
        // Whole pixels: a rounding error too wide and the row would scroll
        let place = ((room - wideGap * Double(count - 1)) / Double(count) - 0.5).rounded(.down)
        return min(max(place, CircleRowLayout.itemWidth), CircleRowLayout.besideText)
    }

    /// The gap between the heading, the circles and the pill: the design's, a compact stage's scaled, and never less than the focused
    /// circle (and beside its label the focused pill too) needs to stay clear.
    static func findGap(_ variant: FindVariant, _ stage: Stage) -> Double {
        guard stage.compact, stage.duo == nil || variant.tight else { return 40 }
        let reach = (CircleRowLayout.reach(variant.side) + (variant.beside ? FocusSpacing.pillReach() : 0) + FocusSpacing.clearance).rounded(.up)
        return variant.tight ? reach : max(CenterColumnLayout.gap(40, min: FocusSpacing.pillLineGap, stage), reach)
    }

    /// Whether the circles [side] across with [texts] beside them stand in one row on [stage], as ``CircleRow`` centres it.
    static func besideFits(_ texts: [(label: String, meta: String)], side: Double, _ stage: Stage) -> Bool {
        let row = texts.reduce(0.0) { width, text in
            let label = LabelWrap.figtreeWidth(text.label, size: stage.textStagePx(28), weight: 600)
            let meta = LabelWrap.figtreeWidth(text.meta, size: stage.textStagePx(22), weight: 400) + 20
            return width + side + CircleRowLayout.labelGap(side) + min(max(label, meta), CircleRowLayout.besideText)
        } + CircleRowLayout.gap * Double(texts.count - 1)
        let start = CircleRowLayout.logoStart(safeLeft: max(stage.safe.leading, stage.safe.trailing), side: side)
        return row + 2 * start <= stage.width
    }
}

/// Initial targets follow Android's PsScreens: keep the account, or search the local network.
enum PlayStationPairingFocus {
    static func find(address: String?) -> String {
        address.map { "ps-found-\($0)" } ?? "ps-search"
    }
    static func account(saved: String?, webSignIn: Bool) -> String {
        if saved.flatMap(PSAccountID.fromBase64) != nil { return "ps-account-keep" }
        return webSignIn ? "ps-sign-in" : "ps-account-manual"
    }
}

/// Internet play's sign-in screen (``PlayStationPairing/Step/internetSignIn``): back to the switch with a toast that says
/// whether the PSN tokens were kept.
struct PlayStationInternetSignInScreen: View {
    let focus: FocusModel
    let actions: ShellActions
    let onClose: @MainActor @Sendable () -> Void
    @State private var model = PlayStationPairing(step: .internetSignIn)

    var body: some View {
        PlayStationPairingScreen(model: model, focus: focus, actions: actions, onClose: onClose)
            .onAppear {
                model.internetKept = { [actions, onClose] kept in
                    if kept { actions.toasts.show(L("ps_internet_play_on"), icon: Symbols.public, kind: .success) }
                    else { actions.toasts.show(L("ps_internet_play_not_kept"), icon: Symbols.error, kind: .error) }
                    onClose()
                }
            }
    }
}

/// Adding a PlayStation from its settings (``ConsoleSettings``): the pairing the start screen's circle opens, and back to the row.
struct PlayStationAddScreen: View {
    let focus: FocusModel
    let actions: ShellActions
    let onClose: @MainActor @Sendable () -> Void
    @State private var model = PlayStationPairing()

    var body: some View { PlayStationPairingScreen(model: model, focus: focus, actions: actions, onClose: onClose) }
}
