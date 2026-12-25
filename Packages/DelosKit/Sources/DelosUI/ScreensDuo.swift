import DelosData
import DelosHost
import SwiftUI

/// The left half of the opened iPhone Duo beside the screens that are no settings list (docs/ARCHITECTURE.md, "iPhone Duo"): what belongs to the shown
/// thing and is not on the right half, in glass cards from the top.
struct DuoCards<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage

    var body: some View {
        let column = VStack(alignment: .leading, spacing: stage.px(24)) { content() }.frame(maxWidth: .infinity, alignment: .topLeading)
        ViewThatFits(in: .vertical) {
            column
            ScrollView(.vertical, showsIndicators: false) { column }.scrollEdgeFade(.vertical, FadeEdges(DuoSettings.panelTop))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, stage.px(Duo.margin + stage.safe.leading))
        .padding(.trailing, stage.px(Duo.margin))
        .padding(.top, stage.px(DuoSettings.panelTop))
        .padding(.bottom, stage.px(stage.safe.bottom + Duo.margin))
    }
}

/// One glass card of the left half, [title] in capitals over its content.
struct DuoCard<Content: View>: View {
    var title: String?
    @ViewBuilder let content: () -> Content
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(DuoSettings.panelCorner))
        VStack(alignment: .leading, spacing: stage.px(20)) {
            if let title {
                Text(title.uppercased(with: .current))
                    .font(DelosFonts.figtree(stage.tpx(19.5), .semibold))
                    .tracking(stage.tpx(19.5) * 0.08)
                    .foregroundStyle(colors.accentText.color)
            }
            content()
        }
        .padding(stage.px(DuoSettings.panelPad - 6))
        .frame(maxWidth: .infinity, alignment: .topLeading)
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
            Text(label)
                .font(DelosFonts.figtree(stage.tpx(24), .semibold))
                .foregroundStyle(colors.text.color)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !value.isEmpty {
                Text(value).font(DelosFonts.figtree(stage.tpx(23))).foregroundStyle(colors.text2.color).multilineTextAlignment(.trailing)
            }
            if action != nil { SymbolView(symbol: Symbols.chevronRight, size: 24, color: colors.text3) }
        }
        .lineLimit(2)
        .frame(minHeight: stage.px(action == nil ? 54 : 77))
        .contentShape(Rectangle())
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
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let current = actions.profiles.current, played = PlaytimeTexts(actions.profilePlaytime())
        DuoCards {
            DuoCard {
                HStack(alignment: .top, spacing: stage.px(24)) {
                    number(played.eyebrowTime, played.full.number, played.full.unit)
                    number(played.eyebrowLast, played.last, "")
                }
            }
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
            if let current {
                let form = StreamSettingsForm(settings: actions.streams.load(profile: current.id), device: StreamDevice.last ?? .current)
                DuoCard(title: L("settings_screen_title")) {
                    VStack(spacing: 0) {
                        ForEach([StreamSettingsForm.resolution, StreamSettingsForm.frameRate, StreamSettingsForm.bitrate, StreamSettingsForm.codec].compactMap(form.catalogRow)) { row in
                            DuoLine(icon: row.icon, label: row.label, value: row.accessibilityValue) {
                                go { actions.navigator.openFromNavigation(.settings, focus: AnyHashable(row.id)) }
                            }
                        }
                    }
                }
            }
        }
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
        if let host {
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
                    if apps.isEmpty { PairWays() } else {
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
    var body: some View { DuoCards { PairWays() } }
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

/// The profile being made, for the left half.
@MainActor @Observable final class DuoProfileDraft {
    struct Draft: Equatable { var name: String, avatar: Int }
    static let shared = DuoProfileDraft()
    private(set) var draft = Draft(name: "", avatar: 0)
    @ObservationIgnored private(set) var pick: (Int) -> Void = { _ in }

    func show(_ draft: Draft, pick: @escaping (Int) -> Void) {
        self.pick = pick
        if self.draft != draft { self.draft = draft }
    }
}

/// Beside "Who's playing?": the profile as it will look, large, and all avatars at once.
struct CreateProfileDuoSide: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let model = DuoProfileDraft.shared
        DuoCards {
            DuoCard {
                VStack(spacing: stage.px(24)) {
                    AvatarBadge(avatar: .of(model.draft.avatar), size: 280, iconSize: 150)
                    Text(model.draft.name).font(DelosFonts.unbounded(stage.tpx(40))).foregroundStyle(colors.text.color).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
            DuoCard {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: stage.px(20)), count: 4), spacing: stage.px(20)) {
                    ForEach(Avatar.all) { avatar in
                        let on = avatar.index == model.draft.avatar
                        Button { model.pick(avatar.index) } label: {
                            AvatarBadge(avatar: avatar, size: 112, iconSize: 60)
                                .overlay(Circle().strokeBorder(colors.accent.color, lineWidth: stage.px(5)).padding(-stage.px(8)).opacity(on ? 1 : 0))
                        }
                        .pressButton()
                        .focusable(false)
                        .accessibilityLabel(avatar.label)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }
}

// MARK: The key from a phone

/// The address of the open key page, for the left half; nil while there is none to scan.
@MainActor @Observable final class DuoPhoneKeyCode {
    static let shared = DuoPhoneKeyCode()
    var url: String?
}

/// Beside the key page: its code as large as the half, to be scanned from farther away, and what happens with the key.
struct PhoneKeyDuoSide: View {
    @Environment(\.stage) private var stage

    var body: some View {
        let url = DuoPhoneKeyCode.shared.url
        DuoCards {
            PhoneKeyQRCard(url: url, active: url != nil, size: stage.width - 2 * Duo.margin)
            DuoCard {
                DuoLine(icon: Symbols.key, label: L("phone_key_step_save"))
                DuoText(text: L("phone_key_privacy"))
            }
        }
    }
}

// MARK: The device

/// Beside the device's details and its benchmark: what it can do in a stream.
struct DeviceDuoSide: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let device = StreamDevice.last ?? .current
        let abilities: [(id: String, on: Bool)] = [
            (StreamSettingsForm.hdr, device.hdrDisplay), (SettingKey.upscaler.rawValue, device.upscaler), (SettingKey.frameGeneration.rawValue, device.upscaler),
            (SettingKey.pyroWaveChroma.rawValue, device.pyroWave), ("checkbox_enable_pip", device.pictureInPicture),
            (SettingKey.gamepadMotionFallback.rawValue, device.deviceMotion),
        ]
        DuoCards {
            DuoCard {
                VStack(spacing: stage.px(18)) {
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
    }
}

// MARK: The tutorial

/// The tutorial's lessons and where the player is, for the left half.
@MainActor @Observable final class DuoTutorialModel {
    struct Lesson: Equatable { var group: String, title: String }
    struct Course: Equatable { var lessons: [Lesson] = [], current: Int? }
    static let shared = DuoTutorialModel()
    var course = Course()
}

/// Beside the tutorial: its lessons, the finished ones checked and the present one lit.
struct TutorialDuoSide: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let course = DuoTutorialModel.shared.course
        if !course.lessons.isEmpty {
            DuoCards {
                DuoCard {
                    VStack(alignment: .leading, spacing: stage.px(30)) {
                        ForEach(Array(course.lessons.enumerated()), id: \.offset) { index, lesson in
                            let done = index < (course.current ?? 0), now = index == course.current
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
                }
            }
        }
    }
}
