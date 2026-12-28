import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// Which elements of a screen travel between two layouts of iPhone Duo, and which step back for them.
@Suite struct DuoTravelTests {
    private static let page = DuoCut(rect: CGRect(x: 0, y: 60, width: 660, height: 800), top: 30, bottom: 30)
    private static let half = DuoCut(rect: CGRect(x: 0, y: 60, width: 660, height: 400), top: 30, bottom: 30)

    private func at(_ x: Double, _ y: Double, _ w: Double = 100, _ h: Double = 40, in room: String = "", cut: DuoCut? = nil, look: Int = 0) -> DuoStand {
        DuoStand(rect: CGRect(x: x, y: y, width: w, height: h), look: look, room: room, cut: cut)
    }

    @Test func onlyWhatIsSeenInBothLayoutsTravels() {
        let old = ["cover": at(0, 100, in: "page", cut: Self.page), "about": at(0, 600, in: "page", cut: Self.page), "links": at(0, 2000, in: "page", cut: Self.page),
                   "facts": at(0, 800, 600, 200, in: "page", cut: Self.page), "share": at(0, 300)]
        let now = ["cover": at(0, 90, in: "page", cut: Self.half), "about": at(0, 700, in: "page", cut: Self.half), "links": at(0, 300, in: "page", cut: Self.half),
                   "facts": at(0, 500, 300, 300), "media": at(400, 500)]
        #expect(DuoWays.travelling(old, now) == ["cover", "facts"])
        #expect(DuoWays.leaving(old, now) == ["facts", "share"], "out of the page's edge into the panel; there no more")
    }

    @Test func anotherLookLeavesWhereItWasAndTheSameOneDoesNot() {
        let old = ["title": at(0, 0, look: 1), "tag": at(0, 50), "tile": at(0, 100, in: "side")]
        #expect(DuoWays.leaving(old, ["title": at(9, 0, look: 2), "tag": at(9, 50), "tile": at(0, 300, in: "other")]) == ["title"])
        #expect(DuoWays.leaving(old, ["title": at(9, 0, look: 1), "tag": at(9, 50), "tile": at(0, 300, in: "page", cut: Self.page)]) == ["tile"], "under the page's edge")
    }

    @Test func ofTwoThatCrossTheFartherOneStepsBackWhileTheyMeet() throws {
        let old = ["near": at(0, 200), "far": at(0, 100), "aside": at(300, 100)]
        let now = ["near": at(0, 150), "far": at(0, 400), "aside": at(300, 400)]
        let crossing = DuoWays.crossing(old, now)
        #expect(Array(crossing.keys) == ["far"])
        let met = try #require(crossing["far"])
        #expect(met.lowerBound > 0 && met.upperBound < 1)
        let trip = { DuoTrip(from: old["far"]!.rect, way: $0, dims: met).opacity }
        #expect(trip(0) == 1 && trip(1) == 1 && trip(met.lowerBound) == 0 && trip(met.upperBound) == 0)
        #expect(DuoWays.crossing(["a": at(0, 0), "b": at(50, 0)], ["a": at(0, 200), "b": at(50, 300)]).isEmpty, "they lie over each other at rest")
    }

    @Test func aCircleAndItsLabelStepBackTogether() {
        var circle = at(0, 100), label = at(200, 100)
        (circle.pair, label.pair) = (nil, "circle")
        var there = (circle: at(0, 400), label: at(200, 400))
        there.label.pair = "circle"
        let crossing = DuoWays.crossing(["circle": circle, "label": label, "row": at(0, 200)], ["circle": there.circle, "label": there.label, "row": at(0, 210)])
        #expect(crossing["circle"] != nil && crossing["label"] == crossing["circle"] && crossing["row"] == nil)
    }

    /// What appears waits for the travellers to pass, what leaves is gone when they come.
    @Test func whatAppearsAndLeavesKeepsClearOfTheTravellers() {
        let old = ["facts": at(0, 500)], now = ["facts": at(0, 800)], text = CGRect(x: 0, y: 650, width: 100, height: 40)
        let over = DuoWays.over(text, old, now)
        #expect(over.reached > 0.3 && over.left < 0.7)
        #expect(DuoTrip(from: nil, way: over.left, clear: over.left).opacity == 0 && DuoTrip(from: nil, way: 1, clear: 0.95).opacity == 1)
        #expect(DuoTrip(from: text, way: over.reached, clear: over.reached).oldOpacity == 0)
        #expect(DuoWays.over(CGRect(x: 300, y: 650, width: 10, height: 10), old, now) == (1, 0))
    }

    @Test func anElementStartsWhereItWasAndEndsWhereItIs() {
        let was = CGRect(x: 40, y: 200, width: 200, height: 100), now = CGRect(x: 10, y: 50, width: 100, height: 50)
        let start = DuoTrip(from: was, scale: 2, way: 0).place(now), end = DuoTrip(from: was, scale: 2, way: 1).place(now)
        #expect(start.offset == CGSize(width: 30, height: 150) && start.scale == 2 && end.offset == .zero && end.scale == 1)
        #expect(DuoTrip(from: was, way: 0).size(now.size) == was.size && DuoTrip(from: was, way: 1).size(now.size) == now.size)
        // Centred texts of two widths keep their middle
        #expect(DuoTrip(from: was, way: 0, anchor: .top).place(now).offset == CGSize(width: 80, height: 150))
        #expect(DuoTrip(from: nil, way: 0).place(now).offset == .zero)
    }

    /// A focused card draws its parts larger: their places have that in them, what is laid out in the card has not.
    @Test func aPartOfAnEnlargedCardStartsAsLargeAsItWas() {
        let was = CGRect(x: 0, y: 0, width: 210, height: 105), rest = CGRect(x: 100, y: 0, width: 105, height: 52.5)
        let trip = DuoTrip(from: was, way: 0, zoom: 1.05)
        let size = trip.size(CGSize(width: 100, height: 50))
        #expect(abs(size.width - 200) < 0.001 && abs(size.height - 100) < 0.001 && trip.place(rest).offset.width == -100)
        #expect(DuoTrip(from: was, way: 1, zoom: 1.05).size(CGSize(width: 100, height: 50)) == CGSize(width: 100, height: 50))
    }

    /// Two that both step back for a third one do not lie over each other while it is gone.
    @Test func twoThatStepBackKeepClearOfEachOther() throws {
        let old = ["rest": at(0, 200), "first": at(0, 100), "second": at(0, 0)]
        let now = ["rest": at(0, 210), "first": at(0, 300), "second": at(0, 700)]
        let crossing = DuoWays.crossing(old, now)
        let first = try #require(crossing["first"]), second = try #require(crossing["second"])
        for way in stride(from: 0.0, through: 1, by: 0.05) {
            let a = DuoWays.between(old["first"]!.rect, now["first"]!.rect, at: way), b = DuoWays.between(old["second"]!.rect, now["second"]!.rect, at: way)
            if a.intersection(b).height > 4 { #expect(first.contains(way) || second.contains(way)) }
        }
    }

    @Test func whatYieldsStepsBackHoweverShortItsWay() {
        var card = at(0, 200), there = at(0, 150)
        (card.yields, there.yields) = (true, true)
        #expect(Array(DuoWays.crossing(["card": card, "tile": at(0, 100)], ["card": there, "tile": at(0, 400)]).keys) == ["card"])
    }

    /// From the page into a list that shows what comes in, an element is drawn once more only where an edge cuts it.
    @Test func anElementThatNoEdgeCutsJustTravelsIntoAScrollView() {
        var inside = at(0, 200, in: "list", cut: Self.half), cut = at(0, 440, in: "list", cut: Self.half)
        (inside.opens, cut.opens) = (true, true)
        #expect(!DuoWays.emerges(at(0, 0), inside) && DuoWays.emerges(at(0, 0), cut))
        #expect(DuoWays.emerges(at(0, 0), at(0, 200, in: "page", cut: Self.half)), "the page's mask hides what comes from outside")
    }

    @Test func aRowThatGoesOnFadesAtItsEnd() {
        let row = DuoCut(rect: CGRect(x: 0, y: -1000, width: 400, height: 3000), trailing: 60)
        #expect(!row.cuts(CGRect(x: 200, y: 0, width: 100, height: 100)) && row.cuts(CGRect(x: 280, y: 0, width: 100, height: 100)))
        #expect(row.shows(CGRect(x: 300, y: 0, width: 100, height: 100)) && !row.shows(CGRect(x: 380, y: 0, width: 100, height: 100)))
    }

    @Test func aRowThatScrollsSidewaysMovesWithItsElements() {
        let old = DuoCut(rect: CGRect(x: 485, y: 100, width: 466, height: 200), trailing: 24)
        let now = DuoCut(rect: CGRect(x: 0, y: 140, width: 456, height: 200), trailing: 24, leading: 18)
        #expect(DuoCut.moving(old, now, at: 0) == old && DuoCut.moving(old, now, at: 1) == now)
        let half = DuoCut.moving(old, now, at: 0.5)
        #expect(half.rect == CGRect(x: 242.5, y: 120, width: 461, height: 200) && half.trailing == 24 && half.leading == 9)
    }

    @Test func aPageOpensBeforeItsElementsNeedItAndClosesWithThem() {
        #expect(DuoCut.between(Self.half, Self.page, at: 0) == Self.half && DuoCut.between(Self.half, Self.page, at: 0.3).rect == Self.page.rect)
        #expect(DuoCut.between(Self.page, Self.half, at: 0.5).rect.height == 600 && DuoCut.between(Self.page, Self.half, at: 1) == Self.half)
    }
}
