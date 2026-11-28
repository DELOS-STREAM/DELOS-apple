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

    static func save(_ png: Data) async throws {
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else { throw Failure.permission }
        let defaults = UserDefaults.standard
        let albumID = defaults.string(forKey: "DelosScreenshotAlbum")
        // Add-only access cannot enumerate the user's albums. A previously granted read permission lets us reuse one.
        let canRead = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
            || PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited
        let album = canRead ? albumID.flatMap {
            PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject
        } : nil
        if albumID == nil {
            // Some library configurations allow album creation with add-only access. If not, save the asset alone.
            do {
                let created = try await create(png, album: nil, createAlbum: true)
                if let created { defaults.set(created, forKey: "DelosScreenshotAlbum") }
                return
            } catch { /* The failed transaction publishes no asset. */ }
        }
        _ = try await create(png, album: album, createAlbum: false)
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
