import AVFAudio
import DelosData
import DelosInput
import SwiftUI

struct PlayStationSettingsScreen: View {
    var settings = PlayStationSettings()
    let focus: FocusModel
    let navigator: Navigator
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(Toasts.self) private var toasts: Toasts?
    @Environment(Layers.self) private var layers: Layers?
    @State private var tab = 0

    private var tabs: [TabSpec<Int>] {
        ["settings_tab_stream", "ps_settings_tab_picture", "ps_settings_tab_network", "settings_tab_controls", "settings_tab_audio"].enumerated().map {
            TabSpec(id: $0.offset, icon: [Symbols.cast, Symbols.monitor, Symbols.networkCheck, Symbols.sportsEsports, Symbols.graphicEq][$0.offset], label: L($0.element))
        }
    }
    private var focused: SettingRow? { rows.first { AnyHashable($0.id) == focus.focused } }
    var body: some View {
        let margin = SettingsLayout.margin(stage)
        let top = stage.compact ? SettingsLayout.compactListTop : SettingsLayout.listTop
        ZStack(alignment: .topLeading) {
            if !stage.compact {
                Text(L("ps_settings_title")).font(DelosFonts.unbounded(stage.tpx(46))).foregroundStyle(colors.text.color)
                    .offset(x: stage.px(margin), y: stage.px(124))
            }
            TabRow(tabs: tabs, selected: tab, focus: focus, focusID: { "ps-tab-\($0)" }, collapse: stage.compact, left: margin, right: stage.width - margin) { select($0) }
                .offset(y: stage.px(stage.compact ? SettingsLayout.compactTabsY : SettingsLayout.wideTabsY))
            VStack(spacing: stage.px(16)) {
                HStack(alignment: .top, spacing: stage.px(36)) {
                    list
                    if !stage.compact { help.frame(width: stage.px(480)) }
                }
                if stage.compact { help.frame(height: stage.px(180)) }
            }
            .frame(width: stage.px(stage.width - 2 * margin), height: stage.px(stage.height - top - SettingsLayout.bottom(scale: stage.textScale)))
            .offset(x: stage.px(margin), y: stage.px(top))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            if let first = rows.first { focus.focus(first.id) }
            navigator.takeInput(focus, capture: capture)
        }
        .onDisappear { navigator.releaseInput(focus) }
    }
    private var list: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: stage.px(SettingsLayout.rowGap)) {
                ForEach(rows) { row in
                    FocusItem(id: row.id, model: focus, clickCue: nil, action: { change(row, 1) }) { on in
                        SettingRowView(row: row, focused: on, compact: stage.compact, onSlide: { settings.set(row.id, $0) }, onStep: { change(row, $0) })
                    }.reportsRowFrame(row.id)
                }
            }.padding(stage.px(18))
        }
        .settingsListScroll(focus: focus, contains: { id in rows.contains { $0.id == id } }, resetKey: tab, fadeTop: 14, fadeBottom: 90, compact: stage.compact)
    }
    private var help: some View {
        VStack(alignment: .leading, spacing: stage.px(stage.compact ? 14 : 24)) {
            HStack(spacing: stage.px(14)) {
                SymbolView(symbol: focused?.icon ?? tabs[tab].icon, size: stage.compact ? 28 : 64, color: colors.accent)
                if stage.compact { Text(focused?.label ?? tabs[tab].label).font(DelosFonts.unbounded(stage.tpx(22))).lineLimit(1) }
            }
            if !stage.compact { Text(focused?.label ?? tabs[tab].label).font(DelosFonts.unbounded(stage.tpx(30))) }
            ScrollView {
                Text(focused?.help ?? L("ps_settings_note")).font(DelosFonts.figtree(stage.tpx(stage.compact ? 21 : 22)))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(L("settings_game_saved_note")).font(DelosFonts.figtree(stage.tpx(17)))
        }.foregroundStyle(colors.text2.color).padding(stage.px(stage.compact ? 24 : 44))
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(GlassShape(RoundedRectangle(cornerRadius: stage.px(34)), tint: colors.surface, role: .panel))
    }
    private func select(_ value: Int) {
        let next = (value + tabs.count) % tabs.count
        guard next != tab else { return }
        layers?.feedback?.play(.tab)
        tab = next
        if let first = rows.first { focus.focus(first.id) }
    }
    private func capture(_ command: MenuCommand) -> Bool {
        switch command {
        case .previousTab, .nextTab: select(tab + (command == .nextTab ? 1 : -1)); return true
        case .left, .right:
            guard let focused else { return false }
            change(focused, command == .right ? 1 : -1)
            return true
        default: return false
        }
    }
    private func change(_ row: SettingRow, _ direction: Int) {
        guard row.enabled else { return }
        switch row.value {
        case .toggle(let value):
            if row.id == "ps_microphone", !value {
                Task { @MainActor in
                    if await AVAudioApplication.requestRecordPermission() {
                        settings.microphone = true
                        layers?.feedback?.play(.toggle)
                    } else { toasts?.show(L("ps_microphone_denied"), icon: Symbols.warning, kind: .warning) }
                }
            } else { settings.set(row.id, !value); layers?.feedback?.play(.toggle) }
        case .choice(_, _, let selected):
            let values = choices(row.id)
            guard !values.isEmpty else { return }
            settings.set(row.id, values[((selected ?? 0) + direction + values.count) % values.count])
            layers?.feedback?.play(.step)
        case let .slider(value, range, step, _, _):
            let next = min(max(value + direction * step, range.lowerBound), range.upperBound)
            guard next != value else { return }
            settings.set(row.id, next)
            layers?.feedback?.play(.step)
        default: break
        }
    }
    private func choices(_ key: String) -> [String] {
        switch key {
        case "list_resolution": ["640x360", "960x540", "1280x720", "1920x1080"]
        case "list_fps": ["30", "60"]
        case "video_format": ["neverh265", "forceh265"]
        case "ps_audio_buffer": ["low", "normal", "high"]
        case "ps_video_queue": ["few", "normal", "many"]
        case "ps_gyro_aim": ["off", "aim", "always"]
        case "frame_pacing": ["phase-lock", "balanced", "cap-fps", "smoothness"]
        case "list_rumble_feel": RumblePreset.allCases.map(\.rawValue)
        default:
            if case .choice(let values) = SettingsCatalog.all.first(where: { $0.id == key })?.kind { values.map(\.value) } else { [] }
        }
    }
    private func toggle(_ key: String, _ name: String, _ help: String) -> SettingRow {
        let icon: String = switch key {
        case "ps_auto_bitrate": Symbols.networkCheck
        case "ps_unlock_bitrate": Symbols.manualBitrate
        case "ps_keyframe_on_loss": Symbols.refresh
        case "ps_visible_loss": Symbols.highQuality
        case "ps_swap_channels": Symbols.swapHoriz
        case "ps_microphone": Symbols.graphicEq
        case "ps_touchscreen_touchpad": Symbols.padDualsenseTouchpad
        default: Symbols.sportsEsports
        }
        return SettingRow(id: key, tab: .stream, section: "", icon: icon, label: L(name), value: .toggle(settings.bool(key)), help: L(help))
    }
    private func psChoice(_ key: String, _ name: String, _ description: String, _ labels: [String]) -> SettingRow {
        let index = choices(key).firstIndex(of: settings.string(key)) ?? 0
        return SettingRow(id: key, tab: .stream, section: "", icon: Symbols.sportsEsports, label: L(name), value: .choice(label: labels[index], options: labels, selected: index), help: L(description))
    }
    private var rows: [SettingRow] {
        let keys = [
            ["list_resolution", "list_fps", "ps_auto_bitrate", "seekbar_bitrate_kbps", "ps_unlock_bitrate", "video_format", "checkbox_enable_hdr", "frame_pacing"],
            ["checkbox_sgsr", "list_sgsr_quality", "seekbar_sgsr_sharpness", "list_sgsr_supersampling_level", "list_frame_generation", "list_video_scale_mode", "checkbox_enable_perf_overlay", "checkbox_enable_perf_overlay_lite"],
            ["checkbox_enable_pip"],
            ["checkbox_enable_rumble", "list_rumble_feel", "checkbox_vibrate_fallback", "seekbar_deadzone", "checkbox_gamepad_motion_fallback", "checkbox_force_device_motion", "seekbar_gyro_smoothing", "checkbox_flip_face_buttons"], []
        ][tab]
        var result = keys.compactMap { key -> SettingRow? in
            if key == "ps_auto_bitrate" { return toggle(key, "ps_settings_auto_bitrate_title", "ps_settings_auto_bitrate_description") }
            if key == "ps_unlock_bitrate" { var row = toggle(key, "ps_settings_unlock_bitrate_title", "ps_settings_unlock_bitrate_description"); row.enabled = !settings.autoBitrate; return row }
            guard let spec = SettingsCatalog.all.first(where: { $0.id == key }) else { return nil }
            let value: SettingValue
            if key == "seekbar_bitrate_kbps" { value = .slider(value: settings.bitrateKbps, range: 2000...settings.maximumBitrateKbps, step: 1000, divisor: 1000, unit: " Mbit/s") }
            else if !choices(key).isEmpty {
                let options = choices(key)
                let labels: [String]
                if key == "video_format" { labels = ["H.264", "HEVC"] }
                else if key == "frame_pacing" { labels = [L("pacing_phase_lock"), L("pacing_balanced"), L("pacing_balanced_alt"), L("pacing_smoothness")] }
                else if key == "list_rumble_feel" { labels = RumblePreset.allCases.map { L($0.labelKey) } }
                else if key == "list_resolution" { labels = options }
                else if case .choice(let catalog) = spec.kind { labels = catalog.map(\.label) }
                else { labels = options }
                let index = options.firstIndex(of: settings.string(key)) ?? 0
                value = .choice(label: labels[index], options: labels, selected: index)
            } else if case let .slider(range, step, divisor, unit) = spec.kind { value = .slider(value: settings.integer(key), range: range, step: step, divisor: divisor, unit: unit) }
            else { value = .toggle(settings.bool(key)) }
            let label = key == "list_rumble_feel" ? L("stream_menu_row_rumble_feel") : key == "checkbox_enable_rumble" ? L("title_enable_rumble") : spec.label
            var row = SettingRow(id: key, tab: .stream, section: "", icon: spec.icon, label: label, value: value, help: key == "seekbar_bitrate_kbps" ? L("ps_settings_bitrate_zones") : spec.help ?? L("ps_settings_note"), enabled: (key != "seekbar_bitrate_kbps" || !settings.autoBitrate) && (spec.dependency.map { settings.bool($0) } ?? true))
            if key == "seekbar_bitrate_kbps" {
                row.sliderZones = [
                    SliderZone(limit: settings.idealBitrateKbps, color: .onlineGreen),
                    SliderZone(limit: settings.autoCeilingKbps, color: RGBA(red: 1, green: 157.0 / 255, blue: 72.0 / 255)),
                    SliderZone(limit: 200000, color: RGBA(red: 1, green: 69.0 / 255, blue: 58.0 / 255))
                ]
            }
            return row
        }
        if tab == 2 {
            result += [toggle("ps_keyframe_on_loss", "ps_settings_keyframe_title", "ps_settings_keyframe_description"), toggle("ps_visible_loss", "ps_settings_visible_loss_title", "ps_settings_visible_loss_description")]
        }
        if tab == 3 {
            result += [toggle("ps_touchscreen_touchpad", "ps_settings_touchscreen_touchpad_title", "ps_settings_touchscreen_touchpad_description"), psChoice("ps_gyro_aim", "ps_settings_gyro_aim_title", "ps_settings_gyro_aim_description", [L("ps_settings_gyro_aim_off"), L("ps_settings_gyro_aim_l2"), L("ps_settings_gyro_aim_always")])]
            for axis in ["h", "v"] { let key = "ps_gyro_aim_\(axis)"; result.append(SettingRow(id: key, tab: .controls, section: "", icon: Symbols.sportsEsports, label: L("ps_settings_gyro_aim_\(axis)_title"), value: .slider(value: settings.integer(key), range: 25...300, step: 5, divisor: 1, unit: " %"), help: L("ps_settings_gyro_aim_\(axis)_description"))) }
        }
        if tab == 4 {
            result += [psChoice("ps_audio_buffer", "ps_settings_audio_buffer_title", "ps_settings_audio_buffer_description", [L("ps_settings_audio_buffer_low"), L("ps_settings_audio_buffer_normal"), L("ps_settings_audio_buffer_high")]), toggle("ps_swap_channels", "ps_settings_swap_channels_title", "ps_settings_swap_channels_description")]
            #if !os(tvOS)
            result.append(toggle("ps_microphone", "ps_settings_microphone_title", "ps_settings_microphone_description"))
            #endif
        }
        return result
    }
}
