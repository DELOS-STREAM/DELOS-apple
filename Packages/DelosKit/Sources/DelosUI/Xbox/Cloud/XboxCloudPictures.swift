#if DELOS_XBOX_CLOUD
import DelosData
import DelosXbox
import Observation
import SwiftUI

/// The decoded pictures of the cloud's games (`XboxCloudPictures.kt`). A picture that is here shows in the very frame it is asked for.
@MainActor enum XboxCloudPictures {
    /// `pixels`: what was asked for; a picture asked for larger is decoded again.
    private final class Decoded {
        let image: CGImage, pixels: Int
        init(_ image: CGImage, _ pixels: Int) { (self.image, self.pixels) = (image, pixels) }
    }

    private static func cache(_ megabytes: Int) -> NSCache<NSString, Decoded> {
        let cache = NSCache<NSString, Decoded>()
        cache.totalCostLimit = megabytes * 1024 * 1024
        return cache
    }
    private static let covers = cache(96)
    /// The backgrounds and the wide cards: a few of them would take the covers' whole room.
    private static let wide = cache(48)

    private static func memory(_ kind: CloudPicture) -> NSCache<NSString, Decoded> { kind == .cover ? covers : wide }

    private static func key(_ address: String, _ kind: CloudPicture) -> NSString { "\(kind.rawValue) \(address)" as NSString }

    /// What is decoded of the picture at `address`, maybe smaller than it is wanted: the first frame has that.
    static func cached(_ address: String, _ kind: CloudPicture) -> CGImage? { memory(kind).object(forKey: key(address, kind))?.image }

    /// The picture at `address`, its longer side no longer than `pixels`; nil when it cannot be had.
    static func load(_ library: any XboxLibrary, _ address: String, _ kind: CloudPicture, pixels: Int) async -> CGImage? {
        if let known = memory(kind).object(forKey: key(address, kind)), known.pixels >= pixels { return known.image }
        var file = library.kept(address, kind)
        if file == nil {
            // A cover that only passes by is not asked for
            guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return nil }
            file = await library.picture(address, kind)
        }
        guard let file, !Task.isCancelled else { return nil }
        guard let image = await Task.detached(priority: .userInitiated, operation: { () async -> CGImage? in
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
            return await HomeArt.decode(data, maxPixels: pixels)
        }).value else { return nil }
        memory(kind).setObject(Decoded(image, pixels), forKey: key(address, kind), cost: image.bytesPerRow * image.height)
        return image
    }

    /// What the memory holds goes with the files.
    static func forget() { [covers, wide].forEach { $0.removeAllObjects() } }
}

/// The full records asked for while the app runs; one that could not be had is asked for again the next time.
@MainActor @Observable final class XboxCloudRecords {
    static let shared = XboxCloudRecords()
    private var known: [String: CloudDetails] = [:]
    @ObservationIgnored private var order: [String] = []
    private static let most = 400

    subscript(id: String) -> CloudDetails? { known[id] }

    @discardableResult func load(_ library: any XboxLibrary, _ id: String) async -> CloudDetails? {
        if let known = known[id] { return known }
        guard let record = await library.details(id) else { return nil }
        if known.updateValue(record, forKey: id) == nil { order.append(id) }
        if order.count > Self.most { known[order.removeFirst()] = nil }
        return record
    }
}

/// A picture of a game filling its frame, faded in over what stands in for it until it is there, and where there is none.
struct CloudPictureView<Standin: View>: View {
    let library: any XboxLibrary
    let address: String?
    let kind: CloudPicture
    /// The size it is drawn at, points.
    let size: CGSize
    var onImage: (CGImage) -> Void = { _ in }
    @ViewBuilder let standin: () -> Standin
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        // What is decoded is there in the first frame
        let shown = image ?? address.flatMap { XboxCloudPictures.cached($0, kind) }
        ZStack {
            if let shown {
                SmallPicture(shown, box: size).scaledToFill().frame(width: size.width, height: size.height).transition(.opacity)
            } else {
                standin().transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(Motion.fastOutSlowIn(400), value: shown == nil)
        .task(id: address) {
            image = nil
            guard let address else { return }
            let pixels = Int((max(size.width, size.height) * CGFloat(CloudCover.scale) * displayScale).rounded(.up))
            guard let loaded = await XboxCloudPictures.load(library, address, kind, pixels: pixels), !Task.isCancelled else { return }
            image = loaded
            onImage(loaded)
        }
    }
}

extension GameArt {
    /// A cloud game's key among the colours of covers and backgrounds (``HomeArt``).
    static func cloudKey(_ id: String) -> String { "xbox/\(id)" }

    /// The hue of the placeholder art of the game `id`: always the same one.
    static func cloudHue(_ id: String) -> Double { Double(((Int(javaHash(id)) % 360) + 360) % 360) }
}

/// "42 min", "3.5 h".
func cloudPlayedText(_ time: CloudPlayTime) -> String {
    let parts = PlaytimeTexts.parts(PlaytimeAmount(seconds: Double(time.millis) / 1000), short: true, locale: .current)
    return "\(parts.number) \(parts.unit)"
}

/// When a game was played last, in the words of the library: today, 3 days ago, a date.
func cloudDayText(_ at: Int64) -> String {
    PlaytimeTexts.last(LastStreamed(Date(timeIntervalSince1970: Double(at) / 1000)), locale: .current)
}
#endif
