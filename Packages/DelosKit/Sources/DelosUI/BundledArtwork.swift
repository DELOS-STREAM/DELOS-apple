import DelosData
import DelosHost
import Foundation
import ImageIO

/// Offline artwork for host utilities. Fixed host UUIDs take precedence over exact, trimmed names.
/// Logos stay the rendered application name; these entries are never looked up online.
enum BundledArtwork {
    enum Kind: String, CaseIterable {
        case desktop
        case remoteInput = "remote-input"
        case remoteMonitor = "remote-monitor"
        case steamBigPicture = "steam-big-picture"
        case virtualDisplay = "virtual-display"
        case terminate, resume, disconnect, playnite, xbox

        /// The placeholder's icon while the image is not decoded (`appArt`).
        var icon: String {
            switch self {
            case .desktop: Symbols.desktopApp
            case .remoteInput: Symbols.remoteInput
            case .remoteMonitor: Symbols.remoteMonitor
            case .steamBigPicture: Symbols.steam
            case .virtualDisplay: Symbols.remoteMonitor
            case .terminate, .disconnect: Symbols.remoteInput
            case .resume, .playnite, .xbox: Symbols.desktopApp
            }
        }

        /// The folder of the kind's files inside the bundle.
        var folder: String { "Artwork/\(rawValue)" }

        /// The file of an art kind; nil for the logo, which stays the rendered name. [titled] false: the cover without its title, for one too small to
        /// read it (``CoverTitle/shown(_:)``).
        func file(_ art: ArtKind, titled: Bool = true) -> String? { art == .logo ? nil : art == .cover && !titled ? "cover-untitled" : art.rawValue }
    }

    /// Fixed host utility identifiers take precedence over display names.
    static func kind(uuid: String?, title: String) -> Kind? {
        switch uuid?.lowercased() {
        case "8cb5c136-da67-4f99-b4a1-f9cd35005cf4": return .remoteInput
        case "8902cb19-674a-403d-a587-41b092e900ba": return .virtualDisplay
        case "eaac6159-089a-46a9-9e24-6436885f6610": return .desktop
        case "e16cbe1b-295d-4632-9a76-ec4180c857d3",
             "9a1c5a25-58fe-40e0-b9aa-7d3f00000004": return .terminate
        case "9a1c5a25-58fe-40e0-b9aa-7d3f00000001": return .resume
        case "9a1c5a25-58fe-40e0-b9aa-7d3f00000002",
             "9a1c5a25-58fe-40e0-b9aa-7d3f00000003": return .disconnect
        case "9a1c5a25-58fe-40e0-b9aa-7d3f00000006": return .remoteInput
        case "9a1c5a25-58fe-40e0-b9aa-7d3f00000005": return .remoteMonitor
        default: break
        }
        switch title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "desktop", "desktop (fallback)", "low res desktop", "big screen": return .desktop
        case "remote input": return .remoteInput
        case "remote monitor": return .remoteMonitor
        case "steam big picture", "steam bigpicture", "steam": return .steamBigPicture
        case "virtual display": return .virtualDisplay
        case "terminate": return .terminate
        case "resume": return .resume
        case "disconnect monitor", "disconnect input": return .disconnect
        case "playnite (fullscreen)", "playnite": return .playnite
        case "xbox game": return .xbox
        default: return nil
        }
    }

    static func kind(_ app: HostApp) -> Kind? { kind(uuid: app.uuid, title: app.title) }

    /// The file's location in the bundle; nil for the logo or a file that is missing.
    static func url(_ kind: Kind, _ art: ArtKind, titled: Bool = true) -> URL? {
        kind.file(art, titled: titled).flatMap { Bundle.module.url(forResource: $0, withExtension: "jpg", subdirectory: kind.folder) }
    }

    /// The bundled image of [art], decoded no larger than [maxPixels] on its longer side, off the main thread.
    static func image(_ kind: Kind, _ art: ArtKind, maxPixels: Int, titled: Bool = true) async -> CGImage? {
        guard let url = url(kind, art, titled: titled) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ] as CFDictionary)
        }.value
    }
}
