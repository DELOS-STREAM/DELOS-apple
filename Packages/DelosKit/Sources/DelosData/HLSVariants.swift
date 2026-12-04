import Foundation

/// A Steam trailer's HLS master playlist read before the player opens anything (Android desktop `HlsVariants.kt`): its
/// video variants as ``TrailerQuality``'s ladder, best first, each with the sound rendition that goes with it.
///
/// AVPlayer cannot be pinned to one variant of a master playlist (`preferredPeakBitRate` and
/// `preferredMaximumResolution` are only ceilings it ramps up and down under), so each variant also carries a master
/// playlist of its own that lists only it: the player plays that one and a step down replaces it with the next.
public enum HLSVariants {
    /// One quality of a trailer: the video variant's playlist, the sound's (when it is a rendition of its own), the size
    /// and bandwidth the master playlist states (0: it does not say) and [master], a master playlist listing only this
    /// variant with absolute URIs; nil [master]: [video] is played as it is (a progressive file, a media playlist).
    public struct Choice: Equatable, Sendable {
        public let video: URL
        public let audio: URL?
        public let width: Int
        public let height: Int
        public let bandwidth: Int64
        public let master: String?

        /// [stream] itself as a trailer's only quality.
        public static func alone(_ stream: URL) -> Choice {
            Choice(video: stream, audio: nil, width: 0, height: 0, bandwidth: 0, master: nil)
        }
    }

    /// One `KEY=value` pair of an attribute list; [quoted]: the value was a quoted string.
    struct Attribute: Equatable {
        let key: String
        var value: String
        let quoted: Bool
    }

    private struct Variant {
        let uri: String
        let attributes: [Attribute]
        var bandwidth: Int64 { attributes.value("BANDWIDTH").flatMap { Int64($0) } ?? 0 }
        var size: (width: Int, height: Int) {
            let parts = attributes.value("RESOLUTION")?.split(separator: "x").compactMap { Int($0) } ?? []
            return parts.count == 2 ? (parts[0], parts[1]) : (0, 0)
        }
    }

    private struct Rendition {
        let attributes: [Attribute]
        var uri: String? { attributes.value("URI") }
        var group: String { attributes.value("GROUP-ID") ?? "" }
        var isDefault: Bool { attributes.value("DEFAULT") == "YES" }
        var autoselect: Bool { attributes.value("AUTOSELECT") == "YES" }
    }

    public static func isMaster(_ playlist: String) -> Bool {
        playlist.hasPrefix("#EXTM3U") && playlist.contains("#EXT-X-STREAM-INF")
    }

    /// The qualities of every variant of the master [playlist] at [base], best first (``TrailerQuality/ladder(_:pixels:bitrate:)``);
    /// empty when it lists none. URIs are resolved against [base], as the player would.
    public static func ladder(_ playlist: String, base: URL) -> [Choice] {
        var variants: [Variant] = []
        var renditions: [Rendition] = []
        var pending: [Attribute]?
        for raw in playlist.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = attributes(after(line))
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                let found = attributes(after(line))
                if found.value("TYPE") == "AUDIO" { renditions.append(Rendition(attributes: found)) }
            } else if line.hasPrefix("#") {
                continue
            } else if let found = pending {
                variants.append(Variant(uri: line, attributes: found))
                pending = nil
            }
        }
        return TrailerQuality.ladder(variants, pixels: { Int64($0.size.width) * Int64($0.size.height) }, bitrate: \.bandwidth)
            .compactMap { variant in
                guard let video = URL(string: variant.uri, relativeTo: base)?.absoluteURL else { return nil }
                let rendition = variant.attributes.value("AUDIO").flatMap { group in
                    let inGroup = renditions.filter { $0.group == group && $0.uri != nil }
                    return inGroup.first(where: \.isDefault) ?? inGroup.first(where: \.autoselect) ?? inGroup.first
                }
                let audio = rendition?.uri.flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
                let size = variant.size
                return Choice(video: video, audio: audio, width: size.width, height: size.height, bandwidth: variant.bandwidth,
                              master: master(variant: variant.attributes, video: video,
                                             rendition: audio.flatMap { url in rendition.map { ($0.attributes, url) } }))
            }
    }

    /// A master playlist listing only the variant [variant] at [video] and its sound [rendition] (its attributes and its
    /// resolved URI), every URI absolute: the player loads the media playlists and segments from Steam directly.
    private static func master(variant: [Attribute], video: URL, rendition: (attributes: [Attribute], uri: URL)?) -> String {
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-INDEPENDENT-SEGMENTS"]
        var streamInf = variant
        if let rendition {
            // The only sound: the default, whatever the full playlist said about it
            let media = rendition.attributes
                .filter { $0.key != "DEFAULT" && $0.key != "AUTOSELECT" }
                .map { $0.key == "URI" ? Attribute(key: "URI", value: rendition.uri.absoluteString, quoted: true) : $0 }
                + [Attribute(key: "DEFAULT", value: "YES", quoted: false), Attribute(key: "AUTOSELECT", value: "YES", quoted: false)]
            lines.append("#EXT-X-MEDIA:" + render(media))
        } else {
            // A group no rendition of which is listed with a playlist would name a sound that is not there
            streamInf.removeAll { $0.key == "AUDIO" }
        }
        lines.append("#EXT-X-STREAM-INF:" + render(streamInf))
        lines.append(video.absoluteString)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func after(_ line: String) -> Substring {
        line[line.index(after: line.firstIndex(of: ":")!)...]
    }

    /// An HLS attribute list: `KEY=value` pairs split at commas outside quotes, in their order, quotes removed.
    static func attributes(_ list: Substring) -> [Attribute] {
        var out: [Attribute] = []
        var i = list.startIndex
        while i < list.endIndex {
            guard let eq = list[i...].firstIndex(of: "=") else { break }
            let key = list[i..<eq].trimmingCharacters(in: .whitespaces)
            var j = list.index(after: eq)
            if j < list.endIndex, list[j] == "\"" {
                let open = list.index(after: j)
                let close = list[open...].firstIndex(of: "\"") ?? list.endIndex
                out.append(Attribute(key: key, value: String(list[open..<close]), quoted: true))
                j = close < list.endIndex ? list.index(after: close) : close
            } else {
                let comma = list[j...].firstIndex(of: ",") ?? list.endIndex
                out.append(Attribute(key: key, value: String(list[j..<comma]), quoted: false))
                j = comma
            }
            i = list[j...].firstIndex(of: ",").map { list.index(after: $0) } ?? list.endIndex
        }
        return out
    }

    private static func render(_ attributes: [Attribute]) -> String {
        attributes.map { $0.quoted ? "\($0.key)=\"\($0.value)\"" : "\($0.key)=\($0.value)" }.joined(separator: ",")
    }
}

extension [HLSVariants.Attribute] {
    func value(_ key: String) -> String? { first { $0.key == key }?.value }
}

/// The qualities of a Steam trailer [stream], best first (``TrailerQuality``'s ladder; Android desktop `TrailerVariants`):
/// the variants of an HLS master playlist, else [stream] itself alone (an HLS media playlist, a progressive MP4).
public enum TrailerVariants {
    /// Connect and read limit of the master playlist (OverviewVideo's 15 s load limit).
    static let fetchTimeout: TimeInterval = 15

    /// A master playlist is a few hundred bytes; a reply this large is no playlist.
    static let maxPlaylistBytes = 1 << 20

    /// The stream is an HLS playlist, read before playing; anything else is played as it is.
    public static func readsPlaylist(_ stream: URL) -> Bool { stream.path.hasSuffix(".m3u8") }

    /// The qualities of [stream]; [fetch] reads its playlist (``fetchPlaylist(_:)``).
    public static func ladder(stream: URL, fetch: (URL) async throws -> String = fetchPlaylist) async throws -> [HLSVariants.Choice] {
        let alone = [HLSVariants.Choice.alone(stream)]
        guard readsPlaylist(stream) else { return alone }
        let playlist = try await fetch(stream)
        guard HLSVariants.isMaster(playlist) else { return alone }
        let ladder = HLSVariants.ladder(playlist, base: stream)
        return ladder.isEmpty ? alone : ladder
    }

    /// The playlist at [url] (HTTPS only, at most ``maxPlaylistBytes``).
    @Sendable public static func fetchPlaylist(_ url: URL) async throws -> String {
        guard url.scheme == "https" else { throw MetadataError.invalidRequest }
        let data = try await MetadataHTTP().send(URLRequest(url: url), timeout: fetchTimeout)
        guard data.count <= maxPlaylistBytes, let text = String(data: data, encoding: .utf8) else { throw MetadataError.malformedResponse }
        return text
    }
}
