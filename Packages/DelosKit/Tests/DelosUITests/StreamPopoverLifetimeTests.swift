import Testing
@testable import DelosUI

@MainActor struct StreamPopoverLifetimeTests {
    @Test func closingPreservesTheOutgoingContentIdentity() {
        let menu = StreamMenuState()
        menu.open(.more, focusing: StreamMenuState.backID)
        let session = menu.session
        menu.close()
        #expect(!menu.isOpen)
        #expect(menu.shownPage == .more)
        #expect(menu.session == session)
        menu.open(.more, focusing: StreamMenuState.backID)
        #expect(menu.session == session + 1)
    }
}
