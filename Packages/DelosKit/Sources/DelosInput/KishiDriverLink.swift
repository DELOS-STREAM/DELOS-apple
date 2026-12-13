#if os(iOS)
import CDelosIOKit
import Foundation

/// The connection to DELOS's Razer Kishi haptics driver on an iPad (Driver/KishiDriver.cpp, docs/ARCHITECTURE.md, "Kishi
/// haptics driver"). iPadOS lets an app write to a USB HID interface only through its own DriverKit driver: the driver
/// claims the Kishi's haptics interface, this link hands it the reports ``RazerHaptics`` builds. The driver runs only on an
/// iPad with an M-series chip, after the user turned it on in Settings, while a Kishi is plugged in.
public final class KishiDriverLink: @unchecked Sendable {
    /// The driver's class name (KishiDriver.iig), which its service is registered under.
    static let serviceName = "KishiDriver"

    /// The driver's methods (KishiUserClient.iig).
    private enum Selector: UInt32 {
        case info = 0
        case send = 1
        case counters = 2
    }

    /// What the driver counted since it started.
    public struct Counters: Equatable, Sendable {
        public var framesSent: UInt64
        public var echoes: UInt64
        public var failures: UInt64
        public var lastAudible: Bool
        /// Reports refused as not a stream frame, and reports that came before the pipes were open.
        public var rejected: UInt64
        public var notOpen: UInt64
        /// The last send IOReturn that was not success (0 when none), and the last report length the driver received.
        public var lastError: UInt32
        public var lastLength: UInt64
        /// Send calls that reached the driver.
        public var calls: UInt64

        /// One line for Debug info.
        public var summary: String {
            "frames \(framesSent), echoes \(echoes), failed writes \(failures), rejected \(rejected), not open \(notOpen), "
                + "calls \(calls), last length \(lastLength), last error \(String(format: "0x%08x", lastError))"
        }
    }

    /// Why no link could be opened.
    public enum Failure: Error, Equatable, Sendable {
        /// No driver service: it is turned off in Settings, no Kishi is plugged in, or this device runs no drivers.
        case notRunning
        /// The service exists but refused the connection (the IOReturn code).
        case refused(Int32)
    }

    private let connection: io_connect_t

    private init(connection: io_connect_t) {
        self.connection = connection
    }

    deinit {
        // Closing the connection makes the driver send the silent frame if a rumble was still playing
        IOServiceClose(connection)
    }

    /// Opens the connection to the running driver.
    public static func open() -> Result<KishiDriverLink, Failure> {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching(serviceName))
        guard service != 0 else { return .failure(.notRunning) }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == KERN_SUCCESS, connection != 0 else { return .failure(.refused(result)) }
        return .success(KishiDriverLink(connection: connection))
    }

    /// Whether the driver runs (it has claimed a plugged-in Kishi), without opening a connection.
    public static var isRunning: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching(serviceName))
        guard service != 0 else { return false }
        IOObjectRelease(service)
        return true
    }

    /// What the driver found: the device, every interface of its configuration and the endpoints it uses.
    public func info() -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var size = buffer.count
        let result = IOConnectCallStructMethod(connection, Selector.info.rawValue, nil, 0, &buffer, &size)
        guard result == KERN_SUCCESS else { return nil }
        return String(decoding: buffer.prefix(size), as: UTF8.self)
    }

    /// Writes one report (``RazerHaptics/report(left:right:)``); the driver refuses anything that is not a stream frame. Returns
    /// the IOReturn code and the echoes the pad sent so far.
    public func send(_ report: [UInt8]) -> (result: Int32, echoes: UInt64) {
        var output = [UInt64](repeating: 0, count: 2)
        var count: UInt32 = 2
        let result = report.withUnsafeBytes { bytes in
            IOConnectCallMethod(connection, Selector.send.rawValue, nil, 0, bytes.baseAddress, bytes.count, &output, &count, nil, nil)
        }
        return (result, count >= 2 ? output[1] : 0)
    }

    /// The driver's counters, nil when the call failed.
    public func counters() -> Counters? {
        var output = [UInt64](repeating: 0, count: 9)
        var count: UInt32 = 9
        guard IOConnectCallScalarMethod(connection, Selector.counters.rawValue, nil, 0, &output, &count) == KERN_SUCCESS, count == 9
        else { return nil }
        return Counters(framesSent: output[0], echoes: output[1], failures: output[2], lastAudible: output[3] != 0,
                        rejected: output[4], notOpen: output[5], lastError: UInt32(truncatingIfNeeded: output[6]),
                        lastLength: output[7], calls: output[8])
    }

    /// What the I/O Registry shows of Razer USB devices (vendor 0x1532): each device and interface with its numbers and
    /// the drivers attached to it, so Debug info can tell whether the haptics interface exists and who owns it. Empty when
    /// the system shows none (or does not let the app look).
    public static func registryReport() -> String {
        var lines: [String] = []
        for className in ["IOUSBHostDevice", "IOUSBHostInterface"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else {
                lines.append("\(className): lookup refused")
                continue
            }
            defer { IOObjectRelease(iterator) }
            var seen = 0
            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                defer {
                    IOObjectRelease(entry)
                    entry = IOIteratorNext(iterator)
                }
                seen += 1
                let vendor = number(entry, "idVendor")
                // An entry whose vendor cannot be read is listed too: the system may hide its properties from the app
                guard vendor == nil || vendor == RazerHaptics.vendorID else { continue }
                var line = className == "IOUSBHostDevice" ? "device" : "  if"
                line += vendor == nil ? " idVendor=?" : " idVendor=0x1532"
                for key in ["idProduct", "bConfigurationValue", "bInterfaceNumber", "bInterfaceClass", "bInterfaceSubClass"] {
                    if let value = number(entry, key) { line += " \(key)=\(String(format: "0x%x", value))" }
                }
                var properties: Unmanaged<CFMutableDictionary>?
                let read = IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0)
                let keys = (properties?.takeRetainedValue() as? [String: Any])?.keys.sorted() ?? []
                line += " name=\(name(entry)) props(\(String(format: "0x%x", read)))=\(keys.prefix(40).joined(separator: ","))"
                line += " children=[\(children(entry).joined(separator: ", "))]"
                lines.append(line)
            }
            lines.append("\(className): \(seen) visible")
        }
        return lines.joined(separator: "\n")
    }

    private static func number(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
    }

    private static func name(_ entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(entry, &buffer)
        return text(buffer)
    }

    /// A NUL-terminated io_name_t as text.
    private static func text(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The class names of [entry]'s children in the service plane (the drivers matched on it).
    private static func children(_ entry: io_registry_entry_t) -> [String] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var names: [String] = []
        var child = IOIteratorNext(iterator)
        while child != 0 {
            var buffer = [CChar](repeating: 0, count: 128)
            IOObjectGetClass(child, &buffer)
            names.append("\(text(buffer))/\(name(child))")
            IOObjectRelease(child)
            child = IOIteratorNext(iterator)
        }
        return names
    }
}
#endif
