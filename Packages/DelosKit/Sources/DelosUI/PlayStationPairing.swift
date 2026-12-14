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
    var broadcastDenied = false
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
    init(step: Step = .find) { self.step = step }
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
        busy = true; error = nil; broadcastDenied = false
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        work = Task {
            let discovery = PSDiscovery()
            var found: [PSHost] = []
            if !typed.isEmpty {
                do { found = try await discovery.search(target: typed) }
                catch is CancellationError { return }
                catch { self.error = error.localizedDescription }
            }
            do {
                // The broadcast, or where the system refuses it, a search of every address of this device's network
                let broadcast = try await discovery.searchLocalNetwork()
                for host in broadcast where !found.contains(where: { $0.address == host.address }) { found.append(host) }
            } catch PSDiscoveryError.broadcastDenied { broadcastDenied = true }
            catch is CancellationError { return }
            catch { self.error = error.localizedDescription }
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
    @Environment(\.delosColors) private var colors
    @Environment(\.playStationLauncher) private var launcher
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        // Android's CenterColumn (PsScreens.kt): on a short compact stage (an iPhone) what is too tall scrolls instead of
        // squeezing the note to one cut line, as the sign-in step with its internet option did
        CenterColumn(gap: 40, minGap: FocusSpacing.pillLineGap) {
            if model.step == .find || model.step == .account { stepper }
            switch model.step {
            case .find: find
            case .account: account
            case .pin: pin
            case .internetSignIn: internetSignIn
            case .done:
                Heading(title: L("ps_paired_title", model.pairedConsole?.name ?? model.selected?.name ?? "PlayStation"), sub: L("ps_paired_note"))
                HStack(spacing: stage.px(48)) {
                    if let console = model.pairedConsole {
                        FocusItem(id: "ps-play", model: focus, action: {
                            onClose()
                            (launcher ?? PendingPlayStationLauncher(toasts: actions.toasts)).start(console: console)
                        }) { focused in
                            PillButton(label: L("ps_play_now"), icon: Symbols.playArrow, primary: true, focused: focused)
                        }
                    }
                    button("ps-done", L("ps_back_to_start"), icon: Symbols.checkCircle, onClose)
                }
            }
            if model.busy { ProgressView().tint(colors.accent.color) }
            if let error = model.error {
                Text(error).foregroundStyle(colors.text2.color).font(DelosFonts.figtree(stage.tpx(22)))
                    .multilineTextAlignment(.center).frame(maxWidth: stage.px(1300))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A compact stage's column keeps clear of the bars itself
        .padding(.horizontal, stage.compact ? 0 : stage.px(model.step == .pin ? 120 : 72)).padding(.vertical, stage.compact ? 0 : stage.px(120))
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
            if model.step == .find { model.search() }
        }
        .onChange(of: model.step) { _, _ in installInput(); focus.focus(firstFocus) }
        .onChange(of: model.hosts) { _, _ in if model.step == .find { focus.focus(firstFocus) } }
        .onDisappear {
            model.cancel()
            actions.navigator.releaseInput(model)
            if actions.navigator.screenModal === focus { actions.navigator.screenModal = nil }
        }
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard model.step == .pin, !model.busy else { return .ignored }
            if press.key == .delete {
                model.pin = String(model.pin.dropLast()); return .handled
            }
            guard !press.characters.isEmpty, press.characters.utf8.allSatisfy({ (48...57).contains($0) }), model.pin.count < 8 else { return .ignored }
            model.pin += String(press.characters.prefix(8 - model.pin.count))
            if model.pin.count == 8 { model.register(store: world.store) }
            return .handled
        }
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
    private var stepper: some View {
        let current = model.step == .find ? 1 : model.step == .account ? 2 : 3
        return HStack(spacing: stage.px(28)) {
            ForEach(0..<3) { index in
                let n = index + 1
                let active = n == current
                let done = n < current
                HStack(spacing: stage.px(12)) {
                    Text(done ? "✓" : String(n))
                        .font(DelosFonts.figtree(stage.tpx(21), .bold))
                        .foregroundStyle((active ? colors.onAccent : done ? colors.accent2 : colors.text3).color)
                        .frame(width: stage.px(42), height: stage.px(42))
                        .background(active ? colors.accent.color : .clear, in: Circle())
                        .overlay(Circle().strokeBorder((active ? colors.accent : colors.line).color, lineWidth: stage.px(1.5)))
                    Text(L(["ps_step_find", "ps_step_sign_in", "ps_step_pin"][index]))
                        .font(DelosFonts.figtree(stage.tpx(23)))
                        .foregroundStyle((active ? colors.text : done ? colors.accent2 : colors.text3).color)
                }
            }
        }
    }
    private var find: some View {
        VStack(spacing: stage.px(40)) {
            Heading(title: L("ps_find_title"), sub: L(model.busy ? "ps_find_searching" : model.hosts.isEmpty ? "ps_find_none" : "ps_find_found"))
                CircleRow {
                    ForEach(model.hosts, id: \.address) { host in
                        FocusItem(id: "ps-found-\(host.address)", model: focus, action: {
                            model.selected = host; model.step = .account
                        }) { focused in
                            CircleItem(icon: PlayStationConsoleIcon.glyph(ps5: host.ps5), label: host.name ?? host.address,
                                       meta: L(host.awake ? "ps_find_on" : "ps_find_rest"),
                                       metaDot: host.awake ? .onlineGreen : nil, pulse: host.awake, focused: focused)
                        }
                    }
                    FocusItem(id: "ps-search", model: focus, action: { model.search() }) { focused in
                        CircleItem(icon: Symbols.search, label: L("ps_search_again"),
                                   meta: L("ps_search_meta"), focused: focused)
                    }
                }
            HStack(spacing: stage.px(48)) {
                button("ps-address", L("pairing_pc_address"), icon: Symbols.edit) {
                    actions.layers.openDialog(DialogSpec(title: L("pairing_pc_address"), note: L("ps_address_note"),
                        fields: [DialogField(icon: Symbols.edit, initial: model.address, maxLength: 253, address: true)],
                        confirm: L("ps_search_again")) { values in
                            model.address = values[0]; model.search(); return true
                        })
                }
            }
            if model.broadcastDenied {
                Text(L("ps_broadcast_denied")).font(DelosFonts.figtree(stage.tpx(22)))
                    .foregroundStyle(colors.text2.color).multilineTextAlignment(.center).frame(maxWidth: stage.px(1300))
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
                    }.font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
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
                // 60 px under the sign-in button (the column's 40 and 20 more): the option is not one of the buttons
                .padding(.top, stage.px(20))
            }
            button("ps-account-manual", L("ps_account_manual"), icon: Symbols.edit) {
                actions.layers.openDialog(DialogSpec(title: L("ps_account_manual"), note: L("ps_account_manual_note"),
                    fields: [DialogField(icon: Symbols.edit, initial: world.store.accountID ?? "", maxLength: 12)],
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
    private var pin: some View {
        HStack(spacing: stage.px(80)) {
            VStack(alignment: .leading, spacing: stage.px(26)) {
                stepper
                Text(L("ps_pin_eyebrow", model.selected?.name ?? "PlayStation").uppercased())
                    .font(DelosFonts.figtree(stage.tpx(20), .bold)).foregroundStyle(colors.accent2.color)
                    .padding(.top, stage.px(18))
                Text(L("ps_pin_title")).font(DelosFonts.unbounded(stage.tpx(stage.compact ? 40 : 48), .semibold))
                    .foregroundStyle(colors.text.color)
                Text(L("ps_pin_note")).font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
                let digits = Array(model.pin)
                HStack(spacing: stage.px(14)) {
                    ForEach(0..<8) { index in
                        if index == 4 { Color.clear.frame(width: stage.px(14), height: 1) }
                        let next = index == digits.count && !model.busy
                        Text(index < digits.count ? String(digits[index]) : "–")
                            .font(DelosFonts.unbounded(stage.tpx(40), .semibold))
                            .foregroundStyle((index < digits.count ? colors.text : colors.text3).color)
                            .frame(width: stage.px(72), height: stage.px(92))
                            .background { GlassShape(RoundedRectangle(cornerRadius: stage.px(18)), tint: colors.surface2) }
                            .overlay(RoundedRectangle(cornerRadius: stage.px(18)).strokeBorder(
                                (next ? colors.accent : colors.line).color, lineWidth: stage.px(next ? 2 : 1)))
                    }
                }
                Text(L(model.busy ? "ps_pin_pairing" : "ps_pin_hint"))
                    .font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(colors.text3.color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: stage.px(18)) {
                ForEach(0..<3) { row in
                    HStack(spacing: stage.px(18)) { ForEach(1..<4) { column in digit(row * 3 + column) } }
                }
                HStack(spacing: stage.px(18)) {
                    pinKey("ps-clear", label: L("ps_clear"), function: true) { if !model.busy { model.pin = "" } }
                    digit(0)
                    pinKey("ps-erase", label: "", symbol: Symbols.backspace, function: true) { if !model.busy { model.pin = String(model.pin.dropLast()) } }
                }
            }
            .padding(stage.px(26))
            .background { GlassShape(RoundedRectangle(cornerRadius: stage.px(36)), tint: colors.surface) }
            .overlay(RoundedRectangle(cornerRadius: stage.px(36)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
    private func digit(_ number: Int) -> some View {
        pinKey("ps-digit-\(number)", label: String(number)) {
            guard !model.busy, model.pin.count < 8 else { return }
            model.pin += String(number)
            if model.pin.count == 8 { model.register(store: world.store) }
        }
    }
    private func pinKey(_ id: String, label: String, symbol: String? = nil, function: Bool = false, action: @escaping @MainActor @Sendable () -> Void) -> some View {
        FocusItem(id: id, model: focus, action: action) { focused in
            Group {
                if let symbol {
                    SymbolView(symbol: symbol, size: 38, color: focused ? colors.onAccent : colors.text, filled: focused)
                } else {
                    Text(label).font(DelosFonts.figtree(stage.tpx(function ? 26 : 42), .semibold))
                        .foregroundStyle((focused ? colors.onAccent : colors.text).color)
                }
            }
                .frame(width: stage.px(136), height: stage.px(92))
                .background { GlassShape(RoundedRectangle(cornerRadius: stage.px(18)), tint: focused ? colors.accent : function ? colors.surface2 : colors.surface3) }
                .overlay(RoundedRectangle(cornerRadius: stage.px(18)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                // The focused key is the accent fill alone, faded in (Android PinKey: its ring lies inside the key's edge in
                // the fill's own color); the pill-shaped ring drawn around the rectangular key here looked bent at its ends
                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: focused)
        }
    }
    private func button(_ id: String, _ title: String, icon: String, primary: Bool = false, _ action: @escaping @MainActor @Sendable () -> Void) -> some View {
        FocusItem(id: id, model: focus, action: action) { focused in PillButton(label: title, icon: icon, primary: primary, focused: focused) }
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
