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

    /// Figtree as a Core Text font at a weight of its variable axis, for measuring; [tabular]: with figures of one width (`monospacedDigit`).
    static func figtreeFont(_ size: CGFloat, weight: Double = 400, tabular: Bool = false) -> CTFont { variable("Figtree", size, weight: weight, tabular: tabular) }

    /// Unbounded as a Core Text font at a weight of its variable axis, for measuring.
    static func unboundedFont(_ size: CGFloat, weight: Double = 600) -> CTFont { variable("Unbounded", size, weight: weight) }

    private static func variable(_ family: String, _ size: CGFloat, weight: Double, tabular: Bool = false) -> CTFont {
        var attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [NSNumber(value: 0x7767_6874): NSNumber(value: weight)],
        ]
        if tabular {
            attributes[kCTFontFeatureSettingsAttribute] = [[kCTFontFeatureTypeIdentifierKey: kNumberSpacingType, kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector]]
        }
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

/// The widths of Figtree's texts on one line as SwiftUI draws them, each text measured once for a size and a weight.
@MainActor
enum DrawnText {
    struct Style: Hashable {
        let size: CGFloat
        var weight = 400.0
        /// Figures of one width (`monospacedDigit`).
        var tabular = false
    }

    private struct Key: Hashable { let text: String, style: Style }

    private static var fonts: [Style: CTFont] = [:]
    private static var widths: [Key: CGFloat] = [:]
    /// More texts than the settings have at two interface sizes: the oldest sizes' go with all the others.
    private static let most = 2000

    /// The width of [text], points; [tracking] is added to each character, [displayScale]: pixels in a point.
    static func width(_ text: String, _ style: Style, tracking: CGFloat = 0, displayScale: Double) -> CGFloat {
        whole(natural(text, style) + tracking * CGFloat(text.count), displayScale: displayScale)
    }

    /// SwiftUI gives a text whole pixels. By the pixel's length, as it does: multiplied, a width that ends on a pixel is now and then rounded
    /// to the one before.
    static func whole(_ width: CGFloat, displayScale: Double) -> CGFloat {
        let pixel = 1 / displayScale
        return (width / pixel).rounded(.up) * pixel
    }

    private static func natural(_ text: String, _ style: Style) -> CGFloat {
        let key = Key(text: text, style: style)
        if let width = widths[key] { return width }
        if widths.count >= most { (widths, fonts) = ([:], [:]) }
        let font = fonts[style] ?? DelosFonts.figtreeFont(style.size, weight: style.weight, tabular: style.tabular)
        fonts[style] = font
        let width = DelosFonts.width(text, font)
        widths[key] = width
        return width
    }
}

/// A Phosphor icon from ``Symbols`` at a size in stage pixels. [filled] cross-fades from Regular to Fill over
/// ``Motion/iconFill`` (the Regular and the Fill glyph are both drawn, `Symbol` of DELOS for Android); the filled check is
/// the tick in a circle. Nil: it never fills, and is one glyph.
struct SymbolView: View {
    let symbol: String
    let size: Double
    var color: RGBA
    var filled: Bool?
    @Environment(\.stage) private var stage

    var body: some View {
        Group {
            if let filled {
                ZStack {
                    regular.opacity(filled ? 0 : 1)
                    Text(symbol == Symbols.check ? Symbols.checkCircle : symbol)
                        .font(DelosFonts.symbol(symbol, stage.tpx(size), filled: true))
                        .opacity(filled ? 1 : 0)
                }
                .foregroundStyle(color.color)
                .animation(Motion.out(Motion.iconFill), value: filled)
            } else {
                regular.foregroundStyle(color.color)
            }
        }
        // A glyph of the icon font is a private-use character that VoiceOver cannot read: an icon is decoration, and an
        // icon-only control carries its own label
        .accessibilityHidden(true)
    }

    private var regular: Text { Text(symbol).font(DelosFonts.symbol(symbol, stage.tpx(size), filled: false)) }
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
