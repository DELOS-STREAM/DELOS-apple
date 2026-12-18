import CoreGraphics
import DelosData
import DelosMedia
import SwiftUI
import Testing
@testable import DelosUI

/// iPhone Duo: the layout and the stream's automatic resolution follow the window, which is the outer display folded and
/// the inner display unfolded (docs/ARCHITECTURE.md, "iPhone Duo").
@MainActor @Suite struct IPhoneDuoLayoutTests {
    static let outer = CGSize(width: 678, height: 466), inner = CGSize(width: 951, height: 669)

    @Test func theOuterDisplayIsAPhonesWindowAndTheInnerOneAnIPads() {
        #expect(!Stage(size: Self.outer).largeWindow)
        #expect(Stage(size: Self.inner).largeWindow)
        // Every iPhone's and iPad's own window on either side of the line, in landscape and portrait
        for phone in [CGSize(width: 956, height: 440), CGSize(width: 440, height: 956), CGSize(width: 667, height: 375)] {
            #expect(!Stage(size: phone).largeWindow)
        }
        for pad in [CGSize(width: 1133, height: 744), CGSize(width: 1376, height: 1032), CGSize(width: 744, height: 1133)] {
            #expect(Stage(size: pad).largeWindow)
        }
    }

    /// The outer display keeps 84 points clear beside its camera on one side only; the content area left over is too
    /// narrow for the side-by-side layouts (Settings' list and description overflowed the window), so the stage is compact.
    /// An iPhone with its safe area on both sides keeps its layout.
    @Test func theOuterDisplayBesideItsCameraIsACompactStage() {
        let camera = EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0)
        #expect(Stage(size: Self.outer).shape == .tall)
        #expect(Stage(size: Self.outer, safeArea: camera).shape == .compact)
        #expect(Stage(size: Self.outer, safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)).shape == .compact)
        let mini = Stage(size: CGSize(width: 812, height: 375), safeArea: EdgeInsets(top: 0, leading: 50, bottom: 21, trailing: 50))
        // Lower than 960 stage px: compact (owner, 2026-12-18)
        #expect(mini.shape == .compact)
        let proMax = Stage(size: CGSize(width: 956, height: 440), safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62))
        #expect(proMax.shape == .wide)
    }

    /// Automatic resolution is the HD class in the window's own shape, read when the stream starts: a stream started
    /// folded is the outer display's 13:9, one started unfolded the inner display's.
    @Test func automaticResolutionIsTheShapeOfTheDisplayTheStreamStartsOn() {
        let folded = WindowPixels.of(Self.outer, scale: 3), unfolded = WindowPixels.of(Self.inner, scale: 3)
        let settings = StreamSettings()
        #expect(settings.resolution(displayWidth: Int(folded.width), displayHeight: Int(folded.height)) == StreamResolution(width: 1280, height: 880))
        #expect(settings.resolution(displayWidth: Int(unfolded.width), displayHeight: Int(unfolded.height)) == StreamResolution(width: 1280, height: 900))
    }
}

/// Portrait is for iPhone Duo's inner display only: every other iPhone, iPad and Apple TV stay landscape.
@Suite struct OrientationRuleTests {
    @Test func onlyAPhonesLargeDisplayTurnsToPortrait() {
        #expect(OrientationRule.allowsPortrait(phone: true, width: 669, height: 951))
        #expect(OrientationRule.allowsPortrait(phone: true, width: 951, height: 669))
        #expect(!OrientationRule.allowsPortrait(phone: true, width: 466, height: 678), "the outer display")
        #expect(!OrientationRule.allowsPortrait(phone: true, width: 440, height: 956), "the largest other iPhone")
        #expect(!OrientationRule.allowsPortrait(phone: false, width: 1032, height: 1376), "an iPad")
    }
}
