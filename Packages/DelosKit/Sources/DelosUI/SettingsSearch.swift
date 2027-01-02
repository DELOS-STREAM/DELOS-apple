import DelosMercury
import DelosData
import DelosInput
import Foundation
import SwiftUI

/// How the settings search compares text, so that the letter picker of every language can find every title
/// (`SearchText` of DELOS for Android; the keys of `settings_screen_search_letters`):
///
/// * Latin, Cyrillic: lower-cased substring.
/// * Japanese: the picker has the 46 basic hiragana. Both the query and the text are folded to a kana skeleton (``fold(_:)``:
///   katakana become hiragana, dakuten and small kana are dropped, the long-vowel mark is dropped) so that `ひつとれと` finds
///   ビットレート; the kanji of titles are replaced by their readings (the system's Japanese tokenizer, where Android has a
///   table) before folding.
/// * Korean: the picker has the 14 initial consonants. A query of them finds the titles whose syllables start with those
///   consonants in that order (``initials(_:pinyin:)``): `ㅎㅅㄷ` finds 해상도.
/// * Chinese: the picker has A-Z; besides matching Latin text, a letter sequence also finds the titles whose characters have
///   these pinyin initials (the system's Mandarin transliteration): `sz` finds 设置.
enum SettingsSearchText {
    /// Lower case; kana as hiragana without dakuten, small forms and the long-vowel mark. Text without kana is only lower-cased.
    static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for original in text.lowercased().unicodeScalars {
            let code = original.value
            if code == 0x30FC || code == 0x3099 || code == 0x309A { continue }
            let scalar = (0x30A1...0x30F6).contains(code) ? Unicode.Scalar(code - 0x60) ?? original : original
            if (0x3041...0x3096).contains(scalar.value) {
                let base = String(scalar).decomposedStringWithCanonicalMapping.unicodeScalars.first ?? scalar
                out.append(smallKana[base] ?? base)
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// The initials of [text] with the spaces and punctuation removed: the initial consonant of every Hangul syllable, the pinyin
    /// initial of every Han character when [pinyin] (a placeholder for one that has none), letters and digits as they are. Nil when
    /// the text has no Hangul and no pinyin Han, so that other languages never match by initials.
    static func initials(_ text: String, pinyin: Bool) -> String? {
        var any = false
        var out = ""
        for ch in text.lowercased() {
            guard let code = ch.unicodeScalars.first?.value, ch.unicodeScalars.count == 1 else {
                if ch.isLetter || ch.isNumber { out.append(ch) }
                continue
            }
            switch code {
            case 0xAC00...0xD7A3:
                out.append(plainJamo(choseong[Int(code - 0xAC00) / (21 * 28)]))
                any = true
            case 0x3131...0x314E:
                out.append(plainJamo(ch))
                any = true
            case 0x4E00...0x9FFF:
                out.append(pinyin ? pinyinInitial(ch) ?? noInitial : noInitial)
                if pinyin { any = true }
            default:
                if ch.isLetter || ch.isNumber { out.append(ch) }
            }
        }
        return any ? out : nil
    }

    /// A double consonant as its plain one: the picker offers 14, an input method also types ㄲ ㄸ ㅃ ㅆ ㅉ.
    static func plainJamo(_ ch: Character) -> Character { doubleJamo[ch] ?? ch }

    /// Whether [word] (one word of the query) is found in a row: [text] is everything the row is searched by, [titles] the short
    /// names that readings and initials are made of, [language] the language of the texts (`ja`, `zh`, ...).
    static func matches(word: String, text: String, titles: String, language: String) -> Bool {
        Folded(text: text, titles: titles, language: language).contains(Word(word))
    }

    /// A text as bytes that can be searched for a part of it, composed alike.
    private static func bytes(_ text: String) -> ContiguousArray<UInt8> { ContiguousArray(text.precomposedStringWithCanonicalMapping.utf8) }

    /// One word of a query in the forms ``Folded`` is searched for.
    struct Word: Sendable {
        fileprivate let lower: ContiguousArray<UInt8>
        /// As kana skeleton; nil: the word has none.
        fileprivate let kana: ContiguousArray<UInt8>?
        /// As initials; nil: the word has more than letters and digits.
        fileprivate let initials: ContiguousArray<UInt8>?

        init(_ word: String) {
            let folded = fold(word)
            lower = bytes(word)
            kana = folded == word ? nil : bytes(folded)
            initials = word.allSatisfy { $0.isLetter || $0.isNumber } ? bytes(String(word.map(plainJamo))) : nil
        }
    }

    /// Everything a row is searched by, folded once: a letter typed only looks for bytes.
    struct Folded: Sendable {
        private let lower: ContiguousArray<UInt8>
        /// The kana skeleton with the kanji's readings; nil: the same as ``lower``.
        private let kana: ContiguousArray<UInt8>?
        private let initials: ContiguousArray<UInt8>?

        /// [text], [titles] and [language]: as ``SettingsSearchText/matches(word:text:titles:language:)`` takes them.
        init(text: String, titles: String, language: String) {
            let lowered = text.lowercased()
            let folded = language == "ja" ? fold(text) + " " + fold(japaneseReading(titles)) : fold(text)
            lower = bytes(lowered)
            kana = folded == lowered ? nil : bytes(folded)
            initials = SettingsSearchText.initials(titles, pinyin: language == "zh").map(bytes)
        }

        func contains(_ word: Word) -> Bool {
            if Self.holds(lower, word.lower) { return true }
            if kana != nil || word.kana != nil, Self.holds(kana ?? lower, word.kana ?? word.lower) { return true }
            guard let initials, let wanted = word.initials else { return false }
            return Self.holds(initials, wanted)
        }

        private static func holds(_ text: ContiguousArray<UInt8>, _ part: ContiguousArray<UInt8>) -> Bool {
            text.withUnsafeBytes { text in
                part.withUnsafeBytes { part in
                    guard let start = part.baseAddress, part.count > 0 else { return true }
                    guard let base = text.baseAddress else { return false }
                    return memmem(base, text.count, start, part.count) != nil
                }
            }
        }
    }

    private static let noInitial: Character = "\u{FFFF}"
    private static let choseong = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    private static let doubleJamo: [Character: Character] = ["ㄲ": "ㄱ", "ㄸ": "ㄷ", "ㅃ": "ㅂ", "ㅆ": "ㅅ", "ㅉ": "ㅈ"]
    private static let smallKana: [Unicode.Scalar: Unicode.Scalar] = [
        "ぁ": "あ", "ぃ": "い", "ぅ": "う", "ぇ": "え", "ぉ": "お", "っ": "つ", "ゃ": "や", "ゅ": "ゆ", "ょ": "よ",
        "ゎ": "わ", "ゕ": "か", "ゖ": "け",
    ]

    /// The first letter of the pinyin of a Han character, without tone marks.
    private static func pinyinInitial(_ ch: Character) -> Character? {
        String(ch).applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?.lowercased().first
    }

    /// The text with the kanji replaced by their hiragana readings (the system's Japanese tokenizer; Android has a table of
    /// them: `JapaneseReadings`).
    static func japaneseReading(_ text: String) -> String {
        let string = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault, text as CFString, CFRange(location: 0, length: string.length),
            kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
        var out = ""
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let token = string.substring(with: NSRange(location: range.location, length: range.length))
            if token.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) || $0.value == 0x3005 }),
               let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
               let kana = latin.applyingTransform(.latinToHiragana, reverse: false) {
                out += kana
            } else {
                out += token
            }
        }
        return out
    }
}

/// The geometry of the on-screen letter picker (`LetterPicker`): nine keys to a row, and more columns of slightly smaller keys
/// when six rows are not enough. The compact stage does not squeeze that grid: its keys keep the 64 px target in two rows that
/// scroll sideways together.
///
/// The keys are a dense grid (``FocusSpacing``): a focused key does not grow and its ring lies inside its edge, so it reaches
/// nothing beyond the key and any gap of ``FocusSpacing/clearance`` or more keeps the focus off its neighbours.
enum LetterPicker {
    static let columns = 9, maxRows = 6, key = 74.0, gap = 12.0, width = 820.0
    static let compactRows = 2, compactKey = 64.0
    /// The focused key's ring, inside its edge, wide and compact.
    static let ring = 5.0, compactRing = 4.0
    static let corner = 18.0
    /// Between two compact keys, and from the keys to the Delete / Clear circles: the circle's reach (64 px growing by 8 % with
    /// its 4 px ring 4 px out, inside its scale: 11.2) and the clearance.
    static let compactGap = 26.0
    /// The search field's focus look (Android `FIELD_LOOK`): 1.05, a 4 px ring 4 px out inside its scale.
    static let fieldLook = FocusLook(scale: 1.05, outset: 4, band: 4, drops: Mercury.field)
    /// Under the field to the keys (Android `FIELD_TO_KEYS`, `COMPACT_FIELD_TO_KEYS`, SettingsSearchText.kt): the gap breathes, it
    /// opens under the focused field (docs/DESIGN_SYSTEM.md, "Breathing row"); a key's ring lies inside it, so the keys never
    /// open it.
    static let fieldToKeys = BreathingPair(before: fieldLook, beforeSize: fieldHeight, after: nil, afterSize: key, gap: 34)
    static let compactFieldToKeys = BreathingPair(before: fieldLook, beforeSize: fieldHeight, after: nil, afterSize: compactKey, gap: 29)
    /// From the last row of keys down to the 76 px Space / Delete / Clear pills (Android `KEYS_TO_PILLS`); it opens over the
    /// focused pills.
    static let keysToPills = BreathingPair(before: nil, beforeSize: key, after: FocusSpacing.pill, afterSize: FocusSpacing.pillHeight, gap: 32)
    /// Between the pills (a breathing ``FocusRow`` resting at the focus air), and between the compact Delete / Clear circles (a
    /// breathing column; Android `PILL_GAP`, `COMPACT_CIRCLES`).
    static let pillGap = 14.0
    static let compactCircles = BreathingPair(before: FocusSpacing.pill, beforeSize: compactKey, after: FocusSpacing.pill, afterSize: compactKey, gap: 31)
    /// The most the column opens, under the focused field or over the focused pills (never both: the keys stand between them):
    /// room it keeps for its breath, so it never runs past its area (Android `FIELD_BREATH`, `BREATH_ROOM`).
    static let fieldBreath = Breathing.target(fieldLook, size: fieldHeight, rest: fieldToKeys.rest)
    static let breathRoom = max(fieldBreath, Breathing.target(FocusSpacing.pill, size: FocusSpacing.pillHeight, rest: keysToPills.rest))
    /// The faded ends of the compact picker's scrolling layer, and its room above and below the keys.
    static let compactEdge = 24.0, compactRingRoom = 12.0

    static func columns(keys: Int) -> Int { keys <= columns * maxRows ? columns : (keys + maxRows - 1) / maxRows }

    /// Between the picker's column and the results' column on a non-compact stage.
    static let resultsGap = 70.0

    /// The results' column on the Odin's 16:9 stage at 100 % (the side margins, the picker and ``resultsGap`` taken off): 730.
    static let resultsReference = 1920 - 2 * SettingsLayout.titleX - width - resultsGap

    /// A result's chevron (the action row's 30 px glyph).
    static let resultChevron = 30.0

    /// What a result row takes besides its widest text: the list's padding on both sides, the row's padding, its icon, the gaps after
    /// the icon and before the chevron, and the chevron.
    static let resultChrome = 2 * 18 + 2 * RowValueFit.padding + RowValueFit.icon + 2 * RowValueFit.gap + resultChevron

    /// Whether a non-compact stage keeps the picker and the results side by side when [content] wide between its side margins (Android
    /// SettingsSearchText.kt `LetterPicker.beside`): while the results' column holds every result's name and its place on one line
    /// ([widestText]: the widest of them as drawn, stage px), or is at least the Odin's (``resultsReference``). Otherwise the search
    /// takes the compact arrangement, the results under the picker at the full width (owner, 2026-12-18: on the Steam Deck at 120 %
    /// the results' column cut the names and wrapped their places).
    static func beside(content: Double, widestText: Double) -> Bool {
        content - width - resultsGap + 0.5 >= min(resultChrome + widestText, resultsReference)
    }

    /// The key edge in stage px: ``key`` up to nine columns, else what fits the 820 px of the picker.
    static func keySize(columns: Int) -> Double { min(Double(Int((width - gap * Double(columns - 1)) / Double(columns))), key) }

    /// The keys of one of the compact picker's rows: the alphabet runs on from the first row into the second.
    static func compactColumns(keys: Int) -> Int { max((keys + compactRows - 1) / compactRows, 1) }

    /// How the picker's column fits the height its row leaves it on a non-compact stage (Android SettingsSearchText.kt
    /// `LetterPicker.fit`; owner, 2026-12-15, prototype `build/audit-protos/search`, "B, then C"): ``Mode/today`` while the field, the
    /// keys and the Space / Delete / Clear pills fit (with the pills' focus reach); else Delete and Clear stand as circles beside the
    /// field, Space is the last key and the keys take what the height allows down to the ``minKey`` target (``Mode/beside``); below
    /// that today's keys scroll up and down in a box of whole rows and a ``peek`` of the next, the pills under it (``Mode/scroll``).
    /// The compact stage keeps its own picker.
    enum Mode: Equatable, Sendable { case today, beside, scroll }

    /// A ``Mode`` with its [key] edge, its [rows] of keys (Space's own row included), the [visible] rows of a scrolling box and whether
    /// Space has a row of its own.
    struct Fit: Equatable, Sendable {
        let mode: Mode, key: Double, rows: Int, visible: Int, spaceRow: Bool

        /// The height of the keys' box: all rows, or the visible ones and the peek of the next when they scroll.
        var keysHeight: Double {
            mode == .scroll && visible < rows ? Double(visible) * (key + gap) - gap + peek : Double(rows) * (key + gap) - gap
        }
    }

    /// The least key (a touch target), the padding at both ends of a wide key's word (Space).
    static let minKey = 64.0
    static let widePadding = 24.0

    /// ``Mode/beside``: the Delete and Clear circles (the pills' height), their gaps to the field and to each other (both focus
    /// reaches and 8 px), the narrower field.
    static let circle = 76.0
    static let circleToField = 48.0
    static let circleGap = 32.0
    static let besideField = width - 2 * circle - circleToField - circleGap

    /// ``Mode/scroll``: the part of the next row that shows under the last whole one, and the fade at a cut edge.
    static let peek = 30.0
    static let scrollFade = 24.0

    /// The search field's height.
    static let fieldHeight = 84.0

    /// Today's column: the field, [rows] of keys [key] high, the pills, their focus reach and the room of the column's breath.
    static func columnHeight(rows: Int, key: Double) -> Double {
        fieldHeight + fieldToKeys.rest + Double(rows) * key + Double(rows - 1) * gap + keysToPills.rest + FocusSpacing.pillHeight
            + FocusSpacing.pillReach() + breathRoom
    }

    /// The picker for [keys] keys in a column [height] stage px high, whose Space key's word and padding are [space] wide.
    static func fit(keys: Int, height: Double, space: Double) -> Fit {
        let columns = columns(keys: keys)
        let key = keySize(columns: columns)
        let rows = (keys + columns - 1) / columns
        if columnHeight(rows: rows, key: key) <= height + 0.5 { return Fit(mode: .today, key: key, rows: rows, visible: rows, spaceRow: false) }
        // Space follows the last letter, or starts a row of its own when the last row has no room for it
        let last = keys - (rows - 1) * columns
        func spaceRow(_ k: Double) -> Bool { last + Int(((max(space, k) + gap) / (k + gap)).rounded(.up)) > columns }
        func keyFor(_ r: Int) -> Double { ((height - fieldHeight - fieldToKeys.rest - fieldBreath - Double(r - 1) * gap) / Double(r)).rounded(.down) }
        var own = spaceRow(key)
        var k = min(key, keyFor(rows + (own ? 1 : 0)))
        own = spaceRow(max(k, minKey))
        k = min(key, keyFor(rows + (own ? 1 : 0)))
        if k >= minKey { return Fit(mode: .beside, key: k, rows: rows + (own ? 1 : 0), visible: rows + (own ? 1 : 0), spaceRow: own) }
        let box = height - fieldHeight - fieldToKeys.rest - keysToPills.rest - FocusSpacing.pillHeight - FocusSpacing.pillReach() - breathRoom
        let visible = min(max(Int(((box - peek + gap) / (key + gap)).rounded(.down)), 1), rows)
        return Fit(mode: .scroll, key: key, rows: rows, visible: visible, spaceRow: false)
    }
}

enum SettingsSearch {
    static let maxLength = 80

    /// The extra words a row can be found by besides its own texts (`SearchAliases`): the English words (earlier names and the
    /// terms gamers search for in any language; data, not interface text) and the localized synonyms, which are never shown.
    static func aliases(_ id: String) -> String {
        switch id {
        case SettingKey.gamepadMotionSensors.rawValue:
            "allow use of gamepad motion sensors motion sensor " + L("settings_search_alias_motion_sensors")
        case SettingKey.gamepadMotionOtherPads.rawValue:
            "gyro xbox steam deck controller playstation motion sensors " + L("settings_search_alias_motion_sensors")
        case SettingKey.deviceMotion.rawValue:
            "emulate gamepad motion sensor support motion sensors always use device's motion sensors always use built-in device gyroscope prefer "
                + L("settings_search_alias_motion_sensors")
        case StreamSettingsForm.rumbleDevice: "emulate rumble support with vibration force vibration on device rumble fallback always"
        case SettingKey.trackpadSensitivity.rawValue: "trackpad sensitivity x y horizontal vertical"
        case SettingKey.touchSensitivityLevel.rawValue: "screen sensitivity adjustment x y axis horizontal vertical"
        case SettingKey.touchpadSensitivity.rawValue: "touchpad sensitivity x y axis horizontal vertical"
        case SettingKey.gyroSmoothing.rawValue:
            "gyroscope stabilisation stabilization motion sensors " + L("settings_search_alias_gyro_smoothing")
        case SettingKey.ambientMode.rawValue, SettingKey.ambientStyle.rawValue, SettingKey.ambientOpacity.rawValue,
             SettingKey.ambientBlur.rawValue:
            "ambilight bias lighting letterbox black bars background glow blur"
        // Remove letterboxing: the words a film-like cutscene's bars go by
        case SettingKey.ambientRemoveLetterbox.rawValue:
            "ambilight letterbox pillarbox black bars crop cinematic cutscene widescreen 21:9 4:3"
        // Theme: the row's own texts hold only the chosen theme's help (SettingsSearchAliases.kt:33)
        case AppearanceForm.theme:
            "auto automatic system dark light night mode " + L("settings_native_help_theme_auto")
        // Edge blur (SettingsSearchAliases.kt:40)
        case AppearanceForm.edgeBlur:
            "edge fade dissolve scroll blur"
        case SettingKey.vrr.rawValue:
            "vrr arr adaptive refresh rate freesync g-sync variable"
        // Camera cutout: the words a punch hole, notch or Dynamic Island goes by
        case SettingKey.displayCutout.rawValue:
            "notch punch hole dynamic island display cutout safe area"
        // PyroWave's colour detail by its earlier name (SettingsSearchAliases.kt)
        case SettingKey.pyroWaveChroma.rawValue:
            "pyrowave chroma 4:4:4 444 yuv"
        case AppearanceForm.matchColors, AppearanceForm.heroBackground, AppearanceForm.heroBlur, AppearanceForm.heroOpacity,
             CoversForm.choose:
            "game " + L("settings_search_alias_game")
        case LinkGuidanceRows.testID:
            "bandwidth probe measure speed network wifi " + L("settings_search_alias_link_test")
        case LinkGuidanceRows.useID:
            "recommended bitrate link " + L("settings_search_alias_link_use")
        // DELOS Pearl is still found by "upscaler" (SettingsSearchAliases.kt:134)
        case SettingKey.upscaler.rawValue:
            "upscaler upscaling " + L("subtitle_sgsr")
        case SettingKey.geranos.rawValue:
            "touch gamepad on-screen " + L("subtitle_geranos")
        default: ""
        }
    }

    /// What [row] is found by: its texts, its options, its other words, its section and [place], the name of its tab.
    static func folded(_ row: SettingRow, place: String, language: String) -> SettingsSearchText.Folded {
        let options: String
        if case .choice(_, let all, _) = row.value { options = all.joined(separator: " ") } else { options = "" }
        let terms = [options, aliases(row.id)].filter { !$0.isEmpty }.joined(separator: " ")
        return SettingsSearchText.Folded(text: "\(row.label) \(row.note ?? "") \(row.help) \(terms) \(row.section) \(place)",
                                         titles: "\(row.label) \(row.section) \(place)", language: language)
    }

    /// The language the texts are in (`ja`, `ko`, `zh`, ...), for the readings and initials.
    static var language: String {
        let code = Bundle.module.preferredLocalizations.first ?? Bundle.module.developmentLocalization ?? "en"
        return String(code.prefix(while: { $0 != "-" }))
    }
}

/// The search of Settings (`SettingsSearch` of DELOS for Android): a letter picker and a field share one query, and the rows of
/// every tab that match it are listed; a result opens its tab on that row. Controller: the letters, Space, Delete and Clear are
/// items of the screen's focus; the field takes a tap or A to type with the keyboard.
///
/// The picker's body reads neither the query nor the results, and the focus only through the parts that change with it: a letter
/// typed redraws the field, the count and the results, a move of the focus the two items it concerns.
///
/// Its views are made over some frames before it is seen and stay after it closes (``SettingsSearchBuild``); equal while it is the same
/// search, so the settings screen's drawings leave them alone.
struct SettingsSearchView: View, Equatable {
    @Bindable var model: SettingsSearchModel
    let build: SettingsSearchBuild
    let navigator: Navigator
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @FocusState private var editing: Bool
    @State private var fieldActivation = 0
    @State private var typing = false
    /// The height the wide picker's row leaves its column (stage px), for ``LetterPicker/fit(keys:height:space:)``.
    @State private var pickerHeight = 0.0
    @State private var lettersAt = ScrollPosition(edge: .leading)

    nonisolated static func == (a: Self, b: Self) -> Bool { a._model.wrappedValue === b._model.wrappedValue && a.build === b.build && a.navigator === b.navigator }

    private var focus: FocusModel { model.focus }

    static let fieldID = "search-field"
    static let spaceID = "search-space"
    static let deleteID = "search-delete"
    static let clearID = "search-clear"
    static func letterID(_ index: Int) -> String { "search-letter-\(index)" }
    /// Where the focus starts: the field, as on Android. On tvOS the field is the system's own text field, not an item of the
    /// focus, so the first letter.
    static var initialFocus: String {
        #if os(tvOS)
        letterID(0)
        #else
        fieldID
        #endif
    }
    static func resultID(_ id: String) -> String { "search-result-\(id)" }

    static var letters: [Character] { Array(L("settings_screen_search_letters")) }
    private var letters: [Character] { Self.letters }

    /// The search takes the compact arrangement: on a compact stage, and on a full-size one whose results' column would cut them
    /// (``LetterPicker/beside(content:widestText:)``). Nil until the results' widths are known (``SettingsSearchModel/index``): the
    /// picker is drawn once, in its arrangement.
    private var stacked: Bool? {
        if stage.compact { return true }
        return model.index.map { !LetterPicker.beside(content: stage.width - sideLeft - sideRight, widestText: $0.widest / stage.scale) }
    }

    /// The type sizes the results are measured in on [stage] (28 px SemiBold and 21 px); nil on a compact stage, which stacks anyway.
    static func sizes(_ stage: Stage) -> SettingsSearchIndex.Sizes? {
        stage.compact ? nil : SettingsSearchIndex.Sizes(name: stage.tpx(28), place: stage.tpx(21))
    }
    private var sideLeft: Double { SettingsHeaderLayout.edges(stage).left }
    private var sideRight: Double { SettingsHeaderLayout.edges(stage).right }

    var body: some View {
        let _ = BodyCount.note("search", of: focus)
        let stacked = stacked
        Group {
            if let stacked {
                if stacked { compactBody } else { wideBody }
            } else {
                Color.clear
            }
        }
        .padding(.leading, stage.px(sideLeft))
        .padding(.trailing, stage.px(sideRight))
        .padding(.top, stage.px(SettingsLayout.top(stage)))
        .padding(.bottom, stage.px(SettingsLayout.bottom(stage)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: typing) { _, now in navigator.textEditing(now) }
        .background { OwnReads { if model.shown { DuoSearchHelp(model: model, focus: focus) } } }
        .background {
            OwnReads {
                Color.clear
                    .onChange(of: model.isOpen) { _, now in
                        guard !now else { return }
                        editing = false
                        if typing { navigator.isEditingText = false }
                    }
                    .onChange(of: model.starts) { lettersAt.scrollTo(edge: .leading) }
            }
        }
        // The letters are a 2-D grid (with the compact layout's Space key in it): Up and Down keep the column
        .onChange(of: [letters.count, stacked == true || pickerFit.mode == .beside ? 1 : 0], initial: true) { _, now in
            let keys = (0..<now[0]).map { AnyHashable(Self.letterID($0)) }
            focus.keepColumn(in: "search-letters", items: now[1] == 1 ? keys + [AnyHashable(Self.spaceID)] : keys)
        }
        .onChange(of: navigator.isEditingText) { _, now in if !now { typing = false } }
        .onDisappear { if typing { navigator.isEditingText = false } }
    }

    // MARK: Wide

    /// The picker's fit for the height its row leaves it (``LetterPicker/fit(keys:height:space:)``); today's until measured.
    private var pickerFit: LetterPicker.Fit {
        let keys = letters.count
        guard pickerHeight > 0 else {
            let columns = LetterPicker.columns(keys: keys)
            let rows = (keys + columns - 1) / columns
            return LetterPicker.Fit(mode: .today, key: LetterPicker.keySize(columns: columns), rows: rows, visible: rows, spaceRow: false)
        }
        // Space as a key: its word (the keys' 28 px SemiBold) and the wide key's padding
        let word = Double(DelosFonts.width(L("settings_screen_search_space"), DelosFonts.figtreeFont(stage.tpx(28), weight: 600))) / stage.scale
        return LetterPicker.fit(keys: keys, height: pickerHeight, space: word + 2 * LetterPicker.widePadding)
    }

    private var wideBody: some View {
        let fit = pickerFit
        return VStack(alignment: .leading, spacing: 0) {
            Text(L("settings_screen_search_title"))
                .font(DelosFonts.unbounded(stage.tpx(46)))
                .foregroundStyle(colors.text.color)
            Text(L("settings_screen_search_hint"))
                .font(DelosFonts.figtree(stage.tpx(22)))
                .foregroundStyle(colors.text3.color)
                .padding(.top, stage.px(14))
                .padding(.bottom, stage.px(32))
            HStack(alignment: .top, spacing: stage.px(LetterPicker.resultsGap)) {
                // The non-compact stage's letter picker in its 820 px column, laid out by LetterPicker.fit for the height its row leaves
                // it: today's field, keys and Space / Delete / Clear pills; or Delete and Clear as circles beside the field and Space as
                // the last key, the keys as large as the height allows (74 down to 64); or today's keys scrolling in their box
                VStack(alignment: .leading, spacing: 0) {
                    // The field is the same view in every mode (only its width changes): a field built again in another branch is a
                    // new text field and drops the system keyboard (a mode switch while typing lost it; Fable's inventory, 2026-12-18)
                    HStack(spacing: 0) {
                        field(width: fit.mode == .beside ? LetterPicker.besideField : 790)
                        if fit.mode == .beside {
                            actionsPlace(width: LetterPicker.circleToField + 2 * LetterPicker.circle + LetterPicker.circleGap, height: LetterPicker.circle) {
                                HStack(spacing: 0) {
                                    FocusItem(id: Self.deleteID, model: focus, action: model.delete) { focused in
                                        circle(Symbols.backspace, focused: focused, size: LetterPicker.circle)
                                    }
                                    .accessibilityLabel(L("settings_screen_search_delete"))
                                    .padding(.leading, stage.px(LetterPicker.circleToField))
                                    FocusItem(id: Self.clearID, model: focus, action: model.clear) { focused in
                                        circle(Symbols.clear, focused: focused, size: LetterPicker.circle)
                                    }
                                    .accessibilityLabel(L("settings_screen_search_clear"))
                                    .padding(.leading, stage.px(LetterPicker.circleGap))
                                }
                            }
                        }
                    }
                    switch fit.mode {
                    case .today:
                        keyRows(fit).modifier(keysTop)
                        pills
                    case .beside:
                        keyRows(fit).modifier(keysTop)
                    case .scroll:
                        // The edges fade only while rows are beyond them
                        FocusScroll(axis: .vertical, fades: FadeEdges(LetterPicker.scrollFade), dissolves: .parts) { keyRows(fit) }
                            .id(model.starts)
                            .leavesFocusToItems()
                            .frame(height: stage.px(fit.keysHeight))
                            .modifier(keysTop)
                        pills
                    }
                }
                .frame(width: stage.px(LetterPicker.width), alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
                .onGeometryChange(for: Double.self) { [scale = stage.scale] in Double($0.size.height) / scale } action: { pickerHeight = $0 }
                VStack(alignment: .leading, spacing: 0) {
                    SettingsSearchCount(model: model).padding(.bottom, stage.px(16))
                    // Under the title, the hint and the count
                    results(stacked: false, room: stage.height - SettingsLayout.top(stage) - SettingsLayout.bottom(stage) - 170)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// Nine keys to a row; a language with more than six rows of keys (Japanese kana) gets more, slightly smaller ones; beside the
    /// field Space ends the keys (on a row of its own where the last row has no room for it).
    private func keyRows(_ fit: LetterPicker.Fit) -> some View {
        let keys = letters
        let columns = LetterPicker.columns(keys: keys.count)
        let starts = Array(stride(from: 0, to: keys.count, by: columns))
        let besideSpace = fit.mode == .beside
        return VStack(alignment: .leading, spacing: stage.px(LetterPicker.gap)) {
            ForEach(starts, id: \.self) { start in
                HStack(spacing: stage.px(LetterPicker.gap)) {
                    ForEach(start..<min(start + columns, keys.count), id: \.self) { index in
                        letterKey(String(keys[index]), index: index, size: fit.key)
                    }
                    if besideSpace && !fit.spaceRow && start == starts.last { wideSpaceKey(size: fit.key) }
                }
            }
            if besideSpace && fit.spaceRow { wideSpaceKey(size: fit.key) }
        }
        .glassGroupHost(KeyFace.shape(stage))
    }

    private func wideSpaceKey(size: Double) -> some View {
        actionsPlace(width: size, height: size) {
            FocusItem(id: Self.spaceID, model: focus, action: { [model] in model.type(" ") }) { focused in
                spaceKey(focused: focused, size: size, ring: LetterPicker.ring)
            }
        }
    }

    /// The gap under the field breathes: the keys move down while the field has the focus (Android SettingsScreen.kt `keysTop`).
    private var keysTop: FocusBreathingTop {
        FocusBreathingTop(pair: LetterPicker.fieldToKeys, focus: focus, before: [Self.fieldID])
    }

    /// The pills breathe apart around the focused one and move down over it (Android SettingsScreen.kt `pills`).
    private var pills: some View {
        actionsPlace(width: LetterPicker.width, height: FocusSpacing.pillHeight) {
            FocusRow(gap: LetterPicker.pillGap, anchor: .start) {
                FocusItem(id: Self.spaceID, model: focus, action: { [model] in model.type(" ") }) { focused in
                    PillButton(label: L("settings_screen_search_space"), focused: focused)
                }
                FocusItem(id: Self.deleteID, model: focus, action: model.delete) { focused in
                    PillButton(label: L("settings_screen_search_delete"), icon: Symbols.backspace, focused: focused)
                }
                FocusItem(id: Self.clearID, model: focus, action: model.clear) { focused in
                    PillButton(label: L("settings_screen_search_clear"), icon: Symbols.clear, focused: focused)
                }
            }
        }
        .modifier(FocusBreathingTop(pair: LetterPicker.keysToPills, focus: focus, after: [Self.spaceID, Self.deleteID, Self.clearID]))
    }

    // MARK: Compact

    /// No title and no squeezed grid: the field with the count beside it, the letters as two rows of full-size keys that scroll
    /// sideways together (Delete and Clear stay put at their right), and the results under them at the full width. A full-size stage
    /// whose results' column would cut them takes it too (``stacked``).
    private var compactBody: some View {
        let keys = letters
        let perRow = LetterPicker.compactColumns(keys: keys.count)
        let gap = LetterPicker.compactGap
        let rowsOfKeys = stride(from: 0, to: keys.count, by: perRow).map { Array($0..<min($0 + perRow, keys.count)) }
        let key = LetterPicker.compactKey
        return VStack(alignment: .leading, spacing: 0) {
            if stage.duo != nil {
                // iPhone Duo: the title on its line with the count at its end, the field across the width
                HStack(alignment: .firstTextBaseline, spacing: stage.px(16)) {
                    Text(L("settings_screen_search_title"))
                        .font(DelosFonts.unbounded(stage.tpx(DuoSettings.searchTitle)))
                        .foregroundStyle(colors.text.color)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsSearchCount(model: model).fixedSize()
                }
                .frame(height: stage.px(DuoSettings.titleLine))
                .padding(.bottom, stage.px(DuoSettings.tabsGap))
                field(width: stage.width - sideLeft - sideRight)
            } else {
                HStack {
                    field(width: stage.width - sideLeft - sideRight - SettingsLayout.searchCountRoom)
                    SettingsSearchCount(model: model).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            HStack(spacing: stage.px(gap)) {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: stage.px(gap)) {
                        ForEach(Array(rowsOfKeys.enumerated()), id: \.offset) { row, indices in
                            HStack(spacing: stage.px(gap)) {
                                ForEach(indices, id: \.self) { index in
                                    letterKey(String(keys[index]), index: index, size: key, hosted: true)
                                }
                                if row == rowsOfKeys.count - 1 {
                                    actionsPlace(width: key, height: key) {
                                        FocusItem(id: Self.spaceID, model: focus, action: { [model] in model.type(" ") }) { focused in
                                            spaceKey(focused: focused, size: key)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .glassGroupHost(KeyFace.shape(stage))
                    // The faded ends make a layer of the row, where glass sees no backdrop: grey keys in the light theme
                    .transformEnvironment(\.glassFlat) { $0 = $0 || !LightLook.on }
                    .padding(.horizontal, stage.px(LetterPicker.compactEdge))
                    .padding(.vertical, stage.px(LetterPicker.compactRingRoom))
                }
                .scrollPosition($lettersAt)
                .leavesFocusToItems()
                .scrollClipDisabled()
                // Both ends of the scrolling layer always fade, as Android's `fadeMask` does
                .scrollEdgeFade(.horizontal, FadeEdges(LetterPicker.compactEdge), growth: .always)
                // iPhone Duo: the first key stands on the content's edge, its fade in the margin
                .padding(.leading, stage.duo == nil ? 0 : -stage.px(LetterPicker.compactEdge))
                actionsPlace(width: key, height: 2 * key + LetterPicker.compactCircles.rest) {
                    FocusColumn(gap: LetterPicker.compactCircles.gap) {
                        FocusItem(id: Self.deleteID, model: focus, action: model.delete) { focused in
                            circle(Symbols.backspace, focused: focused, size: key)
                        }
                        .accessibilityLabel(L("settings_screen_search_delete"))
                        FocusItem(id: Self.clearID, model: focus, action: model.clear) { focused in
                            circle(Symbols.clear, focused: focused, size: key)
                        }
                        .accessibilityLabel(L("settings_screen_search_clear"))
                    }
                }
            }
            .modifier(FocusBreathingTop(pair: LetterPicker.compactFieldToKeys, focus: focus, before: [Self.fieldID]))
            Spacer().frame(height: stage.px(10))
            // Under the field and the two rows of keys
            results(stacked: true, room: stage.height - SettingsLayout.top(stage) - SettingsLayout.bottom(stage) - LetterPicker.fieldHeight
                - (stage.duo == nil ? 0 : DuoSettings.titleLine + DuoSettings.tabsGap) - LetterPicker.compactFieldToKeys.rest - Double(LetterPicker.compactRows) * key - gap - 2 * LetterPicker.compactRingRoom - 10)
                .frame(maxHeight: .infinity)
                .padding(.horizontal, stage.duo == nil ? 0 : -stage.px(DuoSettings.plateRoom))
        }
    }

    // MARK: Parts

    private func results(stacked: Bool, room: Double) -> some View {
        SettingsSearchResults(model: model, build: build, focus: focus, action: model.action, room: room, fade: SettingsLayout.listFade(stacked), margin: SettingsLayout.listRoom(stacked))
    }

    private func letterKey(_ letter: String, index: Int, size: Double, hosted: Bool = false) -> some View {
        SearchPlace(width: size, height: size, built: { [build] in build.hasKey(index) }) { [model, focus] in
            LetterKey(letter: letter, index: index, size: size, ring: hosted ? LetterPicker.compactRing : LetterPicker.ring, model: model, focus: focus)
                .steady()
        }
    }

    /// Space, Delete and Clear are made in one step.
    private func actionsPlace(width: Double, height: Double, @ViewBuilder _ content: @escaping () -> some View) -> some View {
        SearchPlace(width: width, height: height, built: { [build] in build.hasActions }, content: content)
    }

    private func spaceKey(focused: Bool, size: Double, ring: Double = LetterPicker.compactRing) -> some View {
        Text(L("settings_screen_search_space"))
            .font(DelosFonts.figtree(stage.tpx(28), .semibold))
            .foregroundStyle((focused ? colors.accentText : colors.text).color)
            .lineLimit(1)
            .padding(.horizontal, stage.px(LetterPicker.widePadding))
            .frame(minWidth: stage.px(size), minHeight: stage.px(size), maxHeight: stage.px(size))
            .modifier(KeyFace(focused: focused, ring: ring))
    }

    private func circle(_ icon: String, focused: Bool, size: Double) -> some View {
        CircleIconButton(icon: icon, focused: focused, size: size)
    }

    @ViewBuilder private func field(width: Double) -> some View {
        #if os(tvOS)
        if ControllerGlyphs.shared.remote == nil && ControllerGlyphs.shared.hasGamepad {
            shellField(width: width)
        } else {
            remoteField(width: width)
        }
        #else
        shellField(width: width)
        #endif
    }

    #if os(tvOS)
    private func remoteField(width: Double) -> some View {
        TextPill(
            label: nil, icon: Symbols.search, placeholder: L("settings_screen_search_placeholder"), text: $model.query, editing: $editing,
            focused: false, width: width, maxLength: SettingsSearch.maxLength)
            .multilineTextAlignment(.leading)
            .onChange(of: editing) { _, now in if now { focus.focus(AnyHashable(Self.fieldID)) } }
    }
    #endif

    private func shellField(width: Double) -> some View {
        FocusItem(id: Self.fieldID, model: focus, action: { fieldActivation += 1 }) { focused in
            TextPill(
                label: nil, icon: Symbols.search, placeholder: L("settings_screen_search_placeholder"), text: $model.query, editing: $editing,
                focused: focused, width: width, maxLength: SettingsSearch.maxLength, activation: fieldActivation)
                .multilineTextAlignment(.leading)
        }
        .holdingField()
        .onChange(of: typing) { _, now in if !now { editing = false } }
        .onChange(of: editing) { _, now in
            if now {
                focus.focus(AnyHashable(Self.fieldID))
                typing = true
            } else {
                typing = false
            }
        }
    }
}

/// The settings with their search: the settings stay under it, unseen, and the search under the settings, so opening and closing only shows the
/// one and hides the other. The whole screen made at once held an Apple TV for 150 ms (DELOS-apple#93), the search an iPhone 14 Pro Max for 110.
/// Only this follows the search, not the screen around it.
struct SettingsWithSearch: ViewModifier {
    let search: SettingsSearchModel
    let key: SettingsSearchModel.Key
    let navigator: Navigator
    /// The focus of the settings' own popover.
    let popup: () -> FocusModel?
    /// The search shows or hides.
    let onShown: () -> Void
    @Environment(\.stage) private var stage
    /// What nobody sees of the change follows it a frame later: what rests, and what VoiceOver finds.
    @State private var covers = false
    @State private var display = DisplayFrames()

    /// What the search is made for; [open]: it is asked for now, not ahead.
    private struct Preparation: Equatable {
        let key: SettingsSearchModel.Key
        let stage: Stage
        let open: Bool
    }

    func body(content: Content) -> some View {
        let shown = search.shown
        ZStack(alignment: .topLeading) {
            content
                .transformEnvironment(\.covered) { [covers] in if covers { $0 = true } }
                .opacity(shown ? 0 : 1)
                .allowsHitTesting(!search.isOpen)
                .accessibilityHidden(covers)
                #if os(tvOS)
                .transformEnvironment(\.modalFocus) { [search] modal in if modal == nil, shown { modal = search.focus } }
                #endif
            if let build = search.build {
                SettingsSearchView(model: search, build: build, navigator: navigator)
                    .steady()
                    .id(ObjectIdentifier(build))
                    .transformEnvironment(\.covered) { [covers] in if !covers { $0 = true } }
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(shown)
                    .accessibilityHidden(!covers)
                    #if os(tvOS)
                    .disabled(!shown)
                    // The focused item asks for the system's focus as it shows
                    .environment(\.screenCovered, !shown)
                    // It has the focus from when it is made, not from when the root has heard of it (``ScreenModal``): each item is drawn
                    // once and not twice. A dialog over it goes before
                    .transformEnvironment(\.modalFocus) { [search] modal in if modal == nil || !shown { modal = search.focus } }
                    #endif
            }
        }
        // Made ahead once the settings rest (the rows and texts off the main thread), at once when it is open
        .screenTask(id: Preparation(key: key, stage: stage, open: search.isOpen)) { await search.keepReady(key, on: stage) }
        // The rows cannot take the system focus (tvOS) while the list of values or the search is open
        .screenModal(shown ? search.focus : popup())
        .onChange(of: shown) { onShown() }
        .task(id: shown) {
            guard covers != shown else { return }
            if let frames = display.frames() {
                for await _ in frames { break }
                // Another change is followed already
                guard !Task.isCancelled else { return }
                display.stop()
            }
            covers = shown
        }
    }
}

/// The place of a part of the search, [width] by [height] stage px, with the part in it once it is [built]: the layout is whole from the start.
private struct SearchPlace<Content: View>: View {
    let width: Double
    let height: Double
    let built: () -> Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage

    var body: some View {
        if built() { content() } else { Color.clear.frame(width: stage.px(width), height: stage.px(height)) }
    }
}

/// One letter of the picker. Equal while its letter and place are: the picker's drawings (the screen's, the field's) leave it alone.
private struct LetterKey: View, Equatable {
    let letter: String
    let index: Int
    let size: Double
    let ring: Double
    let model: SettingsSearchModel
    let focus: FocusModel
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.letter == b.letter && a.index == b.index && a.size == b.size && a.ring == b.ring && a.model === b.model && a.focus === b.focus
    }

    var body: some View {
        FocusItem(id: SettingsSearchView.letterID(index), model: focus, action: { [model, letter] in model.type(letter) }) { focused in
            Text(letter)
                .font(DelosFonts.figtree(stage.tpx(28), .semibold))
                .foregroundStyle((focused ? colors.accentText : colors.text).color)
                .lineLimit(1)
                .frame(width: stage.px(size), height: stage.px(size))
                .modifier(KeyFace(focused: focused, ring: ring))
        }
    }
}

/// A key of the dense grid (``LetterPicker``): its plate, and when focused its ring in the main color inside its edge; it
/// neither grows nor glows, so nothing of the focus reaches the next key.
private struct KeyFace: ViewModifier {
    let focused: Bool
    let ring: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The plate of a key; the picker's keys share one ``GlassGroup`` (``View/glassGroupHost(_:)``).
    static func shape(_ stage: Stage) -> RoundedRectangle { RoundedRectangle(cornerRadius: stage.px(LetterPicker.corner)) }

    func body(content: Content) -> some View {
        content
            .edgeDissolvePart()
            .groupedGlass(Self.shape(stage), tint: focused ? colors.surface2 : colors.surface)
            .overlay(
                FocusBorder(corner: stage.px(LetterPicker.corner), band: ring, drops: Mercury.letter, shown: focused)
                    .animation(.focusRing(focused: focused), value: focused))
    }
}

/// An action beside a compact stage's tab row (the settings' search): its icon alone in a glass circle, where the labelled pill
/// would not fit beside the tabs (`CircleIconButton`). [size] is its edge in stage px.
struct CircleIconButton: View {
    let icon: String
    let focused: Bool
    let size: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        SymbolView(symbol: icon, size: 30, color: colors.text, filled: focused)
            .frame(width: stage.px(size), height: stage.px(size))
            .background {
                GlassShape(Circle(), tint: colors.surface)
                    .overlay(Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
            // The pills' ring and glow (a 70 px circle around the centre)
            .focusLook(focused, scale: 1.08, ring: 4, glowBlur: 50, glowY: 18)
    }
}

/// A breathing gap above a view: [pair]'s rest and its opening while the element before ([beforeLit]) or after it
/// ([afterLit]) has the focus (Android `Modifier.breathingSpace(…, before = true)` with the rest as padding).
struct BreathingTop: ViewModifier {
    let pair: BreathingPair
    let beforeLit: Bool
    let afterLit: Bool
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .padding(.top, stage.px(pair.rest))
            .breathingSpace(pair, beforeLit: beforeLit, afterLit: afterLit, edge: .top)
    }
}

/// ``BreathingTop`` lit by [focus] itself: open while one of the items [before] it, or [after] it, has the focus. Only this modifier
/// follows them, not the screen around it.
struct FocusBreathingTop: ViewModifier {
    let pair: BreathingPair
    let focus: FocusModel
    var before: [String] = []
    var after: [String] = []

    func body(content: Content) -> some View {
        content.modifier(BreathingTop(pair: pair, beforeLit: lit(before), afterLit: lit(after)))
    }

    private func lit(_ ids: [String]) -> Bool { ids.contains { focus.isFocused(AnyHashable($0)) } }
}
