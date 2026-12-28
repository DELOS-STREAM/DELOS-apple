import DelosData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// `#scr-profile` (`ProfileScreen` in DELOS for Android): the current profile with its avatar, and changing its avatar,
/// renaming it (the profile name dialog), switching to another one (the profiles menu), adding a profile or deleting
/// this one (at once, with Undo in the toast).
struct ProfileScreen: View {
    let profile: Profile
    let count: Int
    let focus: FocusModel
    let actions: ShellActions
    let onChangeAvatar: @MainActor () -> Void
    let onAdd: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    var body: some View {
        Group {
            if stage.duo != nil {
                // iPhone Duo beside its rail: the avatar as large as the two rows of actions leave it
                if let side = duoAvatar {
                    content(avatar: side, beside: false).compactVariant(stage, pad: duoPad)
                } else {
                    CenterColumn(gap: 54) { content(avatar: 96, beside: true) }
                }
            } else if stage.compact {
                // Smaller before scrolling (L12; Android ProfileScreen.kt, owner 2026-12-18): the full avatar, the avatar at 120 px, then
                // the avatar beside the name; the column scrolls only when none of them fits
                // Each variant is measured with the content area's padding against the whole window; the scrolling column is the last
                ViewThatFits(in: .vertical) {
                    content(avatar: duo?.pose == .tall ? 320 : 240 * stage.compactScale, beside: false).compactVariant(stage)
                    content(avatar: min(120, 240 * stage.compactScale), beside: false).compactVariant(stage)
                    content(avatar: 96, beside: true).compactVariant(stage)
                    CenterColumn(gap: 54) { content(avatar: 96, beside: true) }
                }
            } else {
                CenterColumn(gap: 54) { content(avatar: 240, beside: false) }
            }
        }
        .duoTravels(.shell)
    }

    /// Unfolded the content area has the full gaps already.
    private var duoPad: Double { duo?.unfolded == true ? 0 : CenterColumnLayout.scrollPad }

    /// The avatar's side beside the rail; nil where not even the smallest has room over the name on the closed device.
    private var duoAvatar: Double? {
        let sides = duo?.unfolded == true ? [180, 160, 140, 120, 100, 88.0] : [220, 180, 140.0]
        guard textsHeight > 0, labelsHeight > 0 else { return sides.last }
        let rest = textsHeight + labelsHeight + circlesAlone + 18 * stage.compactScale + CenterColumnLayout.gap(54, min: over, stage) + 2 * duoPad
        return sides.first { $0 + rest <= stage.contentArea().height } ?? (duo?.unfolded == true ? sides.last : nil)
    }

    /// Measured, stage pixels.
    @State private var textsHeight = 0.0
    /// The two rows of circles and the gap between them; a circle's distance to its label grows with it.
    private var circlesAlone: Double { (1 + CircleRowLayout.focusScale) * (small?.side ?? 0) + max(CircleRowLayout.duoRowGap, over) }
    /// The two rows of circles without the circles and the gap between them: the same closed and unfolded, so the avatar's size is right in the
    /// first frame.
    @State private var labelsHeight = 0.0

    @ViewBuilder private func content(avatar side: Double, beside: Bool) -> some View {
        let k = stage.scale
        VStack(spacing: stage.px(CenterColumnLayout.gap(54, min: over, stage))) {
            header(avatar: side, beside: beside)
            // The tent: a circle is narrower than its place, so the outer places reach into the margin
            circles.padding(.horizontal, duo?.pose == .tent ? -stage.px(18) : 0)
                .onGeometryChange(for: Double.self) { $0.size.height / k } action: { height in
                    if duo != nil { labelsHeight = height - circlesAlone }
                }
        }
        // The tent: centred between the top bar's ends, not in the window, whose camera side takes room from both
        .padding(.leading, duo?.pose == .tent ? -stage.px(max(stage.safe.trailing - stage.safe.leading, 0)) : 0)
        .padding(.trailing, duo?.pose == .tent ? -stage.px(max(stage.safe.leading - stage.safe.trailing, 0)) : 0)
    }

    @ViewBuilder private func header(avatar side: Double, beside: Bool) -> some View {
        let avatar = AvatarBadge(avatar: .of(profile.avatar), size: side, iconSize: side / 2)
            .background {
                // box-shadow: 0 30px 80px -24px glow: a blur of 80 (sigma 40) of the circle shrunk by the spread
                if !LightLook.on {
                    Circle().fill(colors.glow.color)
                        .padding(stage.px(24))
                        .blur(radius: stage.px(40))
                        .offset(y: stage.px(30))
                }
            }
            .duoTravel("avatar", size: side)
        let texts = VStack(alignment: beside ? .leading : .center, spacing: stage.px(18 * stage.compactScale)) {
            Text(profile.name)
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 48 : 64)))
                .tracking(-stage.tpx(stage.compact ? 48 : 64) * 0.01)
                .foregroundStyle(colors.text.color)
            Text(L("profile_signed_in", DeviceModel.name, count))
                .font(DelosFonts.figtree(stage.tpx(26)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(beside ? .leading : .center)
        }
        .duoTravel("profile", wraps: true, anchor: beside ? .topLeading : .top)
        if beside {
            HStack(spacing: stage.px(28)) { avatar; texts }
        } else {
            let k = stage.scale
            VStack(spacing: stage.px(18 * stage.compactScale)) {
                avatar
                texts.onGeometryChange(for: Double.self) { $0.size.height / k } action: { height in if duo != nil { textsHeight = height } }
            }
        }
    }

    /// iPhone Duo's sizes of the five actions and the gap between them: three and two, in the tent and above the fold in one row. A long name may reach
    /// into the gaps.
    private var small: (side: Double, item: Double, gap: Double)? {
        switch duo?.pose {
        case nil: nil
        case .tent?: (112, 178, 2)
        case .tall?: (CircleRowLayout.duoTallSmall, CircleRowLayout.duoTallItem, CircleRowLayout.duoTallGap)
        case .clamshell?: (CircleRowLayout.duoSmall, CircleRowLayout.duoSmallItem, CircleRowLayout.duoSmallLowGap)
        case .open? where duo?.unfolded == true, .book? where duo?.unfolded == true: (CircleRowLayout.duoOpenSmall, CircleRowLayout.duoSmallItem, CircleRowLayout.duoSmallGap)
        default: (CircleRowLayout.duoSmall, CircleRowLayout.duoSmallItem, CircleRowLayout.duoSmallGap)
        }
    }

    private var over: Double { small.flatMap { duo?.overCircles($0.side) } ?? 0 }

    private var circles: some View {
            CircleRow(duoGap: small?.gap ?? CircleRowLayout.duoGap, side: small?.side ?? CircleRowLayout.circle, item: small?.item) {
                FocusItem(id: "change-avatar", model: focus, action: onChangeAvatar) { focused in
                    CircleItem(icon: Symbols.face, label: L("profile_change_avatar"), big: false, diameter: small?.side, width: small?.item, spill: small == nil ? 0 : 40, focused: focused)
                }
                // The circles' places run left to right, as Android composes them (the name above is not part of the entrance)
                .staggerEntrance(index: 0)
                FocusItem(id: "rename", model: focus, action: actions.renameProfile) { focused in
                    CircleItem(icon: Symbols.edit, label: L("profile_rename"), big: false, diameter: small?.side, width: small?.item, spill: small == nil ? 0 : 40, focused: focused)
                }
                .staggerEntrance(index: 1)
                FocusItem(
                    id: "switch", model: focus, menu: { actions.profilesMenu() }, action: { actions.layers.openContextMenu(of: focus) }
                ) { focused in
                    CircleItem(icon: Symbols.switchAccount, label: L("profile_switch"), big: false, diameter: small?.side, width: small?.item, spill: small == nil ? 0 : 40, focused: focused)
                }
                .staggerEntrance(index: 2)
                FocusItem(id: "add", model: focus, action: onAdd) { focused in
                    CircleItem(icon: Symbols.personAdd, label: L("profile_add"), big: false, diameter: small?.side, width: small?.item, spill: small == nil ? 0 : 40, focused: focused)
                }
                .staggerEntrance(index: 3)
                FocusItem(id: "delete", model: focus, action: actions.deleteProfile) { focused in
                    CircleItem(icon: Symbols.delete, label: L("profile_delete"), big: false, diameter: small?.side, width: small?.item, spill: small == nil ? 0 : 40, focused: focused)
                }
                .staggerEntrance(index: 4)
            }
    }
}

/// The current profile at the top of the start screen (`ProfileChip` in DELOS for Android): the avatar, the name and a
/// chevron in a 68 px glass pill.
struct ProfileChip: View {
    let profile: Profile
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(14)) {
            AvatarBadge(avatar: .of(profile.avatar), size: 56, iconSize: 30)
            Text(profile.name)
                .font(DelosFonts.figtree(stage.tpx(24), .semibold))
                .foregroundStyle(colors.text.color)
                .lineLimit(stage.compact ? 1 : nil)
            SymbolView(symbol: Symbols.expandMore, size: 28, color: focused ? colors.accentText : colors.text3)
                .fixedSize()
        }
        .padding(.leading, stage.px(6))
        .padding(.trailing, stage.px(26))
        .frame(height: stage.px(68))
        .background {
            GlassShape(Capsule(), tint: colors.surface)
                .overlay(Capsule().strokeBorder(colors.pillLine.color, lineWidth: stage.px(1)))
                .background { RestShadow(focused: focused) }
        }
        .focusLook(focused, scale: 1.06, ring: 4, glowBlur: 40, glowY: 14, glowSpread: -12, gap: 4)
    }
}

/// What the device is, for "Signed in on this …" (Android shows its `Build.MODEL`).
enum DeviceModel {
    @MainActor static var name: String {
        #if canImport(UIKit)
        UIDevice.current.model
        #else
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #endif
    }
}
