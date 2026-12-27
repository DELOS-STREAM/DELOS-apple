import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// Where the welcome film and its end stand on iPhone Duo.
@MainActor @Suite struct WelcomeLayoutTests {
    private static let tent = DuoWindow(size: CGSize(width: 678, height: 466), safe: EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0))
    private static let inner = Array(DuoTests.all.dropFirst())

    private func places(_ duo: Duo, settled: Double) -> WelcomePlaces {
        WelcomePlaces(halves: duo.welcome, room: duo.main, film: duo.filmCenter, settled: settled, ring: 240 * duo.unit, beginGap: 40 * duo.unit, skipGap: 28 * duo.unit,
                      margin: 48 * duo.unit)
    }

    /// The parts as large as they get: the heading and the hint in two lines, the way out offered.
    private func sizes(_ duo: Duo) -> [WelcomePart: CGSize] {
        let k = duo.unit, stacked = duo.welcome?.stacked == true
        let poses = (stacked ? 55 : 110) + 28 + DuoPoseGrid.height(beside: stacked)
        return [.brand: CGSize(width: 700 * k, height: 560 * k), .poses: CGSize(width: WelcomePoses.width(stacked: stacked) * k, height: poses * k),
                .begin: CGSize(width: 660 * k, height: (76 + 36 + (stacked ? 46 : 100)) * k), .skip: CGSize(width: 400 * k, height: 76 * k)]
    }

    @Test func theFilmStartsInTheMiddleOfTheWholeDisplay() throws {
        for window in DuoTests.all + [Self.tent] {
            let duo = Duo(window), middle = CGPoint(x: duo.window.midX, y: duo.window.midY)
            #expect(duo.filmCenter == middle, "\(duo.pose)")
            let brand = try #require(places(duo, settled: 0).frames(sizes(duo))[.brand])
            #expect(abs(brand.midX - middle.x) < 0.01 && abs(brand.minY + 120 * duo.unit - middle.y) < 0.01, "\(duo.pose)")
        }
        // The closed picture still stands on the open display
        let held = Duo(DuoTests.held(DuoTests.all[1]))
        #expect(held.welcome == nil && held.filmCenter.x == held.main.midX)
    }

    @Test func theEndUsesBothHalvesAndLeavesTheFoldEmpty() throws {
        for window in Self.inner {
            let duo = Duo(window), fold = try #require(window.fold?.rect), frames = places(duo, settled: 1).frames(sizes(duo))
            let brand = try #require(frames[.brand]), panel = [WelcomePart.poses, .begin, .skip].compactMap { frames[$0] }
            #expect(panel.count == 3)
            for part in panel + [brand] { #expect(duo.window.contains(part) && !part.intersects(fold), "\(duo.pose) \(part)") }
            let across = fold.width > fold.height
            #expect(across ? brand.maxY < fold.minY : brand.maxX < fold.minX, "\(duo.pose)")
            for part in panel { #expect(across ? part.minY > fold.maxY : part.minX > fold.maxX, "\(duo.pose)") }
        }
        #expect(Duo(DuoTests.closed).welcome == nil && Duo(Self.tent).welcome == nil)
    }

    /// Bending the open device, or the upright one, changes nothing of the welcome.
    @Test func bendingMovesNothing() {
        let duos = Self.inner.map { Duo($0) }
        #expect(duos.map(\.pose) == [.open, .book, .clamshell, .tall])
        #expect(duos[0].welcome == duos[1].welcome && duos[2].welcome == duos[3].welcome)
    }

    /// The order of the one column every other device has.
    @Test func withoutHalvesItIsOneCentredColumn() throws {
        let room = CGRect(x: 0, y: 0, width: 900, height: 600)
        let frames = WelcomePlaces(room: room, ring: 100, beginGap: 40, skipGap: 28, margin: 48)
            .frames([.brand: CGSize(width: 300, height: 200), .begin: CGSize(width: 200, height: 30), .skip: CGSize(width: 100, height: 40)])
        let top = 131.0 // (600 - 338) / 2
        let brand = CGRect(x: 300, y: top, width: 300, height: 200), begin = CGRect(x: 350, y: top + 240, width: 200, height: 30)
        let skip = CGRect(x: 400, y: top + 298, width: 100, height: 40)
        #expect(frames == [.brand: brand, .begin: begin, .skip: skip])
    }

    /// A card's name and caption are one line in every language, in both arrangements.
    @Test func theWordsOfThePosesFitTheirCards() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Sources/DelosUI/Resources/Localizable.xcstrings"))
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]), strings = try #require(catalog["strings"] as? [String: Any])
        _ = DelosFonts.register()
        for pose in ["closed", "open", "book", "half"] {
            for (key, size, weight) in [("duo_pose_\(pose)", DuoPoseCard.nameSize, 700.0), ("duo_pose_\(pose)_note", DuoPoseCard.captionSize, 400)] {
                let texts = try #require((strings[key] as? [String: Any])?["localizations"] as? [String: [String: [String: String]]])
                #expect(texts.count == 10)
                for (language, text) in texts {
                    let value = try #require(text["stringUnit"]?["value"]), width = LabelWrap.figtreeWidth(value, size: size, weight: weight)
                    for beside in [false, true] {
                        let room = DuoPoseCard.textRoom(DuoPoseGrid.cardWidth(WelcomePoses.width(stacked: beside)), beside: beside)
                        #expect(width <= room, "\(language) \(value) \(width) of \(room)")
                    }
                }
            }
        }
    }
}
