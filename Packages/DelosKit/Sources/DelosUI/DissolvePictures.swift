import Accelerate
import CoreGraphics
import Foundation
import QuartzCore

/// The blurs a dissolving picture is kept in: the edge's σ grows pixel by pixel (``EdgeDissolve``), each of these stands for a narrow band of it.
enum DissolveLevels {
    /// From where the shader blurs at all, pixels (EdgeDissolve.metal).
    static let first = 0.25
    /// Each band ends at this many times the σ it begins with: a wider one would show its seam on a sharp edge.
    static let ratio = 1.25

    /// One blur, pixels: it stands for σ from [from] to [to].
    struct Level: Equatable, Sendable {
        let from: Double
        let to: Double
        var sigma: Double { (from + to) / 2 }
        /// How many times smaller than the screen its picture is. Scaled up linearly it stays within a hundredth of the whole-size one.
        var factor: Int { sigma < 4 ? 1 : sigma < 8 ? 2 : sigma < 16 ? 4 : 8 }
    }

    /// The bands up to a σ of [most] pixels.
    static func upTo(_ most: Double) -> [Level] {
        var levels: [Level] = [], from = first
        while from < most {
            // The weakest blurs change a picture little: their bands may be wider
            let to = max(from * ratio, from + 0.3)
            levels.append(Level(from: from, to: to))
            from = to
        }
        return levels
    }
}

/// Premultiplied pixels, four floats each, blue first, as sums of shifted copies need them.
private struct FloatPicture {
    let width: Int
    let height: Int
    var values: [Float]

    init(width: Int, height: Int) { (self.width, self.height, values) = (width, height, [Float](repeating: 0, count: width * height * 4)) }

    /// Blurred by a Gaussian of [sigma] pixels both ways. Nothing wraps round: the room round the picture is wider than the kernel.
    func blurred(_ sigma: Double) -> FloatPicture {
        pass(sigma, step: 4).pass(sigma, step: width * 4)
    }

    private func pass(_ sigma: Double, step: Int) -> FloatPicture {
        let reach = Int((EdgeDissolve.reach * sigma).rounded(.up))
        var weights = (0...reach).map { exp(-0.5 * Double($0 * $0) / (sigma * sigma)) }
        let total = weights[0] + 2 * weights.dropFirst().reduce(0, +)
        weights = weights.map { $0 / total }
        var out = FloatPicture(width: width, height: height)
        let count = values.count
        values.withUnsafeBufferPointer { from in
            out.values.withUnsafeMutableBufferPointer { to in
                guard let from = from.baseAddress, let to = to.baseAddress else { return }
                var middle = Float(weights[0])
                vDSP_vsmul(from, 1, &middle, to, 1, vDSP_Length(count))
                for tap in 1...max(reach, 1) where tap <= reach && tap * step < count {
                    var weight = Float(weights[tap])
                    let shift = tap * step, length = vDSP_Length(count - shift)
                    vDSP_vsma(from + shift, 1, &weight, to, 1, to, 1, length)
                    vDSP_vsma(from, 1, &weight, to + shift, 1, to + shift, 1, length)
                }
            }
        }
        return out
    }

    /// Half the size, each pixel the mean of four.
    func halved() -> FloatPicture {
        var out = FloatPicture(width: width / 2, height: height / 2)
        let (w, outWidth) = (width * 4, width / 2 * 4)
        values.withUnsafeBufferPointer { from in
            out.values.withUnsafeMutableBufferPointer { to in
                guard let from = from.baseAddress, let to = to.baseAddress else { return }
                var quarter = Float(0.25), sums = [Float](repeating: 0, count: w)
                for y in 0..<height / 2 {
                    let row = from + y * 2 * w
                    vDSP_vadd(row, 1, row + w, 1, &sums, 1, vDSP_Length(w))
                    for channel in 0..<4 {
                        sums.withUnsafeBufferPointer { sums in
                            guard let sums = sums.baseAddress else { return }
                            vDSP_vadd(sums + channel, 8, sums + channel + 4, 8, to + y * outWidth + channel, 4, vDSP_Length(width / 2))
                        }
                    }
                }
                vDSP_vsmul(to, 1, &quarter, to, 1, vDSP_Length(outWidth * (height / 2)))
            }
        }
        return out
    }

    /// Without [cut] pixels all round.
    func image(cut: Int) -> CGImage? {
        let (w, h) = (width - 2 * cut, height - 2 * cut)
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4), row = [Float](repeating: 0, count: w * 4), low = Float(0), high = Float(255)
        values.withUnsafeBufferPointer { from in
            bytes.withUnsafeMutableBufferPointer { to in
                guard let from = from.baseAddress, let to = to.baseAddress else { return }
                for y in 0..<h {
                    vDSP_vclip(from + ((y + cut) * width + cut) * 4, 1, &low, &high, &row, 1, vDSP_Length(w * 4))
                    vDSP_vfixru8(row, 1, to + y * w * 4, 1, vDSP_Length(w * 4))
                }
            }
        }
        return DissolvePicture.image(Data(bytes), width: w, height: h)
    }
}

/// One of a dissolving picture's bitmaps, and how far it reaches beyond the picture's top leading corner, in screen pixels.
struct DissolvePicture: @unchecked Sendable {
    let image: CGImage
    /// Its size on the screen, pixels.
    let size: CGSize
    let margin: Double

    private static let order = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func image(_ data: Data, width: Int, height: Int) -> CGImage? {
        CGDataProvider(data: data as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGBitmapInfo(rawValue: order), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// [picture] in those of [levels] at [places], by place. Call off the main thread.
    @concurrent static func blurred(_ picture: CGImage, levels: [DissolveLevels.Level], places: Set<Int>) async -> [Int: DissolvePicture] {
        guard let last = levels.last else { return [:] }
        // Room for the widest kernel, whole in every smaller size
        func whole(_ value: Double) -> Int { Int((value / 8).rounded(.up)) * 8 }
        let margin = whole(EdgeDissolve.reach * last.sigma + 1)
        let width = whole(Double(picture.width)) + 2 * margin, height = whole(Double(picture.height)) + 2 * margin
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: order)?
                .draw(picture, in: CGRect(x: margin, y: height - margin - picture.height, width: picture.width, height: picture.height))
        }
        var base = FloatPicture(width: width, height: height)
        vDSP_vfltu8(bytes, 1, &base.values, 1, vDSP_Length(bytes.count))
        // What [base] is blurred by already, and how much smaller than the screen it is
        var done = 0.0, factor = 1
        var pictures: [Int: DissolvePicture] = [:]
        for (place, level) in levels.enumerated() where places.contains(place) {
            guard !Task.isCancelled else { return [:] }
            while factor < level.factor {
                // Enough blur that the smaller size loses nothing, then the mean of four, a little blur of its own
                let before = Double(factor) * 2
                if before > done { base = base.blurred((before * before - done * done).squareRoot() / Double(factor)) }
                base = base.halved()
                done = (max(before, done) * max(before, done) + Double(factor * factor) / 4).squareRoot()
                factor *= 2
            }
            let more = (level.sigma * level.sigma - done * done).squareRoot() / Double(factor)
            // Each keeps the room its own blur needs
            let room = min(Int((EdgeDissolve.reach * level.sigma / Double(factor)).rounded(.up)) + 1, margin / factor)
            guard let image = base.blurred(more).image(cut: margin / factor - room) else { return [:] }
            pictures[place] = DissolvePicture(image: image, size: CGSize(width: image.width * factor, height: image.height * factor), margin: Double(room * factor))
        }
        return pictures
    }

    /// [over] on [picture].
    nonisolated static func composed(_ picture: CGImage, _ over: CGImage?) -> CGImage {
        guard let over, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return picture }
        let whole = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        for image in [picture, over] { context.draw(image, in: whole) }
        return context.makeImage() ?? picture
    }

    /// The picture as it is.
    init(sharp image: CGImage) { self.init(image: image, size: CGSize(width: image.width, height: image.height), margin: 0) }

    init(image: CGImage, size: CGSize, margin: Double) { (self.image, self.size, self.margin) = (image, size, margin) }
}

/// What a cover looks like, as a picture and as its blurs (``DissolveLevels``), for the strips at the row's ends (``DissolveSlices``).
@MainActor final class DissolvePictures {
    let sharp: DissolvePicture
    /// What lies on the cover's art, clear elsewhere; nil: nothing does. In the blurs it is part of the picture.
    let over: CGImage?
    private(set) var levels: [DissolveLevels.Level] = []
    /// By the place in ``levels``, once they are made.
    private(set) var blurred: [Int: DissolvePicture] = [:]
    /// What draws them, told when there are more.
    var changed: () -> Void = {}
    private var making: Task<Void, Never>?
    private var wanted: Set<Int> = []
    /// The cover is near an end of the row: its blurs stay.
    fileprivate(set) var near = false
    /// What ``blurred`` takes, bytes.
    fileprivate(set) var bytes = 0

    init(_ image: CGImage, over: CGImage? = nil) { (sharp, self.over) = (DissolvePicture(sharp: image), over) }

    /// The small pictures of the strong blurs, which every cover keeps, and the large ones of the weak blurs, which only those near an end have.
    private func places(fine: Bool) -> Set<Int> { Set(levels.indices.filter { fine || levels[$0].factor > 1 }) }

    /// Makes the blurs up to σ [most] pixels that are not there or on their way, the weak ones only if [fine]. Returns whether any begins.
    func make(fine: Bool, upTo most: Double) -> Bool {
        let now = DissolveLevels.upTo(most)
        if now != levels {
            drop()
            levels = now
        }
        wanted.formUnion(places(fine: fine))
        return work()
    }

    private func work() -> Bool {
        let missing = wanted.subtracting(blurred.keys)
        guard making == nil, !missing.isEmpty else { return false }
        let picture = sharp.image, over = over, levels = levels
        making = Task { [weak self] in
            let made = await Task.detached(priority: .utility) { await DissolvePicture.blurred(DissolvePicture.composed(picture, over), levels: levels, places: missing) }.value
            guard let self, !Task.isCancelled else { return }
            making = nil
            // One that cannot be made is not asked for again
            wanted.subtract(missing)
            blurred.merge(made) { $1 }
            bytes += made.values.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
            DissolveStudio.shared.used(self)
            changed()
            _ = work()
        }
        return true
    }

    /// The blurs on their way are there.
    func finish() async { while let making { await making.value } }

    /// What stands for the blur at [place]: itself, or the one nearest to it, or the picture as it is.
    func picture(_ place: Int) -> DissolvePicture {
        if let there = blurred[place] { return there }
        guard let near = blurred.keys.min(by: { abs($0 - place) < abs($1 - place) }), abs(near - place) <= place + 1 else { return sharp }
        return blurred[near] ?? sharp
    }

    fileprivate func drop(fineOnly: Bool = false) {
        making?.cancel()
        (making, wanted) = (nil, [])
        blurred = fineOnly ? blurred.filter { levels[$0.key].factor > 1 } : [:]
        bytes = blurred.values.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
    }
}

/// Takes the covers' pictures one by one while the player rests, and keeps their blurs.
@MainActor final class DissolveStudio {
    static let shared = DissolveStudio()
    /// The blurs of all covers together, bytes.
    static let limit = 128 * 1024 * 1024
    /// How long the player has to rest: the glide of his last step has ended.
    static let rest = Duration.milliseconds(1000)
    /// Between two covers, ms: several frames in which the display has the main thread for itself.
    static let step = 48

    private struct Request {
        /// When its player did something last; nil: nobody plays (a preview).
        let rest: PlayerRest?
        /// How many covers it is from those in view; nil while the row moves: no frame of a scroll has time for it.
        let away: () -> Int?
        let take: () async -> Void
    }

    private var requests: [ObjectIdentifier: Request] = [:]
    private var worker: Task<Void, Never>?
    /// The covers with blurs, the one that came near an end last at the end.
    private var recent: [DissolvePictures] = []
    private var warning: MemoryWarning?

    init(center: NotificationCenter = .default) {
        warning = MemoryWarning(center) { [weak self] in
            self?.recent.forEach { $0.drop() }
            self?.recent = []
        }
    }

    /// Has [owner]'s picture taken when it is the nearest's turn; a second request replaces the first.
    func request(_ owner: AnyObject, rest: PlayerRest?, away: @escaping () -> Int?, take: @escaping () async -> Void) {
        requests[ObjectIdentifier(owner)] = Request(rest: rest, away: away, take: take)
        guard worker == nil else { return }
        worker = Task {
            while !requests.isEmpty {
                guard let next = requests.compactMap({ key, value in value.away().map { (key: key, value: value, away: $0) } }).min(by: { $0.away < $1.away }) else {
                    try? await Task.sleep(for: RowSpots.stand)
                    continue
                }
                if let left = next.value.rest?.left(of: Self.rest) {
                    try? await Task.sleep(for: left)
                    continue
                }
                requests[next.key] = nil
                await next.value.take()
                try? await Task.sleep(for: .milliseconds(Self.step))
            }
            worker = nil
        }
    }

    func withdraw(_ owner: AnyObject) { requests[ObjectIdentifier(owner)] = nil }

    /// All requested pictures are taken.
    func finish() async { while let worker { await worker.value } }

    /// [pictures] are in use. When all blurs together are too many, the weak ones of the covers away from the ends go first, those unused for
    /// longest before the others, then the strong ones.
    func used(_ pictures: DissolvePictures) {
        recent.removeAll { $0 === pictures }
        recent.append(pictures)
        var bytes = recent.reduce(0) { $0 + $1.bytes }
        for fineOnly in [true, false] {
            for old in recent where bytes > Self.limit && !old.near {
                bytes -= old.bytes
                old.drop(fineOnly: fineOnly)
                bytes += old.bytes
            }
        }
        recent.removeAll { $0.bytes == 0 && $0 !== pictures }
    }

    /// [pictures] are of a look that is gone.
    func forget(_ pictures: DissolvePictures) {
        recent.removeAll { $0 === pictures }
        pictures.drop()
    }
}

/// A cover's pictures (``DissolvePictures``) for the look they were taken of.
@MainActor @Observable final class TakenPictures {
    private var taken: (look: AnyHashable, pictures: DissolvePictures)?
    /// What was shown last, to fade from.
    @ObservationIgnored var last: DissolvePictures?
    /// The look whose picture is asked for; nil: none is.
    @ObservationIgnored var wanted: AnyHashable?
    /// The pictures of [look]; nil: it has none yet.
    func pictures(_ look: AnyHashable?) -> DissolvePictures? { taken.flatMap { $0.look == look ? $0.pictures : nil } }

    func take(_ look: AnyHashable, _ image: CGImage?, over: CGImage? = nil) {
        if let old = taken?.pictures { DissolveStudio.shared.forget(old) }
        taken = image.map { (look, DissolvePictures($0, over: over)) }
    }

    /// The cover is gone: so are its pictures, which the studio would keep otherwise (through a stream, beside the decoder).
    func forget() {
        if let old = taken?.pictures { DissolveStudio.shared.forget(old) }
        (taken, last, wanted) = (nil, nil, nil)
    }

    /// Makes the strong blurs of what is there, and returns once they are made.
    func make(upTo most: Double) async {
        _ = taken?.pictures.make(fine: false, upTo: most)
        await taken?.pictures.finish()
    }

    /// The cover is near an end of the row, where it needs all its blurs, or not. Returns whether some are made now.
    func show(near: Bool, upTo most: Double) -> Bool {
        guard let pictures = taken?.pictures else { return false }
        pictures.near = near
        return near && pictures.make(fine: true, upTo: most)
    }
}

/// A cover as its picture, drawn by Core Animation alone. In the faded strips of its row it is bands that stand still in the viewport, each showing the
/// cover's picture in one blur (``DissolvePictures``), and between them the picture as it is. A frame of a scroll moves the pictures; nothing is
/// drawn, and no band is a pass of its own (each is clipped to a rectangle).
///
/// As a layer effect every frame was two passes of the blur for every cover in a strip, which the app's own GPU work had to finish within the
/// frame: with the strongest blur an iPhone 14 Pro Max missed 120 ms of every second of a scroll (DELOS-apple#88).
@MainActor final class DissolveSlices {
    let layer = CALayer()
    private var bands: [Band] = []
    var pictures: DissolvePictures? {
        didSet {
            oldValue?.changed = {}
            pictures?.changed = { [weak self] in self?.again() }
        }
    }
    private var last: Place?
    /// The frame of art that plays, shown instead of the sharp picture, and in the strips where the row rests.
    private var art: ArtPainter.Painted?
    /// The picture of the whole cover, dissolved, where the row rests: it stands for all the bands.
    private let whole = CALayer()
    /// What lies on the art, on the sharp band.
    private let top = CALayer()
    /// It is not shown: the item's own glass lies there (``GlassLid``).
    var glazed = false {
        didSet {
            guard glazed != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            top.isHidden = glazed
            CATransaction.commit()
        }
    }

    /// Where the cover is: its [from] in a viewport [length] long (points), and the row's fade; [pixel]: points per device pixel.
    struct Place: Equatable {
        var fade: FadeDissolve?
        var from: Double
        var length: Double
        var width: Double
        var pixel: Double
    }

    private final class Band {
        let clip = CALayer(), picture = CALayer()

        init() {
            clip.masksToBounds = true
            clip.addSublayer(picture)
            picture.contentsGravity = .resize
        }
    }

    /// A band of the viewport (points) and the blur it shows; nil: none.
    struct Slice: Equatable {
        let from: Double
        let to: Double
        let level: Int?
    }

    /// The bands of a viewport under [place]'s fade that show some of the cover, from the leading edge on, each on whole pixels.
    static func slices(_ place: Place, levels: [DissolveLevels.Level], margin: Double) -> [Slice] {
        // Without its blurs it passes the strips as its picture, under the row's fade alone
        let ramps = levels.isEmpty ? (start: nil, end: nil) : place.fade?.ramps(length: place.length) ?? (start: nil, end: nil)
        func edge(_ x: Double) -> Double { (x / place.pixel).rounded() * place.pixel }
        var slices: [Slice] = []
        func add(_ from: Double, _ to: Double, _ level: Int?) {
            // The room round the picture holds its blur; the picture as it is has none
            let room = level == nil ? 0 : margin
            guard to > from, to > place.from - room, from < place.from + place.width + room else { return }
            slices.append(Slice(from: from, to: to, level: level))
        }
        /// The bands of one strip from where its blur starts, [from] and [to] in points from there.
        func strip(_ ramp: FadeDissolve.Ramp) -> [(from: Double, to: Double, level: Int)] {
            let length = ramp.to - ramp.from, perPixel = ramp.slope / place.pixel
            return levels.enumerated().compactMap { index, level in
                let from = level.from / perPixel, to = index == levels.count - 1 ? length : min(level.to / perPixel, length)
                return from < length ? (from, to, index) : nil
            }
        }
        var middle = (from: -Double.infinity, to: Double.infinity)
        if let ramp = ramps.start {
            let bands = strip(ramp)
            for band in bands.reversed() { add(edge(ramp.to - band.to), edge(ramp.to - band.from), band.level) }
            middle.from = edge(ramp.to - (bands.first?.from ?? 0))
        }
        let end = ramps.end.map { ramp in (ramp, strip(ramp)) }
        if let (ramp, bands) = end { middle.to = edge(ramp.from + (bands.first?.from ?? 0)) }
        add(max(middle.from, place.from), min(middle.to, place.from + place.width), nil)
        if let (ramp, bands) = end { for band in bands { add(edge(ramp.from + band.from), edge(ramp.from + band.to), band.level) } }
        return slices
    }

    init() {
        whole.isHidden = true
        layer.addSublayer(whole)
    }

    /// Moves the bands to [place].
    func show(_ place: Place) {
        guard place != last else { return }
        last = place
        // It was dissolved for where the cover stood
        if let now = art, now.strip != nil { art = .init(cover: now.cover, strip: nil) }
        draw(place)
    }

    func show(art: ArtPainter.Painted?) {
        self.art = art
        again()
    }

    /// The strips over the cover where it is now, in pixels from its leading edge; nil: it lies in none.
    var strips: ArtPainter.Strips? {
        guard let last, let fade = last.fade else { return nil }
        let ramps = fade.ramps(length: last.length)
        func over(_ ramp: FadeDissolve.Ramp?) -> FadeDissolve.Ramp? {
            guard let ramp, ramp.to > last.from, ramp.from < last.from + last.width else { return nil }
            return .init(from: (ramp.from - last.from) / last.pixel, to: (ramp.to - last.from) / last.pixel, slope: ramp.slope)
        }
        let start = over(ramps.start), end = over(ramps.end)
        return start == nil && end == nil ? nil : .init(start: start, end: end, most: fade.sigma / last.pixel)
    }

    private func again() { if let last { draw(last) } }

    private func draw(_ place: Place) {
        guard let pictures else { return }
        let levels = pictures.blurred.isEmpty ? [] : pictures.levels, margin = (pictures.blurred.values.map(\.margin).max() ?? 0) * place.pixel
        let slices = Self.slices(place, levels: levels, margin: margin)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let strip = art?.strip {
            whole.contents = strip.image
            whole.frame = CGRect(x: -strip.margin * place.pixel, y: -strip.margin * place.pixel, width: strip.size.width * place.pixel, height: strip.size.height * place.pixel)
            whole.isHidden = false
            for band in bands where !band.clip.isHidden { band.clip.isHidden = true }
            return
        }
        if !whole.isHidden { (whole.isHidden, whole.contents) = (true, nil) }
        while bands.count < slices.count {
            let band = Band()
            bands.append(band)
            layer.addSublayer(band.clip)
        }
        let height = pictures.sharp.size.height * place.pixel
        if top.superlayer != nil, pictures.over == nil || !slices.contains(where: { $0.level == nil }) { top.removeFromSuperlayer() }
        for (index, band) in bands.enumerated() {
            guard index < slices.count else {
                if !band.clip.isHidden { band.clip.isHidden = true }
                continue
            }
            let slice = slices[index], picture = slice.level.map(pictures.picture) ?? pictures.sharp, room = picture.margin * place.pixel
            if band.clip.isHidden { band.clip.isHidden = false }
            let image = slice.level == nil ? art?.cover.image ?? picture.image : picture.image
            if (band.picture.contents as AnyObject?) !== image { band.picture.contents = image }
            band.clip.frame = CGRect(x: slice.from - place.from, y: -margin, width: slice.to - slice.from, height: height + 2 * margin)
            band.picture.frame = CGRect(x: place.from - slice.from - room, y: margin - room,
                                        width: picture.size.width * place.pixel, height: picture.size.height * place.pixel)
            guard slice.level == nil, let over = pictures.over else { continue }
            if top.superlayer !== band.clip { band.clip.addSublayer(top) }
            if (top.contents as AnyObject?) !== over { top.contents = over }
            top.frame = band.picture.frame
        }
    }
}
