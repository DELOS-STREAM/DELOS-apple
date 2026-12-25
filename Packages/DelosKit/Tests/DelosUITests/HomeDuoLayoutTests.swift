import DelosData
import DelosHost
import SwiftUI
import Testing
@testable import DelosUI

/// Home on iPhone Duo (``HomeDuoLayout``, ``HomeDuoPanelLayout``): in every pose the parts follow each other inside their area, clear of the
/// bars, the rail and the fold.
@MainActor @Suite struct HomeDuoLayoutTests {
    private static let parts = [HomeDuoParts.full, HomeDuoParts(about: true), HomeDuoParts(ratings: true), HomeDuoParts(), HomeDuoParts(about: true, badges: false)]
    private static let duos = DuoTests.all.map { Duo($0) }

    private func home(_ duo: Duo, rich: Bool = true) -> (stage: Stage, layout: HomeDuoLayout) {
        let stage = duo.stage(in: duo.main)
        return (stage, HomeDuoLayout(stage: stage, duo: duo, rich: rich)!)
    }

    @Test func closedAndOpenAreOnePicture() {
        for rich in [true, false] {
            let layouts = Self.duos.prefix(3).map { home($0, rich: rich).layout }
            #expect(layouts[0] == layouts[1] && layouts[1] == layouts[2])
            #expect(layouts[0].shape == .column)
        }
        #expect(HomeDuoLayout(stage: Stage(size: CGSize(width: 393, height: 852)), duo: nil, rich: true) == nil)
        #expect(HomeDuoLayout(stage: Stage(size: CGSize(width: 678, height: 466)), duo: Duo(DuoWindow(size: CGSize(width: 678, height: 466))), rich: true) == nil, "the tent")
    }

    @Test func thePartsFollowEachOtherWithTheirGaps() {
        for duo in Self.duos {
            for rich in [true, false] {
                let (stage, l) = home(duo, rich: rich)
                for parts in Self.parts where rich || !parts.ratings {
                    for extras in [HomeDuoLayout.extras, HomeDuoLayout.extrasMost] {
                        let b = l.block(parts, extras: extras)
                        #expect(b.title >= l.top - 0.01 && b.end <= l.bottom + 0.01, "\(duo.pose) \(parts)")
                        guard l.shape != .clamshell else { continue }
                        // The name never gets less than a line of large letters and a logo's air
                        #expect(b.titleBox >= 88, "\(duo.pose) \(parts) \(b.titleBox)")
                        var starts = [b.stats]
                        var ends = [b.stats + StatLines.row]
                        if l.shape == .column, parts.badges { starts.append(b.pills); ends.append(b.pills + HomeDuoLayout.pills) }
                        if let y = b.about { starts.append(y); ends.append(y + HomeDuoLayout.about) }
                        if let y = b.ratings { starts.append(y); ends.append(y + (l.shape == .column ? HomeDuoLayout.ringColumn : HomeDuoLayout.ringTall)) }
                        if let y = b.extras { starts.append(y); ends.append(y + extras) }
                        #expect(b.stats - (b.title + b.titleBox) >= 17.9)
                        for i in starts.indices.dropFirst() { #expect(starts[i] - ends[i - 1] >= 17.9, "\(duo.pose) \(parts) \(i)") }
                        #expect((b.about != nil) == parts.about && (b.ratings != nil) == parts.ratings)
                    }
                }
                // The row: its ring inside the area, the focused cover and the next one clear of the rail
                let reach = HomeCompact.ringReach(l.coverHeight)
                #expect(l.coverTop - reach - l.bottom >= HomeDuoLayout.ringGap - 0.01)
                #expect(l.coverTop + l.coverHeight + reach <= stage.height - stage.safe.bottom - 48 + 0.01)
                #expect(l.coverHeight >= (l.shape == .clamshell ? 330 : 400))
                #expect(l.rowStart + l.wide + HomeCompact.ring < stage.width - l.rowInset - l.fadeEnd)
                // The next cover shows before the fade, and the focused one's ring is out of the other
                #expect(l.rowStart + l.wide + l.covers.gap + 30 < stage.width - l.rowInset - l.fadeEnd)
                #expect(l.rowStart - l.covers.tile * (CoverGeometry.focusScale - 1) / 2 - HomeCompact.ring * CoverGeometry.focusScale >= l.fadeStart)
                #expect(l.side + l.width <= stage.width - stage.safe.trailing - 0.01)
            }
        }
    }

    /// The first cover grows to the left only: with its ring it stays out of the fold, which reaches into the main area.
    @Test func theFirstCoversRingStaysOutOfTheFold() {
        let duo = Self.duos[2]
        let l = home(duo).layout
        let edge = l.rowStart - l.wide * (CoverGeometry.focusScale - 1) - HomeCompact.ring * CoverGeometry.focusScale
        #expect(duo.main.minX + edge * duo.unit >= duo.fold!.maxX - 1)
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

    @Test func thePicturesFillThePanelsWidthAndTheirPlace() {
        for gallery in [HomeDuoGallery.hero, .pair, .mosaic, .heroAndRow] {
            let frames = gallery.frames(725)
            #expect(abs((frames.map(\.maxX).max() ?? 0) - 725) < 0.01)
            #expect(frames.allSatisfy { abs($0.width * 9 / 16 - $0.height) < 0.01 })
            for (i, a) in frames.enumerated() { #expect(frames[(i + 1)...].allSatisfy { !$0.insetBy(dx: -19, dy: -19).intersects(a) }) }
        }
        let mosaic = HomeDuoGallery.mosaic.frames(725)
        #expect(abs(mosaic[0].maxY - mosaic[2].maxY) < 0.01)
        for gallery in [HomeDuoGallery.strip, .hero, .pair, .mosaic, .heroAndRow] {
            let frames = gallery.frames(725, taller: 60)
            #expect(abs((frames.map { Double($0.maxY) }.max() ?? 0) - gallery.height(725) - 60) < 0.01)
            for (i, a) in frames.enumerated() { #expect(frames[(i + 1)...].allSatisfy { !$0.insetBy(dx: -19, dy: -19).intersects(a) }) }
        }
        #expect(HomeDuoGallery.of(count: 9, width: 725, room: 300) == .mosaic)
        #expect(HomeDuoGallery.of(count: 0, width: 725, room: 900) == .none)
    }

    @Test func thePanelIsFullWhateverTheGameHas() {
        for pictures in [0, 1, 2, 3, 11] {
            for facts in 0...3 {
                for cards in [true, false] {
                    for story in [0, 2, 5, 30] {
                        let l = HomeDuoPanelLayout(width: 725, height: 1063, pictures: pictures, factRows: facts, facts: { 48 + Double($0) * 91 + Double($0 - 1) * 14 },
                                                   hasCards: cards, storyLines: story)
                        // Without pictures the game's art stands there
                        let art = pictures == 0 ? HomeDuoGallery.strip.height(725) : l.gallery.height(725)
                        let parts = [art + l.taller, l.rows > 0 ? 48 + Double(l.rows) * 91 + Double(l.rows - 1) * 14 : 0, l.cards, l.story].filter { $0 > 0 }
                        let used = parts.reduce(0, +) + Double(parts.count - 1) * HomeDuoPanelLayout.gap
                        #expect(used <= 1063.01, "\(pictures) \(facts) \(cards) \(story): \(used)")
                        #expect(used >= 1063 - 0.01, "\(pictures) \(facts) \(story): \(used)")
                        #expect((l.gallery == .none) == (pictures == 0))
                    }
                }
            }
        }
    }

    /// A library that leaves after another one wrote its game does not empty the panel.
    @Test func aLibraryClearsOnlyItsOwnGame() {
        let link = HomeDuoLink(), old = FocusModel(), new = FocusModel()
        link.show(.init(hostID: "pc", app: HostApp(id: 1, title: "A")), from: old)
        link.show(.init(hostID: "pc", app: HostApp(id: 2, title: "B")), from: new)
        link.leave(old)
        #expect(link.game?.app.id == 2)
        link.leave(new)
        #expect(link.game == nil)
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
