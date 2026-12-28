import DelosData
import DelosHost
import SwiftUI

/// The panel of the unfolded iPhone Duo beside the screens that are no settings list (docs/ARCHITECTURE.md, "iPhone Duo"): what belongs to the shown
/// thing and is not in the column, in glass cards on the column's middle line; under the fold of the clamshell in rows of two.
/// [bare]: the screen has no rail (the tutorial, the benchmark), so the panel has its room too.
struct DuoCards<Content: View>: View {
    var bare = false
    /// Columns under the fold; 1 for one wide card.
    var columns = 2
    @ViewBuilder let content: () -> Content
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage


    var body: some View {
        let low = duo?.pose == .clamshell, insets = DuoSettings.panel(stage, low: low)
        let bottom = insets.bottom
        let cards = DuoCardFlow(columns: low ? columns : 1, gap: stage.px(Self.gap)) { content() }
        ViewThatFits(in: .vertical) {
            // In the middle of the content area, as the column; taller ones have the whole panel
            cards.padding(.top, stage.px(low ? ScreenInsets.gapBottom : stage.contentArea().top)).padding(.bottom, stage.px(bottom))
            cards.padding(.top, stage.px(insets.top)).padding(.bottom, stage.px(bottom))
            ScrollView(.vertical, showsIndicators: false) { cards }.scrollEdgeFade(.vertical, FadeEdges(DuoSettings.panelTop))
                .padding(.top, stage.px(insets.top)).padding(.bottom, stage.px(bottom))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, stage.px(insets.leading))
        .padding(.trailing, stage.px(insets.trailing - (bare && !low ? Duo.railWidth : 0)))
    }

    /// Between two cards, and from a card's edge to what is in it.
    static var gap: Double { FocusSpacing.air }
    static var pad: Double { 32 }
}

/// Cards in rows of [columns] in their own order, each row as high as its highest card; one left over has the whole row.
struct DuoCardFlow: Layout {
    let columns: Int
    let gap: CGFloat

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = [], y = CGFloat(0)
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let row = subviews[start..<min(start + columns, subviews.count)], count = CGFloat(row.count)
            let side = (width - gap * (count - 1)) / count
            let height = row.map { $0.sizeThatFits(ProposedViewSize(width: side, height: nil)).height }.max() ?? 0
            for column in 0..<row.count { frames.append(CGRect(x: CGFloat(column) * (side + gap), y: y, width: side, height: height)) }
            y += height + gap
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: frames(width, subviews).last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// One glass card of the panel, [title] in capitals over its content.
struct DuoCard<Content: View>: View {
    var title: String?
    /// A list of plain ``DuoLine``s: the card's padding is measured to their texts, not to the lines' height.
    var list = false
    /// Its name among what travels between iPhone Duo's layouts, where it has no title.
    var name = ""
    /// Its content travels by itself, in and out of the card.
    var open = false
    @ViewBuilder let content: () -> Content
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let low = duo?.pose == .clamshell
        let shape = RoundedRectangle(cornerRadius: stage.px(DuoSettings.panelCorner))
        VStack(alignment: .leading, spacing: stage.px(low ? 14 : 20)) {
            if let title {
                Text(title.uppercased(with: .current))
                    .font(DelosFonts.figtree(stage.tpx(19.5), .semibold))
                    .tracking(stage.tpx(19.5) * 0.08)
                    .foregroundStyle(colors.accentText.color)
            }
            content().padding(.vertical, list ? -stage.px(DuoLine.slack) : 0)
        }
        .duoInk()
        .padding(stage.px(DuoCards<EmptyView>.pad))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            DuoSurface {
                GlassShape(shape, tint: colors.surface, role: .panel)
                    .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
            .duoTravel(open ? element : nil)
        }
        .duoTravel(open ? nil : element, look: [stage.width, low ? 1 : 0], surface: true)
    }

    private var element: String { "card-\(title ?? name)" }
}

/// A line of a card: an icon, a name and its value; with [action] it opens something.
struct DuoLine: View {
    let icon: String
    let label: String
    var value = ""
    var tint: RGBA?
    var action: (@MainActor () -> Void)?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// 44 points for one that opens something.
    static let plain = 54.0, target = 77.0
    /// Over and under a plain one's text.
    static let slack = 10.0
    private var height: Double { action == nil ? Self.plain : Self.target }

    var body: some View {
        if let action {
            Button(action: action) { line }.pressButton().focusable(false)
        } else {
            line.accessibilityElement(children: .combine)
        }
    }

    private var line: some View {
        HStack(spacing: stage.px(18)) {
            SymbolView(symbol: icon, size: 30, color: tint ?? colors.accent2Text).frame(width: stage.px(36))
            if value.isEmpty {
                name.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                DuoNameValue(gap: stage.px(20), lineGap: stage.px(2)) {
                    name
                    DotLines(value).font(DelosFonts.figtree(stage.tpx(23))).foregroundStyle(colors.text2.color)
                }
            }
            if action != nil { SymbolView(symbol: Symbols.chevronRight, size: 24, color: colors.text3) }
        }
        .lineLimit(2)
        .frame(minHeight: stage.px(height))
        .contentShape(Rectangle())
    }

    private var name: some View {
        Text(label)
            .font(DelosFonts.figtree(stage.tpx(24), .semibold))
            .foregroundStyle(colors.text.color)
            .multilineTextAlignment(.leading)
    }
}

/// A text of a card.
private struct DuoText: View {
    let text: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(24)))
            .lineSpacing(stage.tpx(24) * 0.3)
            .foregroundStyle(colors.text2.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Profile

/// Beside the profile: how long it has streamed, everyone's profile to switch to, and how it streams.
struct ProfileDuoSide: View {
    let actions: ShellActions
    @State private var device = StreamDevice.last
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The settings that say most about a stream, as many as the panel has room for.
    private static let settings = [StreamSettingsForm.resolution, StreamSettingsForm.frameRate, StreamSettingsForm.bitrate, StreamSettingsForm.codec,
                                   StreamSettingsForm.hdr, "list_audio_config", StreamSettingsForm.framePacing, "list_video_scale_mode"]

    var body: some View {
        let current = actions.profiles.current, played = PlaytimeTexts(actions.profilePlaytime())
        let low = duo?.pose == .clamshell, others = actions.profiles.profiles.all.count - 1
        // Under the fold the profiles to switch to stand beside the settings; without one the settings have the whole width
        DuoCards(columns: others > 0 ? 2 : 1) {
            DuoCard {
                // Both values on one line, whatever their eyebrows take
                Grid(alignment: .topLeading, horizontalSpacing: stage.px(columnGap), verticalSpacing: stage.px(8)) {
                    GridRow { eyebrow(played.eyebrowTime); eyebrow(played.eyebrowLast) }
                    GridRow(alignment: .firstTextBaseline) { value(played.full.number, played.full.unit); value(played.last, "") }
                }
                .accessibilityElement(children: .combine)
            }
            // The column shows the current profile; the others are there to switch to
            if others > 0 {
                DuoCard(title: L("profile_menu_title")) {
                    VStack(spacing: stage.px(8)) {
                        ForEach(actions.profiles.profiles.all) { profile in
                            Button {
                                guard profile.id != current?.id else { return }
                                actions.profiles.switchTo(profile.id)
                                actions.toasts.show(L("profile_playing_as", profile.name), icon: Symbols.accountCircle)
                            } label: {
                                HStack(spacing: stage.px(20)) {
                                    AvatarBadge(avatar: .of(profile.avatar), size: 72, iconSize: 38)
                                    Text(profile.name).font(DelosFonts.figtree(stage.tpx(26), .semibold)).foregroundStyle(colors.text.color).lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if profile.id == current?.id { SymbolView(symbol: Symbols.check, size: 30, color: colors.accentText) }
                                }
                                .frame(minHeight: stage.px(88))
                                .contentShape(Rectangle())
                            }
                            .pressButton()
                            .focusable(false)
                            .accessibilityAddTraits(profile.id == current?.id ? .isSelected : [])
                        }
                    }
                }
            }
            if let current {
                let form = StreamSettingsForm(settings: actions.streams.load(profile: current.id), device: device ?? .current)
                let shown = Self.settings.compactMap(form.catalogRow).prefix(low ? 6 - min(others, 1) : max(Self.settings.count - others, 4))
                DuoCard(title: L("settings_screen_title")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: stage.px(columnGap)), count: low && others == 0 ? 2 : 1), spacing: 0) {
                        ForEach(shown) { row in
                            DuoLine(icon: row.icon, label: row.label, value: row.accessibilityValue) {
                                go { actions.navigator.openFromNavigation(.settings, focus: AnyHashable(row.id)) }
                            }
                        }
                    }
                }
            }
        }
        // The values are the ones of the display the app is on
        .task(id: duo?.window.size) { device = .current }
    }

    /// Between two columns of a card, the same in both cards.
    private let columnGap = 56.0

    private func eyebrow(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(19.5), .semibold)).tracking(stage.tpx(19.5) * 0.08).foregroundStyle(colors.text3.color)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ big: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
            Text(big).font(DelosFonts.unbounded(stage.tpx(unit.isEmpty ? 28 : 44))).foregroundStyle(colors.text.color)
            if !unit.isEmpty { Text(unit).font(DelosFonts.figtree(stage.tpx(24))).foregroundStyle(colors.text2.color) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Devices

/// Beside the paired PCs, and beside pairing with one: the PC that has the focus (or [hostID]) with what DELOS knows of it and the apps played there last.
struct DevicesDuoSide: View {
    var hostID: String?
    let focus: FocusModel
    let actions: ShellActions
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The circle the focus was on last: the rail keeps it.
    @State private var shown: AnyHashable?

    private var host: HostRecord? {
        if let hostID { return actions.hosts.host(hostID) }
        let paired = DevicesLogic.paired(actions.hosts.hosts), at = Self.circle(focus.focused) ?? shown
        return at == AnyHashable("pair") ? nil : paired.first { at == AnyHashable(StartScreen.pcID($0.id)) } ?? paired.first
    }

    /// [focused] while it is one of the screen's circles.
    private static func circle(_ focused: AnyHashable?) -> AnyHashable? { StartScreen.cardKey(focused) == nil ? nil : focused }

    var body: some View {
        Group {
            if let host { details(host) } else { PairDuoSide() }
        }
        .onChange(of: focus.focused, initial: true) { _, now in if let now = Self.circle(now) { shown = now } }
    }

    /// What its circle does not say: where it is on the network and its apps.
    private func details(_ host: HostRecord) -> some View {
        let apps = actions.hosts.apps[host.id] ?? [], recent = recentApps(host, apps)
        let address = host.activeAddress ?? host.localAddress ?? host.manualAddress
        return DuoCards {
            if address != nil || host.customName != nil {
                DuoCard(title: host.name, list: true) {
                    VStack(spacing: 0) {
                        // The addresses are what a player types elsewhere
                        if let address { DuoLine(icon: Symbols.networkCheck, label: address.description) }
                        if host.customName != nil { DuoLine(icon: Symbols.badge, label: host.serverName) }
                    }
                }
            }
            if !recent.isEmpty {
                DuoCard(title: L("playtime_eyebrow_last"), list: true) {
                    VStack(spacing: 0) {
                        ForEach(recent, id: \.id) { app in
                            DuoLine(icon: Symbols.sportsEsports, label: app.title, value: PlaytimeTexts(actions.playtime(hostID: host.id, appID: app.id)).last)
                        }
                    }
                }
            } else if !apps.isEmpty {
                DuoCard(title: L("shell_hint_library_label"), list: true) {
                    VStack(spacing: 0) { ForEach(apps.prefix(6), id: \.id) { app in DuoLine(icon: Symbols.sportsEsports, label: app.title) } }
                }
            } else if hostID == nil {
                PairWays()
            }
        }
    }

    private func recentApps(_ host: HostRecord, _ apps: [HostApp]) -> [HostApp] {
        apps.map { ($0, actions.playtime(hostID: host.id, appID: $0.id).lastStreamed) }.filter { $0.1 != nil }.sorted { $0.1! > $1.1! }.prefix(6).map(\.0)
    }
}

/// Beside pairing: the three ways to add a PC.
struct PairDuoSide: View {
    var body: some View { DuoCards { PairWays() } }
}

private struct PairWays: View {
    @ViewBuilder var body: some View {
        way(Symbols.dialpad, "pairing_pc_with_pin", "pairing_pin_note")
        way(Symbols.password, "pairing_pc_with_code", "pairing_otp_note")
        way(Symbols.addAddress, "pairing_pc_address", "devices_address_note")
    }

    private func way(_ icon: String, _ title: String, _ text: String) -> some View {
        DuoCard(name: title) {
            DuoLine(icon: icon, label: L(title))
            DuoText(text: L(text))
        }
    }
}

// MARK: Creating a profile

/// The profile being made, for the panel.
@MainActor @Observable final class DuoProfileDraft {
    static let shared = DuoProfileDraft()
    private(set) var avatar = 0
    @ObservationIgnored private(set) var pick: (Int) -> Void = { _ in }

    func show(_ avatar: Int, pick: @escaping (Int) -> Void) {
        self.pick = pick
        if self.avatar != avatar { self.avatar = avatar }
    }
}

/// Beside "Who's playing?", whose column shows the profile as it will look: all avatars at once. They are the screen's own focus items, so a
/// controller goes over to them.
struct CreateProfileDuoSide: View {
    let focus: FocusModel
    /// From the grid to the card's sides: a focused circle's reach and the focus air.
    private static let pad = 27.0
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        let model = DuoProfileDraft.shared, low = duo?.pose == .clamshell, columns = low ? 8 : 4
        let insets = DuoSettings.panel(stage, low: low)
        let cell = (stage.width - stage.safe.trailing - insets.leading - insets.trailing - 2 * Self.pad) / Double(columns), side = min((cell - CircleRowLayout.ring - FocusSpacing.air) / CircleRowLayout.focusScale, 108)
        DuoCards(columns: 1) {
            DuoCard(name: "avatars", open: true) {
                VStack(spacing: stage.px(low ? 44 : 36)) {
                    ForEach(Array(stride(from: 0, to: Avatar.all.count, by: columns)), id: \.self) { row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Avatar.all[row..<min(row + columns, Avatar.all.count)]) { avatar in
                                FocusItem(id: CreateProfileScreen.avatarID(avatar.index), model: focus, action: { model.pick(avatar.index) }) { focused in
                                    CircleItem(icon: avatar.icon, label: avatar.label, big: false, avatar: avatar, selected: avatar.index == model.avatar,
                                               diameter: side, width: cell, labelSize: 22, spill: 32, focused: focused)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, stage.px(14))
                .padding(.horizontal, -stage.px(DuoCards<EmptyView>.pad - Self.pad))
                .glideRingHost(focusScale: CircleRowLayout.focusScale)
            }
        }
    }
}

// MARK: The key from a phone

/// The address of the open page around a code (``QrPage``), for the panel; nil while there is none to scan.
@MainActor @Observable final class DuoPhoneKeyCode {
    static let shared = DuoPhoneKeyCode()
    var url: String?
}

/// Beside a page around a code, which has its steps: the code as large as the panel, to be scanned from farther away; for the key ([key]) with what
/// happens with it.
struct PhoneKeyDuoSide: View {
    let key: Bool
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        let url = DuoPhoneKeyCode.shared.url
        if duo?.pose == .clamshell {
            // As high as the panel lets it be with its card's padding
            let insets = DuoSettings.panel(stage, low: true), side = stage.height - insets.top - insets.bottom
            if key {
                DuoCards(columns: 1) {
                    DuoCard {
                        HStack(spacing: stage.px(48)) {
                            PhoneKeyQRCard(url: url, active: url != nil, size: side - 2 * DuoCards<EmptyView>.pad)
                            VStack(spacing: stage.px(20)) { what }
                        }
                    }
                }
            } else {
                PhoneKeyQRCard(url: url, active: url != nil, size: side)
                    .duoTravel("qr")
                    .frame(maxWidth: .infinity)
                    .padding(.top, stage.px(insets.top))
                    .padding(.bottom, stage.px(insets.bottom))
            }
        } else {
            DuoCards {
                PhoneKeyQRCard(url: url, active: url != nil, size: stage.width - stage.safe.trailing - 2 * Duo.margin).duoTravel("qr")
                if key { DuoCard { what } }
            }
        }
    }

    @ViewBuilder private var what: some View {
        DuoLine(icon: Symbols.key, label: L("phone_key_step_save"))
        DuoText(text: L("phone_key_privacy"))
    }
}

// MARK: The device

/// Beside the device's details and its benchmark: what it can do in a stream.
struct DeviceDuoSide: View {
    @State private var device = StreamDevice.last
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let device = device ?? .current
        let abilities: [(id: String, on: Bool)] = [
            (StreamSettingsForm.hdr, device.hdrDisplay), (SettingKey.upscaler.rawValue, device.upscaler), (SettingKey.frameGeneration.rawValue, device.upscaler),
            (SettingKey.pyroWaveChroma.rawValue, device.pyroWave), ("checkbox_enable_pip", device.pictureInPicture),
            (SettingKey.gamepadMotionFallback.rawValue, device.deviceMotion),
        ]
        DuoCards(bare: true, columns: 1) {
            DuoCard(title: L("device_details_your_device"), list: true) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: stage.px(56)), count: duo?.pose == .clamshell ? 2 : 1), spacing: stage.px(18)) {
                    ForEach(abilities.compactMap { ability in SettingsCatalog.spec(ability.id).map { ($0, ability.on) } }, id: \.0.id) { spec, on in
                        HStack(spacing: stage.px(18)) {
                            DuoLine(icon: spec.icon, label: spec.label)
                            // What the device can do, not whether it is switched on
                            SymbolView(symbol: on ? Symbols.checkCircle : Symbols.close, size: 34, color: on ? colors.status.online : colors.text3)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(spec.label)
                        .accessibilityValue(L(on ? "common_on" : "common_off"))
                    }
                }
            }
        }
        .task(id: duo?.window.size) { self.device = .current }
    }
}

// MARK: The tutorial

/// The tutorial's lessons and where the player is, for the panel.
@MainActor @Observable final class DuoTutorialModel {
    struct Lesson: Equatable { var group: String, title: String }
    struct Course: Equatable { var lessons: [Lesson] = [], current: Int? }
    static let shared = DuoTutorialModel()
    var course = Course()
}

/// Beside the tutorial: its lessons, the finished ones checked and the present one lit.
struct TutorialDuoSide: View {
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let course = DuoTutorialModel.shared.course, all = Array(course.lessons.enumerated())
        // Under the fold the lessons go on in a second column
        let half = duo?.pose == .clamshell ? (all.count + 1) / 2 : all.count
        if !all.isEmpty {
            DuoCards(bare: true, columns: 1) {
                DuoCard {
                    HStack(alignment: .top, spacing: stage.px(56)) {
                        lessons(all.prefix(half), current: course.current)
                        if half < all.count { lessons(all.suffix(from: half), current: course.current) }
                    }
                }
            }
            // It comes after iPhone Duo's own lessons, whose stage stood here
            .transition(.opacity)
        }
    }

    private func lessons(_ lessons: ArraySlice<(offset: Int, element: DuoTutorialModel.Lesson)>, current: Int?) -> some View {
        VStack(alignment: .leading, spacing: stage.px(30)) {
            ForEach(lessons, id: \.offset) { index, lesson in
                let done = index < (current ?? 0), now = index == current
                HStack(spacing: stage.px(24)) {
                    ZStack {
                        Circle().fill((now ? colors.accent : colors.text.opacity(done ? 0.12 : 0.06)).color)
                        if done { SymbolView(symbol: Symbols.check, size: 32, color: colors.accentText) } else {
                            Text(verbatim: "\(index + 1)").font(DelosFonts.unbounded(stage.tpx(26))).foregroundStyle((now ? colors.onAccent : colors.text3).color)
                        }
                    }
                    .frame(width: stage.px(68), height: stage.px(68))
                    VStack(alignment: .leading, spacing: stage.px(4)) {
                        Text(lesson.group).font(DelosFonts.figtree(stage.tpx(20), .semibold)).foregroundStyle(colors.text3.color)
                        Text(lesson.title).font(DelosFonts.figtree(stage.tpx(27), .semibold)).foregroundStyle((now || done ? colors.text : colors.text2).color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
