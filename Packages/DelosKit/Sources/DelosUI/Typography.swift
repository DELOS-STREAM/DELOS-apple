import CoreText
import Foundation
import SwiftUI

/// The bundled fonts: Unbounded for headings and the wordmark, Figtree for text, Phosphor (Regular and Fill) for icons,
/// JetBrains Mono for the statistics overlay's readings.
public enum DelosFonts {
    private static let files = ["unbounded", "figtree", "phosphor_regular", "phosphor_fill", "jetbrains_mono"]

    /// Registers the bundled fonts for this process; call once at launch. Returns the files that failed to register.
    @discardableResult
    public static func register() -> [String] {
        files.filter { name in
            guard let url = Bundle.module.url(forResource: name, withExtension: "ttf") else { return true }
            var error: Unmanaged<CFError>?
            let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            // Already registered (a second call) counts as registered
            if !ok, let error = error?.takeRetainedValue(),
               CFErrorGetCode(error) == CTFontManagerError.alreadyRegistered.rawValue {
                return false
            }
            return !ok
        }
    }

    static func unbounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .custom("Unbounded", fixedSize: size).weight(weight)
    }

    static func figtree(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Figtree", fixedSize: size).weight(weight)
    }

    /// JetBrains Mono at a weight of its variable axis (100–800): the statistics overlay's readings and labels, with
    /// Android's exact weights (`FontWeight(650)` and the like, StatsOverlay.kt), which `Font.Weight` cannot express.
    static func mono(_ size: CGFloat, weight: Double = 400) -> Font {
        Font(monoFont(size, weight: weight))
    }

    /// ``mono(_:weight:)`` as a Core Text font, for measuring.
    static func monoFont(_ size: CGFloat, weight: Double = 400) -> CTFont { variable("JetBrains Mono", size, weight: weight) }

    /// Figtree as a Core Text font at a weight of its variable axis, for measuring.
    static func figtreeFont(_ size: CGFloat, weight: Double = 400) -> CTFont { variable("Figtree", size, weight: weight) }

    /// Unbounded as a Core Text font at a weight of its variable axis, for measuring.
    static func unboundedFont(_ size: CGFloat, weight: Double = 600) -> CTFont { variable("Unbounded", size, weight: weight) }

    private static func variable(_ family: String, _ size: CGFloat, weight: Double) -> CTFont {
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [NSNumber(value: 0x7767_6874): NSNumber(value: weight)],
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }

    /// The advance of [text] in [font], points.
    static func width(_ text: String, _ font: CTFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// The height of [text] in [font] wrapped to [width], points.
    static func height(_ text: String, _ font: CTFont, width: CGFloat) -> CGFloat {
        let framesetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil,
                                                                CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        return ceil(size.height)
    }

    /// Where the lines of [text] in [font] end when it is wrapped to [width], points.
    static func breaks(_ text: String, _ font: CTFont, width: CGFloat) -> [Int] {
        let string = NSAttributedString(string: text, attributes: [.font: font]), typesetter = CTTypesetterCreateWithAttributedString(string)
        var ends = [0]
        while let at = ends.last, at < string.length { ends.append(at + max(CTTypesetterSuggestLineBreak(typesetter, at, Double(width)), 1)) }
        return ends
    }

    /// The icon font [symbol] is drawn in.
    static func symbol(_ symbol: String, _ size: CGFloat, filled: Bool) -> Font {
        #if DELOS_XBOX
        if let font = XboxGlyphs.font(symbol, size, filled: filled) { return font }
        #endif
        return self.symbol(size, filled: filled)
    }

    static func symbol(_ size: CGFloat, filled: Bool) -> Font {
        .custom(filled ? "Phosphor-Fill" : "Phosphor", fixedSize: size)
    }
}

/// A Phosphor icon from ``Symbols`` at a size in stage pixels. [filled] cross-fades from Regular to Fill over
/// ``Motion/iconFill`` (the Regular and the Fill glyph are both drawn, `Symbol` of DELOS for Android); the filled check is
/// the tick in a circle.
struct SymbolView: View {
    let symbol: String
    let size: Double
    var color: RGBA
    var filled = false
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack {
            Text(symbol)
                .font(DelosFonts.symbol(symbol, stage.tpx(size), filled: false))
                .opacity(filled ? 0 : 1)
            Text(symbol == Symbols.check ? Symbols.checkCircle : symbol)
                .font(DelosFonts.symbol(symbol, stage.tpx(size), filled: true))
                .opacity(filled ? 1 : 0)
        }
        .foregroundStyle(color.color)
        .animation(Motion.out(Motion.iconFill), value: filled)
        // A glyph of the icon font is a private-use character that VoiceOver cannot read: an icon is decoration, and an
        // icon-only control carries its own label
        .accessibilityHidden(true)
    }
}

extension String {
    /// The text as it is drawn over several lines: no line begins with the arrow of a path ("Preferences → API") or ends with a one-letter word
    /// (Czech "k", "v"), and the last line is never a single word.
    var keepingLines: String {
        let words = split(separator: " ", omittingEmptySubsequences: false)
        return words.enumerated().reduce(into: "") { text, word in
            let last = word.offset == words.count - 1
            text += word.element
            guard !last else { return }
            let letters = word.element.drop { $0 == "(" }
            let kept = letters.count == 1 && letters.first?.isLetter == true || words[word.offset + 1].hasPrefix("→") || word.offset == words.count - 2
            text += kept ? "\u{A0}" : " "
        }
    }
}
