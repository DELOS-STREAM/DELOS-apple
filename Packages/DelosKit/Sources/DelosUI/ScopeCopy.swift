import DelosData
import DelosInput
import DelosMedia
import Foundation
#if DELOS_XBOX
import DelosXbox
#endif

/// "Use 1080p also for": what every other place holds for an own row, and giving it this one's value (`ScopeCopy.kt`). A place is one set of settings, so a
/// PS5 and a PS4 are two; [places] has them in the order they are shown.
@MainActor
final class ScopeCopy {
    enum Answer {
        /// It holds another value and offers this one.
        case takes
        case same, refuses
    }

    /// The settings of one kind of device: whether it has the row of a key ([has]), can hold a value there ([offers]), what it holds, how it takes a value
    /// ([give]; the result puts back what it held) and what it calls one ([label]; nil: it has no name for it).
    struct Place {
        let side: PlatformSide
        var ps5: Bool?
        let name: String
        let has: (String) -> Bool
        let offers: (String, StoredSetting) -> Bool
        let held: (String) -> StoredSetting?
        let give: (String, StoredSetting) -> () -> Void
        let label: (String, StoredSetting) -> String?
    }

    /// What [place] says to a value: its row is [key] there, holds [held], and would hold [same].
    struct Line {
        let place: Place
        let key: String
        let held: StoredSetting?
        let same: StoredSetting?
        let answer: Answer
    }

    let places: [Place]
    init(_ places: [Place]) { self.places = places }

    /// The place whose settings are open.
    func at(_ side: PlatformSide, _ ps5: Bool?) -> Place? { places.first { $0.side == side && (side != .playStation || $0.ps5 == ps5) } }

    /// What every place but that of [side] and [ps5] with a row of its own for [key] says to [value].
    func lines(_ key: String, side: PlatformSide, ps5: Bool?, _ value: StoredSetting) -> [Line] {
        places.compactMap { place in
            guard !(place.side == side && (side != .playStation || place.ps5 == ps5)), let there = SettingScopes.key(key, on: place.side), place.has(there) else { return nil }
            let same = Self.translate(key, there, value).flatMap { place.offers(there, $0) ? $0 : nil }, held = place.held(there)
            return Line(place: place, key: there, held: held, same: same, answer: same == nil ? .refuses : held == same ? .same : .takes)
        }
    }

    /// Writes the value to the places of [lines] that take it; the result puts back what they held.
    func copy(_ lines: [Line]) -> () -> Void {
        let undo = lines.compactMap { line in line.answer == .takes ? line.same.map { line.place.give(line.key, $0) } : nil }
        return { undo.forEach { $0() } }
    }

    /// What holding [row] on [side] offers: every other place with a row of its own for it, and its [value] for those that take it (`SettingsScopes.more`).
    /// [copied] gets what to say after a copy and what takes it back.
    func more(_ row: SettingRow, side: PlatformSide, ps5: Bool?, _ value: StoredSetting, copied: @escaping (_ message: String, _ undo: @escaping () -> Void) -> Void) -> RowMore? {
        let key = GeranosPrefs.setting(row.id), lines = lines(key, side: side, ps5: ps5, value)
        guard !lines.isEmpty else { return nil }
        let text = Self.text(at(side, ps5), key, value, row), takers = lines.filter { $0.answer == .takes }
        func give(_ to: [Line]) { copied(L("settings_scope_copied", row.label, text, SettingsScopes.joined(to.map(\.place.name))), copy(to)) }
        return RowMore(
            title: L("settings_scope_use_for", text),
            // One place left: its own line is enough
            all: takers.count < 2 ? nil : RowAction(icon: Symbols.copySummary, label: L("settings_scope_everywhere")) { give(takers) },
            places: lines.map { line in
                switch line.answer {
                case .takes: RowPlace(label: line.place.name, detail: L("settings_scope_now", Self.text(line.place, line.key, line.held, row)), run: { give([line]) })
                case .same: RowPlace(label: line.place.name, detail: text, done: true)
                case .refuses: RowPlace(label: L("settings_scope_refuses", line.place.name, text))
                }
            })
    }

    /// [value] of [key] at [place] in few words: "1080p", "60 FPS", "On"; [row]: the shown row, whose slider says the unit.
    static func text(_ place: Place?, _ key: String, _ value: StoredSetting?, _ row: SettingRow) -> String {
        guard let value else { return "" }
        #if DELOS_XBOX
        if key == XboxPrefs.size { return value.text == XboxPrefs.auto ? L("xbox_settings_resolution_auto") : "\(value.text ?? "")p" }
        #endif
        switch value {
        case .bool(let on): return L(on ? "common_on" : "common_off")
        case .int(let number):
            if let spec = SliderSpec(row.value) { return spec.label(number) }
            return "\(number)"
        case .text(let text):
            if key == StreamSettingsForm.resolution { return StreamResolution(sides: text).map(lines) ?? text }
            if key == StreamSettingsForm.frameRate { return "\(text) FPS" }
            return place?.label(key, value) ?? text
        }
    }

    /// A size in a few letters: a 16:9 one by its lines ("1080p"), any other by its numbers.
    static func lines(_ size: StreamResolution) -> String { size.width == size.height * 16 / 9 ? "\(size.height)p" : AspectRatios.name(size) }

    /// An XBOX names a size by its lines, a PC and a PlayStation by both sides; nil: the other one has no such value.
    static func translate(_ from: String, _ to: String, _ value: StoredSetting) -> StoredSetting? {
        #if DELOS_XBOX
        let sizes = ["720": "1280x720", "1080": "1920x1080", "1440": "2560x1440"]
        if (from == XboxPrefs.size) != (to == XboxPrefs.size) {
            if to == XboxPrefs.size { return sizes.first { .text($0.value) == value }.map { .text($0.key) } }
            return value.text.flatMap { sizes[$0] }.map { .text($0) }
        }
        #endif
        return value
    }

    /// The PlayStation models the settings have a place for, PS5 first: the [paired] ones, those [used] before and the one whose settings are [open] now;
    /// without any of them the PS5, whose settings a new PlayStation gets.
    nonisolated static func models(paired: Set<Bool>, open: Bool?, used: (_ ps5: Bool) -> Bool) -> [Bool] {
        let models = [true, false].filter { paired.contains($0) || $0 == open || used($0) }
        return models.isEmpty ? [true] : models
    }

    /// Every platform's settings on [device]. [store], [profileID]: a PC's; [console]: the one whose settings are open; [paired]: the models of the paired
    /// PlayStations; [used]: asked before anything of a model is read, which would make its settings.
    static func of(_ shown: [PlatformSide], device: StreamDevice, store: StreamSettingsStore, profileID: String, open ps5: Bool?, paired: Set<Bool>,
                   playStation: (_ ps5: Bool) -> PlayStationSettings = { PlayStationSettings(ps5: $0) },
                   used: (_ ps5: Bool) -> Bool = { PlayStationSettings.used(ps5: $0) }, xbox: () -> UserDefaults = ScopeCopy.xbox) -> ScopeCopy {
        ScopeCopy(shown.flatMap { side -> [Place] in
            switch side {
            case .pc: return [pc(device, store, profileID)]
            case .playStation:
                let models = models(paired: paired, open: ps5, used: used)
                return models.map { model in
                    let kind = ConsoleSettingsKind.playStation(ps5: model)
                    return console(kind, name: models.count > 1 ? "PlayStation \(model ? 5 : 4)" : side.label, ps5: model, playStation(model), device)
                }
            #if DELOS_XBOX
            case .xbox:
                let prefs = xbox()
                return [XboxSettings.place(PlayStationSettings(defaults: prefs, profileID: profileID, streamStore: store), prefs, device)]
            #endif
            }
        })
    }

    private static let xbox: () -> UserDefaults = {
        #if DELOS_XBOX
        XboxPrefs.prefs()
        #else
        .standard
        #endif
    }

    private static func pc(_ device: StreamDevice, _ store: StreamSettingsStore, _ profileID: String) -> Place {
        func form() -> StreamSettingsForm { StreamSettingsForm(settings: store.load(profile: profileID), device: device) }
        return Place(side: .pc, name: PlatformSide.pc.label, has: { key in SettingsCatalog.spec(key).map { !device.hides($0) } ?? false },
                     offers: { form().offers($0, $1) }, held: { form().stored($0) },
                     give: { key, value in
                         var next = form()
                         let before = store.load(profile: profileID), old = next.stored(key)
                         next.give(key, value)
                         store.save(next.settings, profile: profileID)
                         return {
                             // Whole, with what followed the change, while nothing else was changed since
                             if store.load(profile: profileID) == next.settings { return store.save(before, profile: profileID) }
                             var now = form()
                             if let old { now.give(key, old) }
                             store.save(now.settings, profile: profileID)
                         }
                     }, label: { form().name($0, $1) })
    }

    /// The place of a console's [settings]; [offers] and [write] answer for the rows only it has (nil, false: any other row).
    static func console(_ kind: ConsoleSettingsKind, name: String, ps5: Bool?, _ settings: PlayStationSettings, _ device: StreamDevice,
                        offers: @escaping (String, StoredSetting) -> Bool? = { _, _ in nil }, write: @escaping (String, StoredSetting) -> Bool = { _, _ in false }) -> Place {
        func form() -> StreamSettingsForm { StreamSettingsForm(settings: settings.streamSettings, device: device) }
        return Place(
            side: kind.side, ps5: ps5, name: name,
            has: { key in
                if kind.hidden.contains(key) { return false }
                if key == "ps_sound_on_device" { return device.dualSenseAudio }
                return ConsoleRows.keys.contains(key) || SettingsCatalog.spec(key).map { !device.hides($0) } ?? true
            },
            offers: { key, value in
                if let own = offers(key, value) { return own }
                let choices = ConsoleRows.choices(key)
                switch (key, value) {
                // An automatic bitrate would leave it unused
                case (StreamSettingsForm.bitrate, .int(let kbps)): return !settings.autoBitrate && (2000...kind.bitrate.most(settings.unlockBitrate)).contains(kbps)
                case ("ps_metered_bitrate", .int(let kbps)): return (2000...kind.bitrate.most(false)).contains(kbps)
                case (_, .text(let text)) where !choices.isEmpty: return choices.contains(text)
                default: return ConsoleRows.keys.contains(key) || form().offers(key, value)
                }
            },
            held: { settings.stored($0) },
            give: { key, value in
                // What a change may take with it: a mode of the upscaler its Sharpness, an own size the classic one
                let touched = [key, StreamSettingsForm.resolution] + (key == SettingKey.upscalerMode.rawValue ? [SettingKey.upscalerSharpness, .pearlSharpness, .sharpenSharpness].map(\.rawValue) : [])
                let before = touched.compactMap { id in settings.stored(id).map { (id, $0) } }
                if !write(key, value) { if case .text(let text) = value { settings.choose(key, text) } else { settings.set(key, value) } }
                return { for (id, old) in before where settings.stored(id) != old { settings.set(id, old) } }
            },
            label: { key, value in
                let at = ConsoleRows.choices(key).firstIndex(of: value.text ?? "")
                return at.flatMap { ConsoleRows.names(of: key, gyroAimHeld: kind.gyroAimHeld)?[$0] } ?? form().name(key, value)
            })
    }
}

extension StreamResolution {
    /// "1920x1080", as ``text`` writes it.
    init?(sides text: String) {
        let sides = text.split(separator: "x").compactMap { Int($0) }
        guard sides.count == 2 else { return nil }
        self.init(width: sides[0], height: sides[1])
    }
}

extension StreamSettingsForm {
    /// What the row [id] holds, under Android's key and in its terms; nil: it holds nothing.
    func stored(_ id: String) -> StoredSetting? {
        switch id {
        case Self.resolution: .text(effectiveResolution.text)
        case Self.frameRate: .text(settings.customFrameRateChosen ? settings.text(.customRefreshRate) : "\(settings.fps)")
        case Self.bitrate: .int(effectiveBitrate)
        case Self.codec: .text(settings.codec.rawValue)
        case Self.hdr: .bool(settings.hdr)
        case Self.framePacing: .text(settings.framePacing.rawValue)
        case Self.hostAudio: .bool(settings.playAudioOnHost)
        default: SettingKey(rawValue: id).map(settings.value) ?? GameSettingsOverride.Key(rawValue: id)?.stored(in: settings)
        }
    }

    /// The row [id] takes [value], with what follows a change made on the row itself.
    mutating func give(_ id: String, _ value: StoredSetting) {
        change { settings in
            switch (id, value) {
            case (Self.resolution, .text(let text)): if let size = StreamResolution(sides: text) { settings.resolution = size }
            case (Self.frameRate, .text(let text)):
                if let fps = Int(text) { (settings.fps, settings.customFrameRateChosen) = (fps, false) }
            case (Self.bitrate, .int(let kbps)): settings.bitrateKbps = kbps
            case (Self.hdr, .bool(let on)): settings.hdr = on
            case (Self.framePacing, .text(let text)): if let mode = FramePacing(rawValue: text) { settings.framePacing = mode }
            case (Self.hostAudio, .bool(let on)): settings.playAudioOnHost = on
            default:
                if let key = SettingKey(rawValue: id) { settings.set(key, value) } else { GameSettingsOverride.Key(rawValue: id)?.apply(value, to: &settings) }
            }
        }
        if id == Self.codec, let codec = value.text.flatMap(VideoCodec.init(rawValue:)) { setCodec(codec) }
    }

    /// Whether the row [id] can hold [value] on this device.
    func offers(_ id: String, _ value: StoredSetting) -> Bool {
        var next = self
        next.give(id, value)
        guard next.stored(id) == value else { return false }
        return switch next.shownRow(id)?.value {
        case .choice(_, _, let selected)?: selected != nil
        case .slider(_, let range, _, _, _)?: value.int.map(range.contains) ?? false
        default: true
        }
    }

    /// What the row [id] calls [value]; nil: it has no name for it.
    func name(_ id: String, _ value: StoredSetting) -> String? {
        var next = self
        next.give(id, value)
        return next.shownRow(id)?.accessibilityValue
    }

    /// The row [id] whether its setting shows now or not (a layout's own row while DELOS Geranos is off).
    private func shownRow(_ id: String) -> SettingRow? { SettingsCatalog.spec(id).flatMap { row($0, gpu: nil) } }
}
