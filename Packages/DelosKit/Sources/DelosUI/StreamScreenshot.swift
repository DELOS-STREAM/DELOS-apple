import CoreGraphics
import DelosMedia
import Foundation
import Observation
#if os(iOS)
import Photos
#endif

@MainActor @Observable
final class StreamScreenshot {
    static let focusID = "stream-camera"
    var renderer: (any VideoRenderer)?
    private(set) var busy = false
    private(set) var shot = 0
    private(set) var saved = false
    private(set) var started: Date?
    private(set) var picture: CGImage?
    private(set) var arrived: Date?
    var origin = CGPoint.zero
    var previewProgress: Double?
    private var effectTask: Task<Void, Never>?
    private var savedTask: Task<Void, Never>?

    func capture(feedback: Feedback?, failure: @escaping @MainActor () -> Void) {
        guard !busy else { return }
        busy = true
        shot += 1
        started = .now
        picture = nil
        arrived = nil
        effectTask?.cancel()
        effectTask = Task {
            try? await Task.sleep(for: .milliseconds(1300))
            guard !Task.isCancelled else { return }
            started = nil
            picture = nil
            arrived = nil
        }
        feedback?.play(.screenshot)
        Task {
            defer { busy = false }
            guard let buffer = renderer?.screenshotBuffer() else { failure(); return }
            let frame = ScreenshotFrame(buffer)
            guard let capture = await Task.detached(priority: .userInitiated, operation: { ScreenshotImage.make(frame) }).value else {
                failure(); return
            }
            picture = capture.image
            arrived = .now
            #if os(iOS)
            do {
                try await ScreenshotPhotos.save(capture.png)
                markSaved()
            } catch { failure() }
            #else
            failure()
            #endif
        }
    }

    private func markSaved() {
        savedTask?.cancel()
        saved = true
        savedTask = Task {
            try? await Task.sleep(for: .milliseconds(1940))
            guard !Task.isCancelled else { return }
            saved = false
        }
    }

    #if DEBUG
    /// Offline visual harness: an explicitly generated game-picture stand-in, never a real capture or Photos success.
    func preview(image: CGImage, progress: Double) {
        shot += 1
        previewProgress = progress
        started = Date().addingTimeInterval(-progress * 1.3)
        picture = image
        arrived = started
        saved = progress >= 0.2
    }
    #endif
}

#if os(iOS)
private enum ScreenshotPhotos {
    enum Failure: Error { case permission }

    /// Saves into the DELOS album, as DELOS for Android keeps every screenshot in its Pictures/DELOS folder. An album needs
    /// full Photos access (add-only access cannot find the album the first picture created, issue #55); with add-only or
    /// selected access the picture is saved on its own.
    static func save(_ png: Data) async throws {
        let permission = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard permission == .authorized else {
            // Creating or reading an album without read access raises an Objective-C exception inside the change block
            let add = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard add == .authorized || add == .limited || permission == .limited else { throw Failure.permission }
            _ = try await create(png, album: nil, createAlbum: false)
            return
        }
        let album = existingAlbum()
        do {
            if album == nil {
                if let created = try await create(png, album: nil, createAlbum: true) {
                    UserDefaults.standard.set(created, forKey: albumKey)
                }
            } else {
                _ = try await create(png, album: album, createAlbum: false)
            }
        } catch {
            _ = try await create(png, album: nil, createAlbum: false)
        }
    }

    private static let albumKey = "DelosScreenshotAlbum"

    /// The album the first screenshot created; else one named DELOS already in Photos (made before, or by an earlier
    /// install), so a second one is never created.
    private static func existingAlbum() -> PHAssetCollection? {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: albumKey),
           let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            return album
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", "DELOS")
        let album = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
        if let album { defaults.set(album.localIdentifier, forKey: albumKey) }
        return album
    }

    private static func create(_ png: Data, album: PHAssetCollection?, createAlbum: Bool) async throws -> String? {
        // performChanges' block runs synchronously during submission; its result is protected for strict concurrency.
        let identifier = ScreenshotAlbumIdentifier()
        try await PHPhotoLibrary.shared().performChanges {
            let asset = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = "DELOS-\(UUID().uuidString).png"
            asset.addResource(with: .photo, data: png, options: options)
            if let placeholder = asset.placeholderForCreatedAsset {
                let collection = createAlbum
                    ? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "DELOS")
                    : album.flatMap { PHAssetCollectionChangeRequest(for: $0) }
                collection?.addAssets([placeholder] as NSArray)
                identifier.value = collection?.placeholderForCreatedAssetCollection.localIdentifier
            }
        }
        return identifier.value
    }
}

private final class ScreenshotAlbumIdentifier: @unchecked Sendable {
    // Only the Photos change block writes; its completion is the read barrier.
    var value: String?
}
#endif
