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

    /// While the device opens the library is the closed display's; bending the upright device moves nothing, bending the open one only the row, and
    /// the words and boxes over it stay.
    @Test func openingAndBendingMoveNothingButTheRow() {
        for rich in [true, false] {
            let layouts = Self.duos.map { home($0, rich: rich).layout }
            #expect(layouts.map(\.shape) == [.column, .open, .open, .tall, .tall])
            var held = DuoTests.all[1]
            held.unfolded = false
            #expect(home(Duo(held), rich: rich).layout == layouts[0])
            #expect(layouts[3] == layouts[4])
            let (flat, book) = (layouts[1], layouts[2])
            #expect(flat.top == book.top && flat.width == book.width && flat.boxes! == book.boxes!)
            // A library without descriptions has a larger row while the display is flat
            if rich { #expect(flat.bottom == book.bottom && flat.coverTop == book.coverTop && flat.covers.scale == book.covers.scale) }
        }
        #expect(HomeDuoLayout(stage: Stage(size: CGSize(width: 393, height: 852)), duo: nil, rich: true) == nil)
        #expect(HomeDuoLayout(stage: Stage(size: CGSize(width: 678, height: 466)), duo: Duo(DuoWindow(size: CGSize(width: 678, height: 466))), rich: true) == nil, "the tent")
    }

    /// Owner, 2026-12-26: 988 × 450 and 2:3 in every pose; the row gets lower, never the wide cover narrower.
    @Test func theCoversKeepTheirRatios() {
        for duo in Self.duos {
            for rich in [true, false] {
                let (stage, l) = home(duo, rich: rich)
                let places = CoverPlaces(start: 0, pad: 0, covers: l.covers, scale: stage.scale)
                #expect(abs(places.place(0).width / places.place(0).height - 988.0 / 450) < 0.001, "\(duo.pose)")
                #expect(abs(places.place(1).width / places.place(1).height - 2.0 / 3) < 0.001 && places.place(1).height == places.place(0).height)
            }
        }
    }

    /// Flat the fold does not exist for the row; bent the first cover ends before it and the second one starts past it.
    @Test func onlyTheBookOpensTheRowAtTheFold() {
        for rich in [true, false] {
            for (duo, bent) in zip(Self.duos, [false, false, true, false, false]) {
                let covers = home(duo, rich: rich).layout.covers
                #expect((covers.firstExtra > 0) == bent && (abs(covers.itemStart(1) - covers.wide - covers.gap) < 0.001) != bent, "\(duo.pose)")
            }
        }
    }

    /// The last covers rest where the row ends, its last one's ring at the content's trailing side; the others at the row's start.
    @Test func theLastCoverEndsAtTheContentsSide() {
        for duo in Self.duos {
            let (stage, l) = home(duo), room = stage.width - l.rowInset, covers = l.covers
            let trailing = covers.start + covers.itemStart(15) - covers.restPlace(15, of: 16, in: room) + covers.tile * (1 + (HomeCompact.focusScale - 1) / 2)
            #expect(abs(room - trailing - HomeCompact.ring * HomeCompact.focusScale - l.side) < 0.01, "\(duo.pose)")
            #expect(covers.restPlace(1, of: 16, in: room) == covers.restPlace(1) && covers.restPlace(0, of: 1, in: room) == 0)
        }
    }

    /// A badge in the scaled row starts at its old size, whatever turn it is, and ends at its own.
    @Test func whatStandsInACoverKeepsItsSizeInTheScaledRow() {
        var turn = CoverTurn()
        #expect(turn.scale == 1)
        for from in [1.25, 0.8] {
            turn.start(from: from)
            #expect(turn.scale == from)
            let before = turn.animatableData
            turn.settle()
            #expect(turn.scale == 1)
            var halfway = turn
            halfway.animatableData = (before + turn.animatableData) / 2
            #expect(abs(halfway.scale - (1 + from) / 2) < 1e-9)
        }
    }

    /// While the row glides no cover dissolves where only its old place lies in the edge; the end of an earlier glide does not end the later one.
    @Test func noCoverDissolvesWhileTheRowGlides() {
        let (stage, l) = home(Self.duos[0]), spots = RowSpots()
        spots.configure(RowSpots.Layout(places: CoverPlaces(start: stage.px(l.covers.start), pad: 0, covers: l.covers, scale: stage.scale), count: 16, reach: stage.px(60)))
        spots.show(offset: 0, viewport: stage.px(stage.width - l.rowInset))
        #expect(spots.spot(0).near)
        let first = spots.rest(), second = spots.rest()
        #expect(!spots.spot(0).near && spots.spot(0).visible)
        spots.wake(first)
        #expect(!spots.spot(0).near)
        spots.wake(second)
        #expect(spots.spot(0).near)
    }

    /// The column's description has as many lines as it needs and the band has room for, the name getting what they leave.
    @Test func theColumnsDescriptionTakesTheFreeRoom() {
        let l = home(Self.duos[0]).layout, full = l.block(.full), short = l.block(.full, aboutLines: 2)
        #expect(full.aboutLines > HomeDuoLayout.aboutLines && full.titleBox >= HomeDuoLayout.titleKept)
        #expect(short.aboutLines == 2 && short.titleBox > full.titleBox)
        #expect(home(Self.duos[1]).layout.block(.full).aboutLines == HomeDuoLayout.aboutLines)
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
                    if let y = b.about { starts.append(y); ends.append(y + Double(b.aboutLines) * HomeDuoLayout.aboutLine) }
                    if let y = b.ratings { starts.append(y); ends.append(y + (l.shape == .tall ? HomeDuoLayout.ringTall : HomeDuoLayout.ringColumn)) }
                    #expect(b.stats - (b.title + b.titleBox) >= 23.9)
                    for i in starts.indices.dropFirst() { #expect(starts[i] - ends[i - 1] >= 23.9, "\(duo.pose) \(parts) \(i)") }
                    #expect((b.about != nil) == parts.about && (b.ratings != nil) == parts.ratings)
                }
                // The row: its ring inside the area, the focused cover and the next one clear of the rail
                let reach = HomeCompact.ringReach(l.covers.height)
                #expect(l.coverTop - reach - l.bottom >= (l.shape == .column ? HomeDuoLayout.ringGapClosed : HomeDuoLayout.ringGap) - 0.01)
                #expect(l.coverTop + l.covers.height + reach <= stage.height - stage.safe.bottom - 48 + 0.01)
                #expect(l.covers.height >= 245)
                let ring = HomeCompact.ring * HomeCompact.focusScale
                #expect(l.covers.start + l.covers.wide + ring <= stage.width - l.rowInset - l.fadeEnd, "the first cover is whole, beside the rail and before the fade")
                #expect(l.side >= l.fadeStart)
                #expect((l.boxes.map { $0.x + $0.width } ?? l.side + l.width) <= stage.width - stage.safe.trailing - 0.01)
            }
        }
    }

    /// Every focused cover's ring ends at the content's side; unfolded (owner, 2026-12-25) 64 under the header and 56 over the hints' glyphs.
    @Test func theOpenLibraryKeepsItsDistances() {
        for duo in Self.duos {
            for rich in [true, false] {
                let (stage, l) = home(duo, rich: rich), ring = HomeCompact.ring * HomeCompact.focusScale, grown = HomeCompact.focusScale - 1
                #expect(abs(l.covers.start - l.covers.wide * grown - ring - l.side) < 0.01, "the first cover grows to the left")
                #expect(abs(l.covers.start - l.covers.restShift - l.covers.tile * grown / 2 - ring - l.side) < 0.01)
                guard l.shape == .open else { continue }
                #expect(l.top >= DuoRailLayout.headerEnd + 64 && l.coverTop + l.covers.height + HomeCompact.ringReach(l.covers.height) <= stage.height - 156 + 0.01)
                let b = l.block(.full)
                #expect(b.stats - b.title - b.titleBox >= 23.9 && b.about! - b.pills - HomeDuoLayout.pills >= 23.9 && b.ratings! - b.about! - Double(b.aboutLines) * HomeDuoLayout.aboutLine >= 23.9)
            }
        }
    }

    /// The words, the boxes and the second cover stay out of the fold; upright the words end above it and the covers begin below.
    @Test func nothingToReadOrTouchLiesInTheFold() {
        let fold = Self.duos[2].fold!, unit = Self.duos[2].unit
        for rich in [true, false] {
            let (_, book) = home(Self.duos[2], rich: rich)
            #expect(book.side + book.width <= fold.minX / unit && book.boxes!.x >= fold.maxX / unit - 0.01)
            #expect(abs(book.covers.start + book.covers.itemStart(1) - book.boxes!.x) < 0.01)
            #expect(book.covers.start + book.covers.wide + HomeCompact.ring * HomeCompact.focusScale <= fold.minX / unit)
        }
        let (_, seated) = home(Self.duos[3])
        let across = Self.duos[3].fold!
        #expect(seated.bottom < across.minY / unit && seated.coverTop - HomeCompact.ringReach(seated.covers.height) > across.maxY / unit)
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
