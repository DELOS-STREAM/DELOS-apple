#if DELOS_XBOX
import Foundation

/// Small values kept for the account in one file that no backup holds (the private preferences of DELOS for Android, which its backup rules leave out):
/// the app's preferences would go into every backup of the device. Apple TV has no such backup and lets an app write files only where the system may
/// delete them, so there it is an entry of the preferences. Read once, written whole at every change; any thread.
package final class XboxRecords: @unchecked Sendable {
    private let place: Place
    private let lock = NSLock()
    /// Nil until the file could be read: before the first unlock of the device it cannot.
    private var fields: JsonObject?

    enum Place {
        case file(URL)
        case preferences(UserDefaults, key: String)
    }

    init(_ place: Place) { self.place = place }

    /// The app's own records `name`.
    convenience init(_ name: String) {
        #if os(tvOS)
        self.init(.preferences(UserDefaults(suiteName: "xbox")!, key: name))
        #else
        self.init(.file(URL.applicationSupportDirectory.appending(path: "xbox/\(name).json", directoryHint: .notDirectory)))
        #endif
    }

    /// Whether what is kept is known. While it is not, nothing reads as there and nothing is written over it.
    var readable: Bool { lock.withLock { load() != nil } }

    subscript(key: String) -> Json? {
        get { lock.withLock { load()?[key] } }
        set {
            lock.withLock {
                guard var fields = load(), fields[key] != newValue else { return }
                fields[key] = newValue
                self.fields = fields
                save(Data(fields.description.utf8))
            }
        }
    }

    private func load() -> JsonObject? {
        if let fields { return fields }
        let data: Data?
        switch place {
        case .preferences(let prefs, let key): data = prefs.data(forKey: key)
        case .file(let file):
            do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { data = nil } catch { return nil }
        }
        // A damaged one is none
        fields = data.flatMap { parseObject(String(decoding: $0, as: UTF8.self)) } ?? [:]
        return fields
    }

    private func save(_ data: Data) {
        switch place {
        case .preferences(let prefs, let key): prefs.set(data, forKey: key)
        case .file(let file):
            var folder = file.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The folder's mark counts for every file that takes this one's place
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            try? data.write(to: file, options: .atomic)
        }
    }
}
#endif
