import DelosData
import DelosHost
import SwiftUI

/// The panel of the unfolded iPhone Duo beside the screens that are no settings list (docs/ARCHITECTURE.md, "iPhone Duo"): what belongs to the shown
/// thing and is not in the column, in glass cards in the middle of the panel; under the fold of the clamshell in two columns that end level.
/// [bare]: the screen has no rail (the tutorial, the benchmark), so the panel has its room too.
struct DuoCards<Content: View>: View {
    var bare = false
    /// Columns under the fold; 1 for one wide card.
    var columns = 2
    @ViewBuilder let content: () -> Content
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage


    var body: some View {
        let low = duo?.pose == .clamshell, insets = DuoSettings.panel(stage, low: low, hints: DuoSettings.hints)
        let cards = DuoCardFlow(columns: low ? columns : 1, gap: stage.px(low ? 16 : 24)) { content() }
        ViewThatFits(in: .vertical) {
            cards
            ScrollView(.vertical, showsIndicators: false) { cards }.scrollEdgeFade(.vertical, FadeEdges(DuoSettings.panelTop))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, stage.px(insets.leading))
        .padding(.trailing, stage.px(insets.trailing - (bare && !low ? Duo.railWidth : 0)))
        .padding(.top, stage.px(insets.top))
        .padding(.bottom, stage.px(insets.bottom))
    }
}

/// Cards one under the other in [columns], each where the shorter column ends; the last card of a column reaches down to the longest one's end.
struct DuoCardFlow: Layout {
    let columns: Int
    let gap: CGFloat

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let columns = min(columns, max(subviews.count, 1)), side = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        var ends = Array(repeating: CGFloat(0), count: columns), frames: [CGRect] = [], last = Array(repeating: 0, count: columns)
        for (index, view) in subviews.enumerated() {
            let column = ends.indices.min { ends[$0] < ends[$1] } ?? 0
            let height = view.sizeThatFits(ProposedViewSize(width: side, height: nil)).height
            let y = ends[column] == 0 ? 0 : ends[column] + gap
            frames.append(CGRect(x: CGFloat(column) * (side + gap), y: y, width: side, height: height))
            ends[column] = y + height
            last[column] = index
        }
        let height = ends.max() ?? 0
        if !frames.isEmpty { for index in last { frames[index].size.height = height - frames[index].minY } }
        return (frames, height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: places(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, places(bounds.width, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// One glass card of the panel, [title] in capitals over its content.
struct DuoCard<Content: View>: View {
    var title: String?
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
            content()
        }
        .padding(.horizontal, stage.px(DuoSettings.panelPad - 6))
        .padding(.vertical, stage.px(low ? 26 : DuoSettings.panelPad - 6))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            GlassShape(shape, tint: colors.surface, role: .panel)
                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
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
                    Text(value).font(DelosFonts.figtree(stage.tpx(23))).foregroundStyle(colors.text2.color)
                }
            }
            if action != nil { SymbolView(symbol: Symbols.chevronRight, size: 24, color: colors.text3) }
        }
        .lineLimit(2)
        .frame(minHeight: stage.px(action == nil ? 54 : 77))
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
                HStack(alignment: .top, spacing: stage.px(24)) {
                    number(played.eyebrowTime, played.full.number, played.full.unit)
                    number(played.eyebrowLast, played.last, "")
                }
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
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: stage.px(56)), count: low && others == 0 ? 2 : 1), spacing: 0) {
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

    private func number(_ eyebrow: String, _ big: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: stage.px(8)) {
            Text(eyebrow).font(DelosFonts.figtree(stage.tpx(19.5), .semibold)).tracking(stage.tpx(19.5) * 0.08).foregroundStyle(colors.text3.color)
            HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
                Text(big).font(DelosFonts.unbounded(stage.tpx(unit.isEmpty ? 28 : 44))).foregroundStyle(colors.text.color)
                if !unit.isEmpty { Text(unit).font(DelosFonts.figtree(stage.tpx(24))).foregroundStyle(colors.text2.color) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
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

    private var host: HostRecord? {
        if let hostID { return actions.hosts.host(hostID) }
        let paired = DevicesLogic.paired(actions.hosts.hosts)
        return paired.first { focus.focused == AnyHashable(StartScreen.pcID($0.id)) } ?? paired.first
    }

    var body: some View {
        if let host, hostID != nil || focus.focused != AnyHashable("pair") {
            let active = host.id == actions.libraryHostID, online = host.reachability == .online
            let apps = actions.hosts.apps[host.id] ?? []
            DuoCards {
                DuoCard {
                    HStack(spacing: stage.px(24)) {
                        ZStack {
                            Circle().fill(colors.accent.color)
                            SymbolView(symbol: Symbols.desktopWindows, size: 50, color: colors.onAccent, filled: true)
                        }
                        .frame(width: stage.px(92), height: stage.px(92))
                        VStack(alignment: .leading, spacing: stage.px(6)) {
                            Text(host.name).font(DelosFonts.unbounded(stage.tpx(32))).foregroundStyle(colors.text.color).lineLimit(2)
                            HStack(spacing: stage.px(10)) {
                                if online { Circle().fill(RGBA.onlineGreen.color).frame(width: stage.px(14), height: stage.px(14)) }
                                Text(DevicesLogic.status(host, active: active)).font(DelosFonts.figtree(stage.tpx(24))).foregroundStyle(colors.text2.color)
                            }
                        }
                    }
                    VStack(spacing: 0) {
                        // The addresses are what a player types elsewhere; nothing that is not known takes a line
                        if let address = host.activeAddress ?? host.localAddress ?? host.manualAddress { DuoLine(icon: Symbols.networkCheck, label: address.description) }
                        if host.customName != nil { DuoLine(icon: Symbols.badge, label: host.serverName) }
                        if let version = host.appVersion { DuoLine(icon: Symbols.version, label: version) }
                    }
                }
                let recent = recentApps(host, apps)
                if recent.isEmpty {
                    if apps.isEmpty { if hostID == nil { PairWays() } } else {
                        DuoCard {
                            VStack(spacing: 0) { ForEach(apps.prefix(8), id: \.id) { app in DuoLine(icon: Symbols.sportsEsports, label: app.title) } }
                        }
                    }
                } else {
                    DuoCard(title: L("playtime_eyebrow_last")) {
                        VStack(spacing: 0) {
                            ForEach(recent, id: \.id) { app in
                                DuoLine(icon: Symbols.sportsEsports, label: app.title, value: PlaytimeTexts(actions.playtime(hostID: host.id, appID: app.id)).last)
                            }
                        }
                    }
                }
            }
        } else {
            PairDuoSide()
        }
    }

    private func recentApps(_ host: HostRecord, _ apps: [HostApp]) -> [HostApp] {
        apps.map { ($0, actions.playtime(hostID: host.id, appID: $0.id).lastStreamed) }.filter { $0.1 != nil }.sorted { $0.1! > $1.1! }.prefix(6).map(\.0)
    }
}

/// Beside pairing: the three ways to add a PC.
struct PairDuoSide: View {
    var body: some View { DuoCards(columns: 1) { PairWays() } }
}

private struct PairWays: View {
    @ViewBuilder var body: some View {
        way(Symbols.dialpad, "pairing_pc_with_pin", "pairing_pin_note")
        way(Symbols.password, "pairing_pc_with_code", "pairing_otp_note")
        way(Symbols.addAddress, "pairing_pc_address", "devices_address_note")
    }

    private func way(_ icon: String, _ title: String, _ text: String) -> some View {
        DuoCard {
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
    private static let pad = 20.0
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        let model = DuoProfileDraft.shared, low = duo?.pose == .clamshell, columns = low ? 8 : 4
        let cell = (stage.width - stage.safe.trailing - 2 * Duo.margin - 2 * Self.pad) / Double(columns), side = min(cell * 0.76, 108)
        DuoCards(columns: 1) {
            DuoCard {
                VStack(spacing: stage.px(low ? 44 : 36)) {
                    ForEach(Array(stride(from: 0, to: Avatar.all.count, by: columns)), id: \.self) { row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Avatar.all[row..<min(row + columns, Avatar.all.count)]) { avatar in
                                FocusItem(id: CreateProfileScreen.avatarID(avatar.index), model: focus, action: { model.pick(avatar.index) }) { focused in
                                    CircleItem(icon: avatar.icon, label: avatar.label, big: false, avatar: avatar, selected: avatar.index == model.avatar,
                                               diameter: side, width: cell, labelSize: 22, focused: focused)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, stage.px(14))
                .padding(.horizontal, -stage.px(DuoSettings.panelPad - 6 - Self.pad))
                .glideRingHost(focusScale: CircleRowLayout.focusScale)
            }
        }
    }
}

// MARK: The key from a phone

/// The address of the open key page, for the panel; nil while there is none to scan.
@MainActor @Observable final class DuoPhoneKeyCode {
    static let shared = DuoPhoneKeyCode()
    var url: String?
}

/// Beside the key page, which has its steps: its code as large as the panel, to be scanned from farther away, and what happens with the key.
struct PhoneKeyDuoSide: View {
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        let url = DuoPhoneKeyCode.shared.url
        if duo?.pose == .clamshell {
            DuoCards(columns: 1) {
                DuoCard {
                    HStack(spacing: stage.px(48)) {
                        PhoneKeyQRCard(url: url, active: url != nil, size: Self.low)
                        VStack(spacing: stage.px(20)) { what }
                    }
                }
            }
        } else {
            DuoCards {
                PhoneKeyQRCard(url: url, active: url != nil, size: stage.width - stage.safe.trailing - 2 * Duo.margin)
                DuoCard { what }
            }
        }
    }

    /// The code's side under the fold.
    private static let low = 480.0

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
            DuoCard {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: stage.px(56)), count: duo?.pose == .clamshell ? 2 : 1), spacing: stage.px(18)) {
                    ForEach(abilities.compactMap { ability in SettingsCatalog.spec(ability.id).map { ($0, ability.on) } }, id: \.0.id) { spec, on in
                        HStack(spacing: stage.px(18)) {
                            DuoLine(icon: spec.icon, label: spec.label)
                            // What the device can do, not whether it is switched on
                            SymbolView(symbol: on ? Symbols.checkCircle : Symbols.close, size: 34, color: on ? .onlineGreen : colors.text3)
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
