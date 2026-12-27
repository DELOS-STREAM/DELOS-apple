import SwiftUI

/// The parts of the welcome film that have a place of their own: the ring with the words under it, the poses of iPhone Duo with their heading, what
/// begins and what skips.
enum WelcomePart: CaseIterable { case brand, poses, begin, skip }

/// Where the parts of the welcome stand, in points of the film. One centred column; on the unfolded iPhone Duo the brand has one half and
/// the rest the other, and nothing is between them, where the fold is (docs/ARCHITECTURE.md, "iPhone Duo").
struct WelcomePlaces: Equatable {
    /// The two halves; nil: the one column in ``room``.
    var halves: Duo.Halves?
    var room: CGRect
    /// The ring's middle during the film; nil: where the layout has it.
    var film: CGPoint?
    /// How far the ring has glided from ``film`` to its place, 0 to 1.
    var settled = 1.0
    /// The ring's side.
    var ring: Double
    /// Over the poses' button and over what begins, over the way out.
    var beginGap: Double
    var skipGap: Double
    /// What the text keeps from the area's sides.
    var margin: Double

    private func area(_ part: WelcomePart) -> CGRect {
        guard let halves else { return room }
        return part == .brand ? halves.brand : halves.panel
    }

    /// The width a part may have.
    func width(_ part: WelcomePart) -> Double { max(area(part).width - 2 * margin, 0) }

    func frames(_ sizes: [WelcomePart: CGSize]) -> [WelcomePart: CGRect] {
        var frames: [WelcomePart: CGRect] = [:]
        func stack(_ parts: [WelcomePart]) {
            let parts = parts.filter { sizes[$0] != nil }
            guard let first = parts.first else { return }
            let area = area(first)
            func gap(_ part: WelcomePart) -> Double { part == first ? 0 : part == .skip ? skipGap : beginGap }
            var y = area.midY - parts.reduce(0) { $0 + gap($1) + sizes[$1]!.height } / 2
            for part in parts {
                let size = sizes[part]!
                y += gap(part)
                frames[part] = CGRect(x: area.midX - size.width / 2, y: y, width: size.width, height: size.height)
                y += size.height
            }
        }
        if halves == nil {
            stack([.brand, .begin, .skip])
        } else {
            stack([.brand])
            stack([.poses, .begin, .skip])
        }
        if let film, let brand = frames[.brand] {
            frames[.brand] = brand.offsetBy(dx: (film.x - brand.midX) * (1 - settled), dy: (film.y - brand.minY - ring / 2) * (1 - settled))
        }
        return frames
    }
}

extension Duo {
    /// The two parts of the unfolded display on either side of the fold, whether it is active or flat.
    struct Halves: Equatable {
        var brand: CGRect
        var panel: CGRect
        /// The panel is under the brand, not beside it.
        var stacked: Bool
    }

    /// The welcome film's end uses both halves of the inner display in every pose (owner, 2026-12-27), so bending the device moves nothing. Nil where
    /// it is one centred column: on the outer display, and while the closed picture still stands on the open one.
    var welcome: Halves? {
        // Upright the layout is the open one's from the start (``DuoMotion/path(from:to:)``)
        if pose == .tall || lower != nil {
            let top = lower == nil ? window.midY - Self.foldRoom / 2 : column.maxY, bottom = lower?.minY ?? window.midY + Self.foldRoom / 2
            return Halves(brand: CGRect(x: 0, y: 0, width: window.width, height: top),
                          panel: CGRect(x: 0, y: bottom, width: window.width, height: window.maxY - safe.bottom - bottom), stacked: true)
        }
        guard unfolded, let side else { return nil }
        let start = side.minX + Self.margin * unit
        return Halves(brand: CGRect(x: 0, y: 0, width: column.maxX, height: window.height),
                      panel: CGRect(x: start, y: 0, width: window.maxX - start, height: window.height), stacked: false)
    }

    /// Where the welcome film's ring, dust, curtain and wave have their middle: the whole display's. While the closed picture stands on the open
    /// display it is that picture's.
    var filmCenter: CGPoint {
        let width = unfolded || rail == nil ? window.width : main.width
        return CGPoint(x: window.maxX - width / 2, y: window.midY)
    }
}

/// Puts the welcome's parts at ``WelcomePlaces``. One layout with the same views in every pose, so they glide with it.
struct WelcomeLayout: Layout {
    let places: WelcomePlaces

    fileprivate struct Part: LayoutValueKey { static let defaultValue: WelcomePart? = nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        func room(_ part: WelcomePart) -> ProposedViewSize { ProposedViewSize(width: places.width(part), height: nil) }
        var sizes: [WelcomePart: CGSize] = [:]
        for view in subviews { if let part = view[Part.self] { sizes[part] = view.sizeThatFits(room(part)) } }
        let frames = places.frames(sizes)
        for view in subviews {
            guard let part = view[Part.self], let frame = frames[part] else { continue }
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: room(part))
        }
    }
}

extension View {
    /// One of the parts ``WelcomeLayout`` places; it glides as one piece.
    func welcomePart(_ part: WelcomePart) -> some View { geometryGroup().layoutValue(key: WelcomeLayout.Part.self, value: part) }
}
