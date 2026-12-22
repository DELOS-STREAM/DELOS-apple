/// Shell text keys (`TextLayouts.kt:18`), distinct from the PC keyboard's virtual keys.
enum TextKeys {
    static let backspace = 67, shift = 59, space = 62, left = 21, right = 22
    static let symbols = -2, script = -3, reveal = -4, paste = -5, done = -6
    private static let charBase = 0x10000

    static func ofChar(_ char: Character) -> Int { charBase + Int(char.utf16.first!) }
    static func ofRepeatedChar(_ char: Character) -> Int { charBase + ofChar(char) }
    static func charOf(_ code: Int) -> Character? {
        guard code >= charBase, let scalar = Unicode.Scalar(code % charBase) else { return nil }
        return Character(scalar)
    }
}

struct TextLetters: Sendable {
    let tag: String
    let name: String
    let rows: [String]
    let apostrophe: Character
    let accents: [Character: String]
    let onL2: String

    var hasL2: Bool { !onL2.isEmpty }
    func second(_ char: Character) -> Character? {
        guard let first = accents[char]?.first, onL2.contains(first) else { return nil }
        return first
    }
    func variants(_ char: Character) -> String? { accents[char].map { String(char) + $0 } }
}

/// The numbers, letters, symbols and PIN geometry of Android `TextLayouts.kt:77`.
struct TextLayout: Sendable {
    let letters: TextLetters
    var latin: TextLetters? = nil
    var tag: String { letters.tag }

    func letterRows(onLatin: Bool, secret: Bool) -> [[KeyDef]] {
        let shown = (onLatin ? latin : nil) ?? letters
        return [numbers(), chars(shown.rows[0]) + [char("-"), char(shown.apostrophe)],
                chars(shown.rows[1]) + [done(300)],
                [key(TextKeys.shift, 200, kind: .modifier)] + chars(shown.rows[2]) + chars(",.&"), bottom(secret)]
    }

    func symbolRows(secret: Bool) -> [[KeyDef]] {
        let at = latin == nil ? char("@") : char("@", code: TextKeys.ofRepeatedChar("@"))
        return [numbers(), [at] + chars("#$%&*()-+=/"), chars("!?:;\"'_~|") + [done(300)],
                chars("[]{}<>^`\\€£°"), bottom(secret)]
    }

    private func numbers() -> [KeyDef] {
        latin == nil ? chars("1234567890") + [key(TextKeys.backspace, 200)] : chars("1234567890@") + [key(TextKeys.backspace, 300)]
    }

    private func bottom(_ secret: Bool) -> [KeyDef] {
        var before = [key(TextKeys.symbols, 200)]
        if latin != nil { before.append(key(TextKeys.script, 200)) }
        before.append(key(TextKeys.left, 100, glyph: .arrow))
        var after = [key(TextKeys.right, 100, glyph: .arrow)]
        if secret { after.append(key(TextKeys.reveal, 100)) }
        after.append(key(TextKeys.paste, 200, glyph: .hide))
        let width = latin == nil ? 1200.0 : 1400.0
        let space = width - before.reduce(0) { $0 + $1.weight } - after.reduce(0) { $0 + $1.weight }
        return before + [key(TextKeys.space, space, glyph: .space)] + after
    }
}

enum TextLayouts {
    private static let qwerty = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private static let qwertz = ["qwertzuiop", "asdfghjkl", "yxcvbnm"]

    private static func letters(_ tag: String, _ name: String, _ rows: [String], _ accents: [Character: String],
                                _ l2: String, apostrophe: Character = "'") -> TextLetters {
        TextLetters(tag: tag, name: name, rows: rows, apostrophe: apostrophe, accents: accents, onL2: l2)
    }

    static let all: [TextLayout] = {
        let en = letters("en", "English", qwerty, ["a":"àáâäãåā", "c":"çćč", "e":"èéêëēė", "i":"ìíîïī", "n":"ñń",
                                                   "o":"òóôöõøō", "s":"ßśš", "u":"ùúûüū", "y":"ýÿ", "z":"žźż"], "")
        let cs = letters("cs", "Čeština", qwertz, ["a":"á", "c":"č", "d":"ď", "e":"ěé", "i":"í", "n":"ň", "o":"ó", "r":"ř",
                                                   "s":"š", "t":"ť", "u":"ůú", "y":"ý", "z":"ž"], "áčďěíňóřšťůýž")
        let de = letters("de", "Deutsch", qwertz, ["a":"äàáâ", "c":"ç", "e":"éèê", "n":"ñ", "o":"öóô", "s":"ßẞ", "u":"üúû"], "äößü")
        let es = letters("es", "Español", qwerty, ["a":"áàâäª", "c":"ç", "e":"éèêë", "i":"íìîï", "n":"ñ", "o":"óòôöº", "u":"úüùû",
                                                   "?":"¿", "!":"¡"], "áéíñóú")
        let fr = letters("fr", "Français", qwerty, ["a":"àâæáä", "c":"ç", "e":"éèêë", "i":"îïí", "n":"ñ", "o":"ôœóö",
                                                     "u":"ùûüú", "y":"ÿ"], "àçéîôùÿ")
        let pt = letters("pt-BR", "Português", qwerty, ["a":"ãáâàª", "c":"ç", "e":"éêè", "i":"íî", "n":"ñ", "o":"óõôº", "u":"úü"], "ãçéíóú")
        let uk = letters("uk", "Українська", ["йцукенгшщзхї", "фівапролджє", "ячсмитьбю"], ["г":"ґ"], "ґ", apostrophe: "’")
        return [en, cs, de, es, fr, pt].map { TextLayout(letters: $0) } + [TextLayout(letters: uk, latin: en)]
    }()

    static func forTag(_ tag: String) -> TextLayout? {
        func language(_ tag: String) -> String { String(tag.prefix { $0 != "-" && $0 != "_" }).lowercased() }
        let base = language(tag)
        return all.first { language($0.tag) == base }
    }

    static func digitRows(secret: Bool) -> [[KeyDef]] {
        [chars("123") + [key(TextKeys.backspace, 100)], chars("456") + [key(TextKeys.left, 100, glyph: .arrow)],
         chars("789") + [key(TextKeys.right, 100, glyph: .arrow)],
         (secret ? [key(TextKeys.reveal, 100), char("0")] : [char("0", weight: 200)]) + [done(200)]]
    }
}

private func char(_ value: Character, code: Int? = nil, weight: Double = 100) -> KeyDef {
    KeyDef(code: code ?? TextKeys.ofChar(value), legend: String(value), weight: weight, kind: .char, glyph: .text)
}
private func chars(_ values: String) -> [KeyDef] { values.map { char($0) } }
private func key(_ code: Int, _ weight: Double, kind: KeyKind = .special, glyph: KeyGlyph = .text) -> KeyDef {
    KeyDef(code: code, legend: "", weight: weight, kind: kind, glyph: glyph)
}
private func done(_ weight: Double) -> KeyDef { key(TextKeys.done, weight, kind: .hide, glyph: .hide) }
