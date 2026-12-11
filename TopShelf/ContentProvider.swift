import DelosShelf
import TVServices

/// The Top Shelf of DELOS on Apple TV: the games last started, one section per PC, newest first, at most
/// ``RecentGames/maxPrograms`` each (the home screen row of `TvChannelHelper` in DELOS for Android). Each game shows its 16:9
/// card (`ASPECT_RATIO_16_9`, drawn by the app when the game started) and its name; selecting it or pressing Play opens its
/// signed `art://launch` link, which starts the game without asking (the program's intent). The app writes the list into the
/// App Group container (``RecentGamesStore``); with no game started yet the static Top Shelf image shows.
final class ContentProvider: TVTopShelfContentProvider {
    // The completion handler form: TVTopShelfContent is not Sendable, so the async override cannot return it in Swift 6
    override func loadTopShelfContent(completionHandler: @escaping ((any TVTopShelfContent)?) -> Void) {
        completionHandler(Self.content())
    }

    private static func content() -> (any TVTopShelfContent)? {
        guard let store = RecentGamesStore.shared() else { return nil }
        let sections = store.load().ordered.map { channel in
            let items = channel.ordered.map { program in
                let item = TVTopShelfSectionedItem(identifier: "\(channel.hostUUID)/\(program.appID)")
                item.title = program.title
                item.imageShape = .hdtv
                if let card = program.card {
                    let url = store.cardURL(card)
                    item.setImageURL(url, for: .screenScale1x)
                    item.setImageURL(url, for: .screenScale2x)
                }
                let action = TVTopShelfAction(url: program.link)
                item.displayAction = action
                item.playAction = action
                return item
            }
            let section = TVTopShelfItemCollection(items: items)
            section.title = channel.hostName
            return section
        }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }
}
