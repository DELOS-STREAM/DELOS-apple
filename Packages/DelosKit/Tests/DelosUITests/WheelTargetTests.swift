#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import DelosUI

/// What the wheel finds under the pointer (``WheelScrollView``).
@MainActor @Suite struct WheelTargetTests {
    /// A list open over a page low in the window: the wheel over it scrolls it, not the page that lies at the same height from the other end.
    @Test(arguments: [0.25, 0.75]) func theWheelScrollsTheListOnTopOfThePage(height: Double) async throws {
        let size = CGSize(width: 800, height: 600), at = CGPoint(x: 400, y: size.height * height)
        let host = ScreenHost(size: size) {
            ZStack {
                ScrollView(.vertical) { Color.blue.frame(height: 3000) }
                ScrollView(.vertical) { Color.red.frame(height: 900) }
                    .frame(width: 300, height: 160)
                    .position(at)
            }
        }
        #expect(await host.until { host.page?.documentView?.frame.height == 3000 })
        let point = host.content.convert(at, to: nil)
        let found = try #require(WheelScrollView.target(at: point, in: host.content, sideways: false))
        #expect(found.scroll.documentView?.frame.height == 900)
    }
}
#endif
