import Testing
@testable import DelosUI

/// The Mac stream's pixels: the panel's own density, never a denser HiDPI backing store (``PanelScale``).
@Suite struct PanelScaleTests {
    @Test func aScaledModeOnA4KTVDrawsThePanelsPixelsNotTheBackingStore() {
        // "Looks like 3200 × 1800" on a 3840-wide panel: a 2x backing store of 6400 px, the panel 1.2 px a point
        #expect(PanelScale.capped(backing: 2, nativePixelWidth: 3840, pointWidth: 3200) == 1.2)
    }

    @Test func aRetinaPanelInItsNative2xModeStaysSharp() {
        // A MacBook Pro 14" at 1512 points on its 3024-px panel, and a panel denser than the backing store: nothing changes
        #expect(PanelScale.capped(backing: 2, nativePixelWidth: 3024, pointWidth: 1512) == 2)
        #expect(PanelScale.capped(backing: 2, nativePixelWidth: 3456, pointWidth: 1512) == 2)
    }

    @Test func neverBelowOnePixelAPointAndUnknownPanelsKeepTheBackingScale() {
        #expect(PanelScale.capped(backing: 2, nativePixelWidth: 1920, pointWidth: 2560) == 1)
        #expect(PanelScale.capped(backing: 2, nativePixelWidth: nil, pointWidth: 1512) == 2)
        #expect(PanelScale.capped(backing: 1, nativePixelWidth: 3840, pointWidth: 1920) == 1)
    }
}
