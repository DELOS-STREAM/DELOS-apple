import Testing
@testable import DelosUI

struct TextLayoutsTests {
    @Test func resolvesLanguageTagsAndDefersCompositionToTheSystem() {
        let expected = ["en":"en", "en-GB":"en", "cs":"cs", "de-AT":"de", "es-419":"es", "fr":"fr", "pt-BR":"pt-BR",
                        "pt_BR":"pt-BR", "pt":"pt-BR", "uk-UA":"uk", "UK":"uk"]
        for (tag, result) in expected { #expect(TextLayouts.forTag(tag)?.tag == result) }
        for tag in ["ja", "ko", "zh-CN", "zh-Hant-TW", "zh_CN", "pl", ""] { #expect(TextLayouts.forTag(tag) == nil) }
    }

    @Test func pagesHaveDistinctKeysMatchingWidthsAndFieldControls() {
        for secret in [false, true] {
            let pages = TextLayouts.all.flatMap {
                [$0.letterRows(onLatin: false, secret: secret), $0.letterRows(onLatin: true, secret: secret), $0.symbolRows(secret: secret)]
            } + [TextLayouts.digitRows(secret: secret)]
            for rows in pages {
                let codes = rows.flatMap { $0.map(\.code) }
                #expect(codes.count == Set(codes).count)
                let widths = rows.map { $0.reduce(0) { $0 + $1.weight } }
                #expect(widths.first == widths.last)
                #expect([TextKeys.backspace, TextKeys.left, TextKeys.right, TextKeys.done].allSatisfy(codes.contains))
                #expect(codes.contains(TextKeys.reveal) == secret)
            }
        }
        for layout in TextLayouts.all {
            #expect(Set(layout.letterRows(onLatin: false, secret: true).map { $0.reduce(0) { $0 + $1.weight } }).count == 1)
        }
    }

    @Test func stripsStartWithTheirKeyAndKeepThePrototypeL2Layer() throws {
        for layout in TextLayouts.all {
            for char in layout.letters.rows.joined() + "?!" {
                if let variants = layout.letters.variants(char) {
                    #expect(variants.first == char && variants.count == Set(variants).count)
                }
            }
        }
        func layer(_ tag: String) throws -> String {
            let letters = try #require(TextLayouts.forTag(tag)?.letters)
            return String(letters.rows.joined().compactMap(letters.second).sorted())
        }
        #expect(try layer("en") == "")
        #expect(try layer("cs") == String("áčďěíňóřšťůýž".sorted()))
        #expect(try layer("de") == "ßäöü")
        #expect(try layer("es") == "áéíñóú")
        #expect(try layer("uk") == "ґ")
        #expect(TextLayouts.forTag("fr")?.letters.second("c") != nil)
        #expect(TextLayouts.forTag("pt")?.letters.second("c") != nil)
    }
}
