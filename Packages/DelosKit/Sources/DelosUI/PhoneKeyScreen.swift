import Darwin
import DelosData
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The text colors of a result over the video (`StatusColors`, Colors.kt of DELOS for Android). The app's own screens take them from the
/// theme (``DelosColors/status``).
enum StatusColors {
    static let ok = RGBA(red: 0x9F / 255, green: 0xEB / 255, blue: 0xBD / 255)
    static let warn = RGBA(red: 0xFF / 255, green: 0xD0 / 255, blue: 0x8A / 255)
    static let bad = RGBA(red: 0xFF / 255, green: 0xCD / 255, blue: 0xD4 / 255)
    #if DELOS_XBOX
    /// ``warn`` as a text on a theme's own background: a dark amber in a light theme (`Colors.kt · warnText`).
    static func warnText(_ dark: Bool) -> RGBA { dark ? warn : RGBA(red: 0x8A / 255, green: 0x52 / 255, blue: 0) }
    #endif
    /// A setting that is risky to turn on ("Ignore benchmark limits"): the strong red-orange of its row's tint and ring, and of its
    /// focus ring and glow (owner, 2026-12-14; Colors.kt:69-73 `danger`). A row's frame only, never text.
    static let danger = RGBA(red: 0xFF / 255, green: 0x6A / 255, blue: 0x4D / 255)
}

/// Where the phone reaches this device, and its name on the page (PhoneKeyNetwork.android.kt, DeviceIdentity.android.kt).
enum PhoneKeyNetwork {
    /// The device's site-local IPv4 address on Wi-Fi or Ethernet (an `en` interface that is up), where a phone on the same
    /// network can reach it; nil without one.
    static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  String(cString: entry.pointee.ifa_name).hasPrefix("en") else { continue }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let ipv4 = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var raw = ipv4
            guard inet_ntop(AF_INET, &raw, &text, socklen_t(text.count)) != nil else { continue }
            let string = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if isSiteLocal(string) { return string }
        }
        return nil
    }

    /// Java's `isSiteLocalAddress` for IPv4: 10/8, 172.16/12, 192.168/16.
    static func isSiteLocal(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 192 && parts[1] == 168)
    }

    /// The device's name for "Sending to …".
    @MainActor static var deviceName: String {
        #if canImport(UIKit)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? DeviceModel.name
        #endif
    }
}

/// One showing of the code (`PhoneKeyScreen`'s state): the receiver, what it reported and the seconds left. A new code
/// (``renew()``) starts a new receiver.
@MainActor @Observable
final class PhoneKeySession {
    private(set) var receiver: PhoneKeyReceiver?
    private(set) var state: PhoneKeyReceiver.State?
    private(set) var seconds = Int(PhoneKeyReceiver.lifetimeMs / 1000)
    /// Bumped by every new code.
    private(set) var round = 0
    @ObservationIgnored private let page: PhoneKeyPage
    @ObservationIgnored private let validate: @Sendable (String) async -> Bool
    @ObservationIgnored private let save: @MainActor (String) -> Void
    @ObservationIgnored private let address: () -> String?

    init(page: PhoneKeyPage, validate: @escaping @Sendable (String) async -> Bool, save: @escaping @MainActor (String) -> Void,
         address: @escaping () -> String? = PhoneKeyNetwork.localAddress) {
        self.page = page
        self.validate = validate
        self.save = save
        self.address = address
    }

    /// A live code: waiting for the phone, or after a key SteamGridDB did not take.
    var liveCode: Bool { receiver != nil && (state == nil || state == .rejected) }

    func open() {
        receiver?.close()
        state = nil
        seconds = Int(PhoneKeyReceiver.lifetimeMs / 1000)
        let page = page
        let save = save
        receiver = address().flatMap { address in
            try? PhoneKeyReceiver.open(
                address: address, page: { page.render($0) }, validate: validate,
                save: { key in Task { @MainActor in save(key) } },
                onState: { [weak self] state in Task { @MainActor in self?.state = state } })
        }
    }

    func renew() {
        round += 1
        open()
    }

    func close() {
        receiver?.close()
    }

    /// Counts the seconds down until the page closes (or the key is saved).
    func countDown() async {
        guard let receiver else { return }
        while !Task.isCancelled, state != .saved, state != .expired {
            let now = PhoneKeyReceiver.monotonicMs()
            let remaining = receiver.endsAt > now ? receiver.endsAt - now : 0
            seconds = Int((remaining + 999) / 1000)
            if remaining == 0 { break }
            try? await Task.sleep(for: .milliseconds((remaining - 1) % 1000 + 1))
        }
    }
}

/// The SteamGridDB key from a phone (`PhoneKeyScreen` of DELOS for Android, PhoneKeyScreen.kt; Settings → Covers → Scan QR
/// code, or the key dialog's "Use your phone"): a QR code and the address of a page on this device where the phone pastes
/// the key; DELOS checks it with SteamGridDB and saves it. Typing 32 characters with a remote is slow (#157). The page takes
/// the palette's colors, so the session is made once the screen knows them.
struct PhoneKeyScreen: View {
    let focus: FocusModel
    let artwork: ArtworkStore
    let toasts: Toasts
    let onBack: @MainActor () -> Void
    @State private var session: PhoneKeySession?
    @Environment(\.delosColors) private var colors

    var body: some View {
        // A ZStack with a clear base, not a Group: an empty Group has no view, so its onAppear never ran and no session was made
        ZStack {
            Color.clear
            if let session { PhoneKeyView(focus: focus, session: session, onBack: onBack) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            guard session == nil else { return }
            let artwork = artwork
            let toasts = toasts
            session = PhoneKeySession(
                page: PhoneKeyPage(device: PhoneKeyNetwork.deviceName, colors: colors), validate: artwork.keyCheck,
                save: { key in
                    do { try artwork.setAPIKey(key) } catch { toasts.show(L("artwork_error_save_failed"), icon: Symbols.error) }
                })
        }
    }
}

/// The phone key screen for one session: the code, the steps and the status, or the saved tick.
struct PhoneKeyView: View {
    let focus: FocusModel
    let session: PhoneKeySession
    let onBack: @MainActor () -> Void
    @State private var entrance = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    static let actionID = "phone-key-action"
    /// How long the saved tick stays before the screen goes back to Settings (SAVED_BACK_MS).
    static let savedBackMs = 2_600

    var body: some View {
        Group {
            if session.state == .saved { saved } else { waiting }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            session.open()
            focus.focus(Self.actionID)
        }
        .onDisappear { session.close() }
        .task(id: session.round) { await session.countDown() }
    }

    /// A saved key ends the screen like the tutorial ends: the green tick, then back to Settings on its own.
    private var saved: some View {
        VStack(spacing: 0) {
            SuccessCheck(entrance: entrance)
                .frame(width: stage.px(400), height: stage.px(400))
                .frame(width: stage.px(200), height: stage.px(200))
            Text(L("phone_key_page_saved"))
                .font(DelosFonts.unbounded(stage.tpx(64), .bold))
                .foregroundStyle(colors.text.color)
                .padding(.top, stage.px(40))
                .tutorialStagger(entrance, 400)
            Text(L("phone_key_saved"))
                .font(DelosFonts.figtree(stage.tpx(28)))
                .foregroundStyle(colors.text2.color)
                .frame(maxWidth: stage.px(1100))
                .padding(.top, stage.px(22))
                .tutorialStagger(entrance, 480)
        }
        .multilineTextAlignment(.center)
        .modifier(TutorialEntrance(value: $entrance))
        .task {
            try? await Task.sleep(for: .milliseconds(Self.savedBackMs))
            onBack()
        }
    }

    private var waiting: some View {
        let url = session.receiver?.url
        return QrPage(title: L("phone_key_title"), note: L("phone_key_note"), url: url, active: session.liveCode) {
            PhoneKeyStep(number: 1, text: L("phone_key_step_open"), url: url)
            PhoneKeyStep(number: 2, text: L("phone_key_step_paste"))
            // Closed, iPhone Duo keeps the code large: the status under it says what the last step says; unfolded the panel says it
            if duo == nil || duo?.pose == .tall { PhoneKeyStep(number: 3, text: L("phone_key_step_save")) }
        } status: {
            status
        } button: {
            FocusItem(id: Self.actionID, model: focus, action: action) { focused in
                PillButton(label: actionLabel, icon: actionIcon, focused: focused)
            }
        }
    }

    private var status: some View {
        let (message, glyph, tint): (String, String?, RGBA) = switch session.state {
        case _ where session.receiver == nil: ("phone_key_no_network", Symbols.warning, colors.status.warn)
        case .checking: ("phone_key_checking", nil, colors.text2)
        case .saved: ("phone_key_saved", Symbols.checkCircle, colors.status.ok)
        case .rejected: ("phone_key_rejected", Symbols.warning, colors.status.warn)
        case .expired: ("phone_key_expired", Symbols.timer, colors.status.warn)
        case nil: ("phone_key_waiting", nil, colors.text2)
        }
        return VStack(spacing: stage.px(12)) {
            HStack(spacing: stage.px(16)) {
                if let glyph { SymbolView(symbol: glyph, size: 34, color: tint) } else { Spinner() }
                Text(L(message))
                    .font(DelosFonts.figtree(stage.tpx(26)))
                    .foregroundStyle(tint.color)
                    .multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            if session.receiver != nil, session.state != .saved, session.state != .expired {
                Text(L("phone_key_countdown", session.seconds / 60, session.seconds % 60))
                    .font(DelosFonts.figtree(stage.tpx(22)))
                    .foregroundStyle(colors.text3.color)
            }
        }
    }

    private var actionLabel: String {
        switch session.state {
        case .expired: L("phone_key_renew")
        case .saved: L("phone_key_page_saved_action")
        default: session.receiver == nil ? L("shell_hint_back") : L("pairing_cancel")
        }
    }

    private var actionIcon: String {
        switch session.state {
        case .expired: Symbols.key
        case .saved: Symbols.checkCircle
        default: Symbols.close
        }
    }

    private func action() {
        if session.state == .expired {
            session.renew()
        } else {
            session.close()
            onBack()
        }
    }
}

/// A page around a QR code for the phone (`QrPage`: the SteamGridDB key, an Apple TV's log): [title] and [note], the code of [url]
/// (dimmed while not [active]) beside a card with the numbered [steps] (``PhoneKeyStep``), the [status] lines and the page's
/// [button]. Its sizes come from ``PhoneKeyLayout``.
struct QrPage<Steps: View, Status: View, Button: View>: View {
    let title: String
    let note: String
    let url: String?
    let active: Bool
    @ViewBuilder let steps: Steps
    @ViewBuilder let status: Status
    @ViewBuilder let button: Button
    /// The measured heights of the title block, the cards and the status lines, stage pixels: they choose the layout variant.
    @State private var headHeight = 0.0
    @State private var stepsHeight = 0.0
    @State private var statusHeight = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    /// iPhone Duo's panel shows the code (``PhoneKeyDuoSide``): the page is one column of texts and its button.
    private var codeBeside: Bool { duo?.side != nil }

    var body: some View {
        // iPhone Duo's clamshell and tent are low: the code stands beside the steps, the title alone above them
        let low = duo?.low == true
        let stacked = stage.width < 1412 && !low, upright = stage.duo != nil
        let sides = CenterColumnLayout.sides(stage), room = stage.width - sides.left - sides.right
        // The layout variant chain (L6; owner, 2026-12-18: this page never scrolls, it gets smaller): the full column; where it is
        // taller than the content area (a 16:9 iPhone) the status stands beside the pill on one row; where that is still too tall the
        // QR code gets smaller, down to ``PhoneKeyLayout/minQR`` (the steps' text keeps its size, L5). Before both, Android's fit: the
        // gaps around the cards tighten to their floor, then the QR card gets smaller down to ``PhoneKeyLayout/qrMin``
        let tent = duo?.pose == .tent
        let plan = codeBeside ? (inline: false, qr: 0, gap: PhoneKeyLayout.gap) : low ? (inline: true, qr: tent ? PhoneKeyLayout.duoTentQR : PhoneKeyLayout.duoLowQR, gap: tent ? PhoneKeyLayout.duoTentGap : PhoneKeyLayout.duoGap)
            : upright ? PhoneKeyLayout.duoPlan(area: stage.contentArea().height, head: headHeight, steps: stepsHeight, status: statusHeight)
            : PhoneKeyLayout.plan(area: stage.contentArea().height, head: headHeight, steps: stepsHeight, status: statusHeight,
                                       stacked: stacked)
        CenterColumn(gap: plan.gap, minGap: codeBeside ? plan.gap : 0) {
            // A smaller title than the shared Heading: the QR code and the steps are the point of this page. The content area keeps
            // it clear of the status bar (docs/DESIGN_SYSTEM.md L2 of DELOS for Android: no inset of its own)
            VStack(spacing: stage.px(PhoneKeyLayout.headGap)) {
                Text(title)
                    .font(DelosFonts.unbounded(stage.tpx(tent ? 34 : 42)))
                    .foregroundStyle(colors.text.color)
                    // Its lines are measured whole; the code gives way (iPhone Duo)
                    .fixedSize(horizontal: false, vertical: duo != nil)
                    .duoTravel("heading", wraps: true, anchor: .top)
                // Over the fold it has room where no status stands under the steps
                if !low || codeBeside && Status.self == EmptyView.self {
                    Text(note)
                        .font(DelosFonts.figtree(stage.tpx(24)))
                        .foregroundStyle(colors.text2.color)
                        .duoTravel("heading-sub", wraps: true, anchor: .top)
                        .frame(maxWidth: stage.px(upright ? min(room, Duo.closedWidth) : 1100))
                }
            }
            .multilineTextAlignment(.center)
            .staggerEntrance(index: 0)
            .onGeometryChange(for: Double.self, of: heightOf) { headHeight = $0 }
            Group {
                if stacked {
                    VStack(spacing: stage.px(PhoneKeyLayout.stackedGap)) { cards(qr: plan.qr, stacked: true) }
                } else {
                    HStack(spacing: stage.px(low ? PhoneKeyLayout.duoGap : 56)) { cards(qr: plan.qr, stacked: false) }
                }
            }
            if plan.inline {
                HStack(spacing: stage.px(duo == nil ? PhoneKeyLayout.inlineGap : PhoneKeyLayout.duoGap)) {
                    statusLines
                    button.duoTravel("button")
                }
                .transition(last)
            } else {
                statusLines.transition(last)
                // The pill keeps its focus gap (``PhoneKeyLayout/gap``) where the gaps above it tighten
                button.duoTravel("button").padding(.top, stage.px(PhoneKeyLayout.gap - plan.gap)).transition(last)
            }
        }
        .duoTravels(.shell)
        .onChange(of: active ? url : nil, initial: true) { _, now in DuoPhoneKeyCode.shared.url = now }
        .onDisappear { DuoPhoneKeyCode.shared.url = nil }
    }

    /// On iPhone Duo they travel between the two arrangements.
    private var last: AnyTransition { duo == nil ? .opacity : .identity }

    /// The [status], nothing at all for a page without one: a measured empty view still takes a place, and a gap, in the column.
    @ViewBuilder private var statusLines: some View {
        if Status.self != EmptyView.self {
            status.onGeometryChange(for: Double.self, of: heightOf) { statusHeight = $0 }.duoTravel("status", wraps: true)
        }
    }

    /// A view's height in stage pixels.
    private var heightOf: (GeometryProxy) -> Double {
        let scale = stage.scale
        return { Double($0.size.height) / scale }
    }

    /// The steps card: [width] and its padding.
    private func stepsCard(qr: Double) -> (width: Double, padH: Double, padV: Double) {
        if stage.duo != nil { return (Duo.closedWidth, PhoneKeyLayout.duoPad, PhoneKeyLayout.duoPad) }
        if duo?.low == true { return (stage.width - stage.safe.leading - stage.safe.trailing - 2 * (stage.duoSide ?? Compact.margin) - qr - PhoneKeyLayout.duoGap, PhoneKeyLayout.duoPad, PhoneKeyLayout.duoPad) }
        return (PhoneKeyLayout.stepsWidth, PhoneKeyLayout.stepsPadH, PhoneKeyLayout.stepsPadV)
    }

    @ViewBuilder private func cards(qr: Double, stacked: Bool) -> some View {
        let sizes = stepsCard(qr: codeBeside ? -PhoneKeyLayout.duoGap : qr)
        if !codeBeside { PhoneKeyQRCard(url: url, active: active, size: qr).duoTravel("qr").transition(.identity) }
        let card = RoundedRectangle(cornerRadius: stage.px(32), style: .continuous)
        VStack(alignment: .leading, spacing: stage.px(PhoneKeyLayout.stepGap)) { steps }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: Double.self, of: heightOf) { stepsHeight = $0 }
            .padding(.horizontal, stage.px(sizes.padH))
            .padding(.vertical, stage.px(sizes.padV))
            // At least as tall as the QR card beside it, taller where its steps need it (a longer translation, a larger interface)
            .frame(width: stage.px(sizes.width), alignment: .leading)
            .frame(minHeight: stacked || codeBeside ? nil : stage.px(qr))
            .duoInk()
            .background {
                DuoSurface {
                    GlassShape(card, tint: colors.surface, role: .panel)
                        .overlay(card.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                }
            }
            .duoTravel("steps", look: sizes.width, surface: true)
    }
}

/// The QR code on its light card; dimmed while the code cannot be used (`QrCard`).
struct PhoneKeyQRCard: View {
    let url: String?
    let active: Bool
    /// The card's side, stage pixels (``PhoneKeyLayout/qr``, smaller in a short layout).
    let size: Double
    /// The light air around the code, besides its own quiet zone.
    var pad = 26.0
    @Environment(\.stage) private var stage

    var body: some View {
        let code = url.flatMap(PhoneKeyQR.init)
        DuoSized(rest: CGSize(width: stage.px(size), height: stage.px(size))) { side in
            Canvas { context, size in
                guard let code else { return }
                let cell = max(floor(min(size.width, size.height) / Double(code.width)), 1)
                let inset = floor((min(size.width, size.height) - Double(code.width) * cell) / 2)
                var path = Path()
                for y in 0..<code.height { for x in 0..<code.width where code[x, y] {
                    path.addRect(CGRect(x: inset + Double(x) * cell, y: inset + Double(y) * cell, width: cell, height: cell))
                } }
                context.fill(path, with: .color(.black))
            }
            .padding(stage.px(pad))
            .frame(width: side.width, height: side.height)
            .background(Color(red: 0xF4 / 255, green: 0xF1 / 255, blue: 0xEA / 255))
            .clipShape(RoundedRectangle(cornerRadius: stage.px(32), style: .continuous))
        }
        .opacity(active ? 1 : 0.25)
        .accessibilityHidden(true)
    }
}

/// One numbered step of a ``QrPage``, with the address to type where there is one (`PhoneStep`).
struct PhoneKeyStep: View {
    let number: Int
    let text: String
    var url: String?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(alignment: .top, spacing: stage.px(20)) {
            // The step number: a small accent disc, like the selected badge of a device circle
            Text("\(number)")
                .font(DelosFonts.unbounded(stage.tpx(20)))
                .foregroundStyle(colors.onAccent.color)
                .frame(width: stage.px(44), height: stage.px(44))
                .background(Circle().fill(colors.accent.color))
            VStack(alignment: .leading, spacing: stage.px(14)) {
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(24)))
                    .foregroundStyle(colors.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let url {
                    let shape = RoundedRectangle(cornerRadius: stage.px(18), style: .continuous)
                    Text(url)
                        .font(DelosFonts.figtree(stage.tpx(22), .semibold).monospacedDigit())
                        .foregroundStyle(colors.accent2Text.color)
                        .padding(.horizontal, stage.px(20))
                        .padding(.vertical, stage.px(12))
                        .background {
                            GlassShape(shape, tint: colors.surface2, role: .badge)
                                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                        }
                }
            }
            .padding(.top, stage.px(6))
        }
    }
}

/// The ``QrPage``'s column on a full-size stage (Android PhoneKeyScreen.kt `PhoneKeyLayout`, stage pixels): the title and its
/// note, the QR card beside the steps card, the status lines and the pill, ``gap`` apart, centred in the content area. The steps
/// card is at least as tall as the QR card and grows with its steps (``stepsHeight(_:qr:)``); nothing in it is cut. Where the column
/// is taller than the area (``fit(area:head:steps:status:)``; 16:10 at 120 %), the gaps around the cards give way first, down to
/// ``gapFloor`` (L4), then the QR card gets smaller, down to ``qrMin`` and never under the steps card's own height (L12); the gap
/// above the pill keeps ``gap``, its focus gap. Where even that does not fit, ``plan(area:head:steps:status:stacked:)`` goes on to
/// the variants of DELOS for Apple (the status beside the pill, then a smaller QR card down to ``minQR``).
enum PhoneKeyLayout {
    static let gap = 36.0
    /// The least gap above and under the cards: the heading's own spacing (as the device page's and the benchmark's `FLOOR_HEAD`;
    /// Android `GAP_FLOOR`).
    static let gapFloor = 22.0
    static let headGap = 14.0
    static let qr = 360.0
    /// The QR card's least size in the column (L12; Android `QR_MIN`).
    static let qrMin = 280.0
    static let stepsWidth = 900.0
    static let stepsPadH = 52.0
    static let stepsPadV = 44.0
    static let stepGap = 26.0
    /// iPhone Duo's upright area: the steps card's padding, the least QR card and the gap around the cards.
    static let duoPad = 28.0, duoMinQR = 172.0, duoGap = 24.0, duoLowQR = 280.0, duoTentQR = 230.0, duoTentGap = 14.0

    /// ``plan(area:head:steps:status:stacked:)`` there: everything one under the other, the QR card with the room the texts leave.
    static func duoPlan(area: Double, head: Double, steps: Double, status: Double) -> (inline: Bool, qr: Double, gap: Double) {
        guard head > 0, steps > 0 else { return (true, duoMinQR, duoGap) }
        let texts = head + duoGap + stackedGap + steps + 2 * duoPad + duoGap + max(status, FocusSpacing.pillHeight)
        return (true, min(max(area - texts - 2 * FocusSpacing.pillReach(), duoMinQR), qr), duoGap)
    }

    /// The [gap] above and under the cards and the QR card's [qr] size (Android `PhoneKeyLayout.Fit`).
    struct Fit: Equatable, Sendable {
        var gap: Double
        var qr: Double

        static let full = Fit(gap: PhoneKeyLayout.gap, qr: PhoneKeyLayout.qr)
    }

    /// The steps card's height for steps [steps] tall together (their gaps included) beside a QR card [qr] high.
    static func stepsHeight(_ steps: Double, qr: Double = qr) -> Double { max(qr, steps + 2 * stepsPadV) }

    /// The column's height with the cards side by side: the title and note [head] tall, the cards with steps [steps] tall, the status
    /// lines [status] tall and the pill, with [fit]'s gaps and QR card (Android `blockHeight`).
    static func blockHeight(head: Double, steps: Double, status: Double, fit: Fit = .full) -> Double {
        head + fit.gap + stepsHeight(steps, qr: fit.qr) + fit.gap + status + gap + FocusSpacing.pillHeight
    }

    /// The gaps and QR card for an [area] high content area: today's where the column fits, else tighter gaps, then a smaller QR card
    /// (Android `fit`).
    static func fit(area: Double, head: Double, steps: Double, status: Double) -> Fit {
        let over = blockHeight(head: head, steps: steps, status: status) - area
        if over <= 0 { return .full }
        let gap = max(gapFloor, Self.gap - over / 2)
        let left = over - 2 * (Self.gap - gap)
        let qr = max(Self.qr - max(left, 0), max(qrMin, min(Self.qr, steps + 2 * stepsPadV)))
        return Fit(gap: gap, qr: qr)
    }

    /// Between the status lines and the pill when they share a row (the inline variant).
    static let inlineGap = 56.0
    /// Between the QR card and the steps card when they stand one under the other (a narrow stage).
    static let stackedGap = 32.0
    /// The smallest QR card of the short variant: still read by a phone camera at arm's length.
    static let minQR = 240.0

    /// The cards' height: side by side the taller of the QR card and the steps card ([steps] its content), stacked both.
    static func cardsHeight(qr: Double, steps: Double, stacked: Bool) -> Double {
        let stepsCard = steps + 2 * stepsPadV
        return stacked ? qr + stackedGap + stepsCard : max(qr, stepsCard)
    }

    /// The column's height: the title and note [head] tall, the cards, the status lines [status] tall and the pill, one under the
    /// other, or ([inline]) the status beside the pill.
    static func blockHeight(head: Double, cards: Double, status: Double, inline: Bool) -> Double {
        let last = inline ? max(status, FocusSpacing.pillHeight) : status + gap + FocusSpacing.pillHeight
        return head + gap + cards + gap + last
    }

    /// The layout for a content area [area] high: [inline] (the status beside the pill), the QR card's side and the gap above and
    /// under the cards. The full column; with the cards side by side Android's fit (``fit(area:head:steps:status:)``: tighter gaps,
    /// then a smaller QR card down to ``qrMin``); then the status beside the pill (L6); then that with the QR as large as the rest
    /// leaves it, at least ``minQR``. Before the parts are measured ([head] 0) the full column.
    static func plan(area: Double, head: Double, steps: Double, status: Double, stacked: Bool) -> (inline: Bool, qr: Double, gap: Double) {
        guard head > 0 else { return (false, qr, gap) }
        func block(_ qrSide: Double, _ inline: Bool) -> Double {
            blockHeight(head: head, cards: cardsHeight(qr: qrSide, steps: steps, stacked: stacked), status: status, inline: inline)
        }
        if block(qr, false) <= area { return (false, qr, gap) }
        if !stacked {
            let fit = Self.fit(area: area, head: head, steps: steps, status: status)
            if blockHeight(head: head, steps: steps, status: status, fit: fit) <= area + 0.01 { return (false, fit.qr, fit.gap) }
        }
        if block(qr, true) <= area { return (true, qr, gap) }
        // Stacked, the QR card's side counts in full; side by side only while it is the taller card
        let side = stacked ? area - block(0, true) : area - (block(qr, true) - qr)
        return (true, min(max(side, minQR), qr), gap)
    }
}
