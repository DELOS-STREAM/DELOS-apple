import Foundation
import Testing
@testable import DelosUI

/// The dock's tile labels in every language at every interface size (Android DockLabelsTest; owner, 2026-12-15: two lines rather
/// than overlapping): with the real tile order of every row, neighbouring labels keep ``DockLabels/clearance`` between them, no label
/// takes more than two lines, and a row whose labels fit on one line keeps them there. The labels come from the String Catalog.
@Suite struct DockLabelsTests {
    /// Advances of Figtree SemiBold (figtree.ttf at weight 600, fontTools, no kerning) in em for the characters the labels use.
    /// Figtree has no Cyrillic, CJK or Hangul: Cyrillic is taken at 0.6 em (the fallback font, estimated), CJK and Hangul at 1 em.
    private static let advances: [Character: Double] = {
        let chars = Array(" -.ABCDEFGHJKLMOPQRSTUVabcdefghijklmnopqrstuvyzáéíóýčůž’ã")
        let em: [Double] = [
            0.242, 0.412, 0.233, 0.7, 0.612, 0.723, 0.695, 0.59, 0.55, 0.75, 0.75, 0.538, 0.644, 0.53, 0.853, 0.783, 0.594, 0.785, 0.638, 0.609,
            0.572, 0.705, 0.711, 0.524, 0.592, 0.544, 0.592, 0.551, 0.384, 0.595, 0.565, 0.25, 0.282, 0.517, 0.236, 0.863, 0.564, 0.581, 0.597,
            0.587, 0.363, 0.466, 0.393, 0.564, 0.542, 0.556, 0.482, 0.521, 0.553, 0.25, 0.581, 0.556, 0.544, 0.564, 0.482, 0.204, 0.521,
        ]
        return Dictionary(uniqueKeysWithValues: zip(chars, em))
    }()

    private func em(_ text: String) -> Double {
        text.reduce(0) { sum, c in
            let code = c.unicodeScalars.first!.value
            if let a = Self.advances[c] { return sum + a }
            if code >= 0x2E80 { return sum + 1 }
            if (0x400...0x4FF).contains(code) { return sum + 0.6 }
            Issue.record("no advance for '\(c)' in \"\(text)\"")
            return sum
        }
    }

    static let languages = ["en", "cs", "es", "pt-BR", "fr", "de", "uk", "ja", "ko", "zh-Hans"]
    private let scales = [1.0, 1.2, 1.3]

    /// The catalog's strings: key → language → text.
    static let catalog: [String: [String: String]] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DelosUI/Resources/Localizable.xcstrings")
        let json = try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var out: [String: [String: String]] = [:]
        for (key, entry) in json["strings"] as! [String: Any] {
            let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            for (language, value) in localizations {
                if let text = ((value as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String { out[key, default: [:]][language] = text }
            }
        }
        return out
    }()

    /// The catalog's string in [language].
    private func string(_ key: String, _ language: String) -> String {
        #if DELOS_XBOX
        if let text = XboxTexts.texts(language)[key] { return text }
        #endif
        guard let text = Self.catalog[key]?[language] else { Issue.record("no \(language) text for \(key)"); return key }
        return text
    }

    /// Whose stream it is, and whether leaving it quits the game.
    private struct Look {
        let variant: StreamMenuVariant
        var leavingQuits = false
    }

    /// Every row the dock shows: a PC's and a console's (with and without Brightness), each with either name of the Pearl tile.
    private func rows() -> [(String, [BarItem], Look, Bool)] {
        var rows: [(String, [BarItem], Look, Bool)] = []
        let capabilities = StreamMenuCapabilities.platform
        let touch = StreamMenuCapabilities(systemKeyboard: true, brightness: true, touchscreen: true)
        for ps in [false, true] {
            for supersampling in [false, true] {
                let variants: [[BarItem]] = ps
                    ? [[.resume, .overlay, .brightness, .upscaler, .frameGeneration, .more, .disconnect, .quit],
                       [.resume, .overlay, .upscaler, .frameGeneration, .more, .disconnect, .quit], touch.tiles(for: .playStation)]
                    : [capabilities.tiles, touch.tiles]
                for items in variants { rows.append(("\(ps ? "ps" : "pc") \(items.count) supersampling=\(supersampling)", items, Look(variant: ps ? .playStation : .pc), supersampling)) }
            }
        }
        #if DELOS_XBOX
        for supersampling in [false, true] {
            #if DELOS_XBOX_CLOUD
            let looks = [Look(variant: .xbox), Look(variant: .xbox, leavingQuits: true)]
            #else
            let looks = [Look(variant: .xbox)]
            #endif
            for look in looks {
                rows.append(("\(look) supersampling=\(supersampling)", touch.tiles(for: .xbox, leavingQuits: look.leavingQuits), look, supersampling))
            }
        }
        #endif
        return rows
    }

    private func labels(_ items: [BarItem], look: Look, supersampling: Bool, _ language: String) -> [String] {
        items.map { string(DockLabels.labelKey($0, variant: look.variant, leavingQuits: look.leavingQuits, supersampling: supersampling), language) }
    }

    @Test func neighbouringLabelsKeepTheirClearanceInEveryLanguageAndSize() {
        for language in Self.languages {
            for ts in scales {
                for (name, items, look, supersampling) in rows() {
                    let labels = labels(items, look: look, supersampling: supersampling, language)
                    let width = { (text: String) in self.em(text) * StreamDockLayout.labelSize * ts }
                    let fits = DockLabels.fit(oneLine: labels.map(width), twoLines: labels.map { DockLabels.twoLineWidth($0, width: width) })
                    let at = "\(language) at \(ts), \(name)"
                    for i in 0..<(fits.count - 1) {
                        let clear = DockLabels.pitch - fits[i].width / 2 - fits[i + 1].width / 2
                        #expect(clear >= DockLabels.clearance - 0.01, "\(at): \(labels[i]) / \(labels[i + 1]) \(clear)")
                    }
                    for i in fits.indices {
                        #expect((1...2).contains(fits[i].lines), "\(at): \(labels[i])")
                        // A label is set narrower than its words only where it has no place to wrap; Ukrainian's widths are estimated
                        if fits[i].broken && language != "uk" { #expect(DockLabels.breaks(labels[i]).isEmpty, "\(at): \(labels[i]) broken though it can wrap") }
                    }
                }
            }
        }
    }

    @Test func aRowThatFitsOnOneLineKeepsIt() {
        // English at 100 %: every row as it was, one line each, the labels at their own widths
        for (name, items, look, supersampling) in rows() {
            let labels = labels(items, look: look, supersampling: supersampling, "en")
            let width = { (text: String) in self.em(text) * StreamDockLayout.labelSize }
            let fits = DockLabels.fit(oneLine: labels.map(width), twoLines: labels.map { DockLabels.twoLineWidth($0, width: width) })
            #expect(fits.map(\.lines) == Array(repeating: 1, count: labels.count), "\(name)")
            #expect(fits.map(\.width) == labels.map(width), "\(name)")
        }
    }

    @Test func theWidestLabelThatCanWrapGoesOnTwoLines() {
        // Spanish at 120 %, a PC's row: "Gen. fotogramas" wraps between its words, its neighbours stay on one line
        let w = { (text: String) in self.em(text) * StreamDockLayout.labelSize * 1.2 }
        let labels = ["Bitrate", "Escalador", "Gen. fotogramas", "Más"]
        let fits = DockLabels.fit(oneLine: labels.map(w), twoLines: labels.map { DockLabels.twoLineWidth($0, width: w) })
        #expect(fits.map(\.lines) == [1, 1, 2, 1])
        #expect(abs(fits[2].width - max(w("Gen."), w("fotogramas"))) < 0.01)
        // With Supersampling the one word "Supermuestreo" cannot wrap: it is set as wide as its neighbours leave it, broken
        let ss = ["Bitrate", "Supermuestreo", "Gen. fotogramas", "Más"]
        let ssFits = DockLabels.fit(oneLine: ss.map(w), twoLines: ss.map { DockLabels.twoLineWidth($0, width: w) })
        #expect(DockLabels.twoLineWidth("Supermuestreo", width: w) == nil)
        #expect(ssFits[1].broken && ssFits[1].width < w("Supermuestreo"))
        #expect(abs(DockLabels.pitch - ssFits[1].width / 2 - ssFits[2].width / 2 - DockLabels.clearance) < 0.01)
        // A hyphen and CJK characters are places to wrap; a small kana or the long-vowel mark does not start a line
        #expect(DockLabels.breaks("Frame-gen").map { "\($0.0)|\($0.1)" } == ["Frame-|gen"])
        #expect(DockLabels.breaks("スーパー").allSatisfy { $0.1.first != "ー" })
    }

    /// A broken label is laid out on its two lines with a hyphen at a hyphenation point of its language (Android `Hyphens.Auto`): each
    /// line fits the label's width, and the lines give back the label. In every language at every size; Japanese and Chinese break
    /// between characters, without a hyphen.
    @Test func aBrokenLabelIsHyphenatedOnTwoLinesThatFitItsWidth() {
        var broken = 0
        for language in Self.languages {
            let locale = Locale(identifier: language)
            for ts in scales {
                for (name, items, look, supersampling) in rows() {
                    let labels = labels(items, look: look, supersampling: supersampling, language)
                    let width = { (text: String) in self.em(text) * StreamDockLayout.labelSize * ts }
                    let fits = DockLabels.fit(oneLine: labels.map(width), twoLines: labels.map { DockLabels.twoLineWidth($0, width: width) })
                    for (label, fit) in zip(labels, fits) where fit.broken {
                        broken += 1
                        let lines = DockLabels.hyphenated(label, width: fit.width, locale: locale, measure: width)
                        let at = "\(language) at \(ts), \(name): \(label) → \(lines)"
                        #expect(lines.count == 2, "\(at)")
                        #expect(width(lines[0]) <= fit.width + 0.01, "\(at)")
                        let hyphen = lines[0].hasSuffix("-") && !label.hasPrefix(lines[0])
                        let back = (hyphen ? String(lines[0].dropLast()) : lines[0]) + lines[1]
                        #expect(back.replacingOccurrences(of: " ", with: "") == label.replacingOccurrences(of: " ", with: ""), "\(at)")
                        if ["ja", "zh-Hans"].contains(language) { #expect(!hyphen, "\(at)") }
                    }
                }
            }
        }
        #expect(broken > 0)
    }

    @Test func supermuestreoBreaksAtASpanishHyphenationPoint() {
        // Spanish at 120 %, beside "Gen. fotogramas": the fitted width holds "Super-", not the whole word; a hyphen ends the first line
        let w = { (text: String) in self.em(text) * StreamDockLayout.labelSize * 1.2 }
        let ss = ["Bitrate", "Supermuestreo", "Gen. fotogramas", "Más"]
        let fit = DockLabels.fit(oneLine: ss.map(w), twoLines: ss.map { DockLabels.twoLineWidth($0, width: w) })[1]
        let lines = DockLabels.hyphenated("Supermuestreo", width: fit.width, locale: Locale(identifier: "es"), measure: w)
        #expect(lines[0].hasSuffix("-") && lines[0].count > 2, "\(lines)")
        #expect(String(lines[0].dropLast()) + lines[1] == "Supermuestreo")
        // A language without a point that fits, or CJK: between characters, no hyphen
        let cjk = DockLabels.hyphenated("超级采样超级采样", width: 3 * StreamDockLayout.labelSize, locale: Locale(identifier: "zh-Hans"), measure: w)
        #expect(cjk.count == 2 && !cjk[0].hasSuffix("-") && cjk.joined() == "超级采样超级采样")
    }
}
