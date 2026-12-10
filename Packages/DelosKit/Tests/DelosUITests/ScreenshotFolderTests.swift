#if os(macOS)
import Foundation
import Testing
@testable import DelosUI

/// The Mac's screenshots land where DELOS for Android puts them: `Pictures/DELOS/DELOS_<epoch ms>.png`
/// (StreamScreenshot.kt:162-167).
@Suite struct ScreenshotFolderTests {
    @Test func theNameIsAndroidsTimestamp() {
        #expect(ScreenshotFolder.fileName(at: Date(timeIntervalSince1970: 1_765_350_000.1234)) == "DELOS_1765350000123.png")
    }

    @Test func thePictureIsWrittenIntoTheDelosFolderOfPictures() throws {
        let pictures = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pictures) }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let now = Date(timeIntervalSince1970: 1_765_350_000)
        // The folder does not exist yet: the first screenshot makes it
        let file = try ScreenshotFolder.save(png, pictures: pictures, now: now)
        #expect(file.deletingLastPathComponent().standardizedFileURL == pictures.appendingPathComponent("DELOS", isDirectory: true).standardizedFileURL)
        #expect(file.lastPathComponent == "DELOS_1765350000000.png")
        #expect(try Data(contentsOf: file) == png)
        // A second picture keeps the first
        let second = try ScreenshotFolder.save(png, pictures: pictures, now: now.addingTimeInterval(1))
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.deletingLastPathComponent().path).sorted()
            == ["DELOS_1765350000000.png", "DELOS_1765350001000.png"])
    }

    @Test func anUnwritablePicturesFolderFails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // A file where the Pictures folder should be: nothing can be made inside it
        try Data().write(to: root)
        #expect(throws: (any Error).self) { try ScreenshotFolder.save(Data([1]), pictures: root) }
    }
}
#endif
