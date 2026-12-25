import DelosData
import DelosHost
import SwiftUI
import Testing
@testable import DelosUI

/// Home on iPhone Duo (``HomeDuoLayout``): in every pose the parts follow each other inside their area, clear of the
/// bars, the rail and the fold.
@MainActor @Suite struct HomeDuoLayoutTests {
    private static let parts = [HomeDuoParts.full, HomeDuoParts(about: true), HomeDuoParts(ratings: true), HomeDuoParts(), HomeDuoParts(about: true, badges: false)]
    private static let duos = DuoTests.all.map { Duo($0) }

    private func home(_ duo: Duo, rich: Bool = true) -> (stage: Stage, layout: HomeDuoLayout) {
        let stage = duo.stage(in: duo.main)
        return (stage, HomeDuoLayout(stage: stage, duo: duo, rich: rich)!)
    }

    /// While the device opens the library is the closed display's; bending the open or the upright device moves nothing.
    @Test func openingAndBendingMoveNothing() {
        for rich in [true, false] {
            let layouts = Self.duos.map { home($0, rich: rich).layout }
            #expect(layouts.map(\.shape) == [.column, .open, .open, .tall, .tall])
            var held = DuoTests.all[1]
            held.unfolded = false
            #expect(home(Duo(held), rich: rich).layout == layouts[0])
            #expect(layouts[1] == layouts[2] && layouts[3] == layouts[4])
        }
        #expect(HomeDuoLayout(stage: Stage(size: CGSize(width: 393, height: 852)), duo: nil, rich: true) == nil)
        #expect(HomeDuoLayout(stage: Stage(size: CGSize(width: 678, height: 466)), duo: Duo(DuoWindow(size: CGSize(width: 678, height: 466))), rich: true) == nil, "the tent")
    }

    @Test func thePartsFollowEachOtherWithTheirGaps() {
        for duo in Self.duos {
            for rich in [true, false] {
                let (stage, l) = home(duo, rich: rich)
                for parts in Self.parts where rich || !parts.ratings {
                    let b = l.block(parts)
                    #expect(b.title >= l.top - 0.01 && b.end <= l.bottom + 0.01, "\(duo.pose) \(parts)")
                    // The name never gets less than a line of large letters and a logo's air
                    #expect(b.titleBox >= 88, "\(duo.pose) \(parts) \(b.titleBox)")
                    var starts = [b.stats], ends = [b.stats + StatLines.row]
                    if l.shape != .tall, parts.badges { starts.append(b.pills); ends.append(b.pills + HomeDuoLayout.pills) }
                    if let y = b.about { starts.append(y); ends.append(y + HomeDuoLayout.about) }
                    if let y = b.ratings { starts.append(y); ends.append(y + (l.shape == .tall ? HomeDuoLayout.ringTall : HomeDuoLayout.ringColumn)) }
                    #expect(b.stats - (b.title + b.titleBox) >= 17.9)
                    for i in starts.indices.dropFirst() { #expect(starts[i] - ends[i - 1] >= 17.9, "\(duo.pose) \(parts) \(i)") }
                    #expect((b.about != nil) == parts.about && (b.ratings != nil) == parts.ratings)
                }
                // The row: its ring inside the area, the focused cover and the next one clear of the rail
                let reach = HomeCompact.ringReach(l.coverHeight)
                #expect(l.coverTop - reach - l.bottom >= (l.shape == .column ? HomeDuoLayout.ringGapClosed : HomeDuoLayout.ringGap) - 0.01)
                #expect(l.coverTop + l.coverHeight + reach <= stage.height - stage.safe.bottom - 48 + 0.01)
                #expect(l.coverHeight >= (l.shape == .column ? 400 : 324))
                #expect(l.rowStart + l.wide + l.covers.gap + 30 < stage.width - l.rowInset - l.fadeEnd, "the next cover shows before the fade")
                #expect(l.rowStart - l.covers.tile * (CoverGeometry.focusScale - 1) / 2 - HomeCompact.ring * CoverGeometry.focusScale >= l.fadeStart)
                #expect((l.boxes.map { $0.x + $0.width } ?? l.side + l.width) <= stage.width - stage.safe.trailing - 0.01)
            }
        }
    }

    /// Unfolded (owner, 2026-12-25): 64 under the header, 56 over the hints' glyphs, and every focused cover's ring ends at the content's side.
    @Test func theOpenLibraryKeepsItsDistances() {
        for duo in Self.duos.dropFirst() {
            for rich in [true, false] {
                let (stage, l) = home(duo, rich: rich), ring = HomeCompact.ring * HomeCompact.focusScale, grown = HomeCompact.focusScale - 1
                #expect(abs(l.rowStart - l.wide * grown - ring - l.side) < 1.1, "the first cover grows to the left")
                #expect(abs(l.rowStart - l.covers.restShift - l.covers.tile * grown / 2 - ring - l.side) < 0.01)
                guard l.shape == .open else { continue }
                #expect(l.top >= DuoRailLayout.headerEnd + 64 && l.coverTop + l.coverHeight + HomeCompact.ringReach(l.coverHeight) <= stage.height - 156 + 0.01)
                let b = l.block(.full)
                #expect(b.stats - b.title - b.titleBox >= 23.9 && b.about! - b.pills - HomeDuoLayout.pills >= 23.9 && b.ratings! - b.about! - HomeDuoLayout.about >= 23.9)
            }
        }
    }

    /// The words, the boxes and the second cover stay out of the fold; upright the words end above it and the covers begin below.
    @Test func nothingToReadOrTouchLiesInTheFold() {
        let (_, book) = home(Self.duos[2])
        let fold = Self.duos[2].fold!, unit = Self.duos[2].unit
        #expect(book.side + book.width <= fold.minX / unit && book.boxes!.x >= fold.maxX / unit - 0.01)
        #expect(abs(book.rowStart + book.covers.itemStart(1) - book.boxes!.x) < 0.01 && book.rowStart + book.wide + HomeCompact.ring * HomeCompact.focusScale <= fold.minX / unit)
        let (_, seated) = home(Self.duos[3])
        let across = Self.duos[3].fold!
        #expect(seated.bottom < across.minY / unit && seated.coverTop - HomeCompact.ringReach(seated.coverHeight) > across.maxY / unit)
    }

    @Test func aNameIsLargeInOneLineOrStandsInTwo() {
        // Every letter 80 wide at size 100
        let measure = { (text: String) in Double(text.count) * 80 }
        let short = HomeDuoTitle.fit("Hades", width: 596, box: 92, measure: measure)
        #expect(short.lines == ["Hades"] && short.size > 80)
        let long = HomeDuoTitle.fit("Hollow Knight: Silksong", width: 596, box: 92, measure: measure)
        #expect(long.lines == ["Hollow Knight:", "Silksong"] && long.size > 40)
        let word = HomeDuoTitle.fit("Supercalifragilistic", width: 596, box: 92, measure: measure)
        #expect(word.lines.count == 1 && word.size >= HomeDuoTitle.least)
    }

    /// The pictures go with the pose: the focus goes back to their game's cover, and stays where it is on anything else.
    @Test func aPictureGivesTheFocusBackToItsGame() {
        let focus = FocusModel(), app = HostApp(id: 7, title: "A"), cover = AnyHashable(GameLibrary.id(app))
        focus.register(cover, frame: CGRect(x: 0, y: 500, width: 100, height: 150)) {}
        focus.register("cover-other", frame: CGRect(x: 200, y: 200, width: 100, height: 150)) {}
        focus.register(HomeDuoPicture.id(0), frame: CGRect(x: 200, y: 0, width: 100, height: 60)) {}
        focus.focus(HomeDuoPicture.id(0))
        HomeDuoPicture.handBack(focus, to: app)
        #expect(focus.focused == cover)
        focus.focus("cover-other")
        HomeDuoPicture.handBack(focus, to: app)
        #expect(focus.focused == AnyHashable("cover-other"))
    }

    @Test func aPictureIsSelectedNotStarted() {
        func label(_ focused: String) -> String? {
            ShellHints.hints(ShellHints.Context(screen: .home(hostID: "pc"), focused: focused), kind: .controller).first { $0.button == .pad(.south) }?.label
        }
        #expect(label(HomeDuoPicture.id(0)) == L("shell_hint_select"))
        #expect(label("cover-1") == L("shell_hint_start"))
    }
}
