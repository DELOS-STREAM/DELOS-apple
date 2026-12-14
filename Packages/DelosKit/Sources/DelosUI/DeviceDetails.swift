import DelosData
import Foundation
import Metal
#if os(macOS)
import IOKit
#endif

/// What DELOS found on this device (owner, 2026-12-14; Android `DeviceDetails.kt`, prototype `build/bench-proto/f.html`, variant
/// F2): the device benchmark's second slide and Settings → About → Device details show it as a table. ``read()`` fills it; a fact
/// the system does not tell stays nil and its row is left out (``rows(_:)``).
struct DeviceDetails: Equatable, Sendable {
    /// The device's name as people know it: "Mac mini (M4, 2024)", "iPad Pro 13-inch (M4)".
    var device: String?
    /// The system and its version: "macOS 26.1".
    var platform: String?
    /// The chip's name: "Apple M4".
    var processor: String?
    var cores: Int?
    /// The GPU as Metal names it: "Apple M4", "Apple A18 Pro GPU".
    var graphicsChip: String?
    /// The Metal version and the GPU family: "Metal 4 · Apple9".
    var graphicsDriver: String?
    /// The device's own display: its size in pixels, highest refresh rate and HDR.
    var display: GpuDisplay?
    /// The memory in the size the device is sold with.
    var memoryGb: Int?

    /// The table's rows, in its order (DeviceDetails.kt `Row`).
    enum Row: CaseIterable, Sendable {
        case device, platform, processor, graphicsChip, graphicsDriver, display, memory
    }

    /// The words of the values in the player's language: "8 cores", "12 GB", "120 Hz" and the HDR tag (DeviceDetails.kt `Units`).
    struct Units {
        var cores: (Int) -> String
        var gigabytes: (Int) -> String
        var hertz: (Int) -> String
        var hdr: String

        /// The catalog's words.
        static var localized: Units {
            Units(cores: { LPlural("device_details_cores", $0) }, gigabytes: { L("device_details_gigabytes", $0) },
                  hertz: { L("device_details_hertz", $0) }, hdr: L("device_benchmark_hdr_short"))
        }
    }

    static let separator = " · " // l10n-ignore: a separator

    /// The rows that have a value, in the table's order, each with its value as shown (DeviceDetails.kt `rows`).
    func rows(_ units: Units) -> [(row: Row, value: String)] {
        let processorLine = [Self.shown(processor), cores.flatMap { $0 > 0 ? units.cores($0) : nil }].compactMap { $0 }
            .joined(separator: Self.separator)
        let displayLine = display.flatMap { d -> String? in
            guard d.width > 0, d.height > 0 else { return nil }
            let hz = Int(d.refreshHz.rounded())
            return ["\(d.width) × \(d.height)", hz > 0 ? units.hertz(hz) : nil, d.hdr ? units.hdr : nil] // l10n-ignore: a resolution's numbers
                .compactMap { $0 }.joined(separator: Self.separator)
        }
        let values: [(Row, String?)] = [
            (.device, Self.shown(device)),
            (.platform, Self.shown(platform)),
            (.processor, processorLine.isEmpty ? nil : processorLine),
            (.graphicsChip, Self.shown(graphicsChip)),
            (.graphicsDriver, Self.shown(graphicsDriver)),
            (.display, displayLine),
            (.memory, memoryGb.flatMap { $0 > 0 ? units.gigabytes($0) : nil }),
        ]
        return values.compactMap { row, value in value.map { (row, $0) } }
    }

    private static func shown(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    // MARK: Names

    /// Model identifiers and the names they are sold by, for the devices DELOS runs on. iPhone, iPad and Apple TV from iOS Ref's
    /// hardware strings (https://iosref.com/hardware-strings, read 2026-12-14; Apple's own identification pages list model numbers
    /// only); Macs as Apple's "Identify your …" pages name them (https://support.apple.com/102852 Mac mini, 108052 MacBook Pro,
    /// 102869 MacBook Air, 108054 iMac, 102231 Mac Studio; read 2026-12-14). A Mac names itself (``read()``'s `product-name`); its
    /// table only covers a Mac that does not.
    static let knownModels: [String: String] = [
        // iPhone (iOS 18 and later)
        "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max", "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro", "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,8": "iPhone SE (2nd generation)",
        "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12", "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13", "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,6": "iPhone SE (3rd generation)", "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
        "iPhone18,5": "iPhone 17e",
        "iPhone19,2": "iPhone 18 Pro", "iPhone19,3": "iPhone 18 Pro Max", "iPhone19,7": "iPhone 18 Pro Max", "iPhone19,4": "iPhone Duo",
        // iPad (iPadOS 18 and later)
        "iPad7,11": "iPad (7th generation)", "iPad7,12": "iPad (7th generation)",
        "iPad11,6": "iPad (8th generation)", "iPad11,7": "iPad (8th generation)",
        "iPad12,1": "iPad (9th generation)", "iPad12,2": "iPad (9th generation)",
        "iPad13,18": "iPad (10th generation)", "iPad13,19": "iPad (10th generation)",
        "iPad15,7": "iPad (A16)", "iPad15,8": "iPad (A16)",
        "iPad11,1": "iPad mini (5th generation)", "iPad11,2": "iPad mini (5th generation)",
        "iPad14,1": "iPad mini (6th generation)", "iPad14,2": "iPad mini (6th generation)",
        "iPad16,1": "iPad mini (A17 Pro)", "iPad16,2": "iPad mini (A17 Pro)",
        "iPad19,1": "iPad mini (A20 Pro)", "iPad19,2": "iPad mini (A20 Pro)",
        "iPad11,3": "iPad Air (3rd generation)", "iPad11,4": "iPad Air (3rd generation)",
        "iPad13,1": "iPad Air (4th generation)", "iPad13,2": "iPad Air (4th generation)",
        "iPad13,16": "iPad Air (5th generation)", "iPad13,17": "iPad Air (5th generation)",
        "iPad14,8": "iPad Air 11-inch (M2)", "iPad14,9": "iPad Air 11-inch (M2)",
        "iPad14,10": "iPad Air 13-inch (M2)", "iPad14,11": "iPad Air 13-inch (M2)",
        "iPad15,3": "iPad Air 11-inch (M3)", "iPad15,4": "iPad Air 11-inch (M3)",
        "iPad15,5": "iPad Air 13-inch (M3)", "iPad15,6": "iPad Air 13-inch (M3)",
        "iPad16,8": "iPad Air 11-inch (M4)", "iPad16,9": "iPad Air 11-inch (M4)",
        "iPad16,10": "iPad Air 13-inch (M4)", "iPad16,11": "iPad Air 13-inch (M4)",
        "iPad8,1": "iPad Pro 11-inch", "iPad8,2": "iPad Pro 11-inch", "iPad8,3": "iPad Pro 11-inch", "iPad8,4": "iPad Pro 11-inch",
        "iPad8,5": "iPad Pro 12.9-inch (3rd generation)", "iPad8,6": "iPad Pro 12.9-inch (3rd generation)",
        "iPad8,7": "iPad Pro 12.9-inch (3rd generation)", "iPad8,8": "iPad Pro 12.9-inch (3rd generation)",
        "iPad8,9": "iPad Pro 11-inch (2nd generation)", "iPad8,10": "iPad Pro 11-inch (2nd generation)",
        "iPad8,11": "iPad Pro 12.9-inch (4th generation)", "iPad8,12": "iPad Pro 12.9-inch (4th generation)",
        "iPad13,4": "iPad Pro 11-inch (3rd generation)", "iPad13,5": "iPad Pro 11-inch (3rd generation)",
        "iPad13,6": "iPad Pro 11-inch (3rd generation)", "iPad13,7": "iPad Pro 11-inch (3rd generation)",
        "iPad13,8": "iPad Pro 12.9-inch (5th generation)", "iPad13,9": "iPad Pro 12.9-inch (5th generation)",
        "iPad13,10": "iPad Pro 12.9-inch (5th generation)", "iPad13,11": "iPad Pro 12.9-inch (5th generation)",
        "iPad14,3": "iPad Pro 11-inch (4th generation)", "iPad14,4": "iPad Pro 11-inch (4th generation)",
        "iPad14,5": "iPad Pro 12.9-inch (6th generation)", "iPad14,6": "iPad Pro 12.9-inch (6th generation)",
        "iPad16,3": "iPad Pro 11-inch (M4)", "iPad16,4": "iPad Pro 11-inch (M4)",
        "iPad16,5": "iPad Pro 13-inch (M4)", "iPad16,6": "iPad Pro 13-inch (M4)",
        "iPad17,1": "iPad Pro 11-inch (M5)", "iPad17,2": "iPad Pro 11-inch (M5)",
        "iPad17,3": "iPad Pro 13-inch (M5)", "iPad17,4": "iPad Pro 13-inch (M5)",
        // Apple TV (tvOS 18 and later)
        "AppleTV5,3": "Apple TV HD", "AppleTV6,2": "Apple TV 4K", "AppleTV11,1": "Apple TV 4K (2nd generation)",
        "AppleTV14,1": "Apple TV 4K (3rd generation)", "AppleTV18,1": "Apple TV 4K (4th generation)",
        // Mac with Apple silicon
        "Macmini9,1": "Mac mini (M1, 2020)", "Mac14,3": "Mac mini (2023)", "Mac14,12": "Mac mini (2023)",
        "Mac16,10": "Mac mini (2024)", "Mac16,11": "Mac mini (2024)", "Mac17,16": "Mac mini (M5 Pro)", "Mac18,5": "Mac mini (M6)",
        "MacBookAir10,1": "MacBook Air (M1, 2020)", "Mac14,2": "MacBook Air (M2, 2022)", "Mac14,15": "MacBook Air (15-inch, M2, 2023)",
        "Mac15,12": "MacBook Air (13-inch, M3, 2024)", "Mac15,13": "MacBook Air (15-inch, M3, 2024)",
        "Mac16,12": "MacBook Air (13-inch, M4, 2025)", "Mac16,13": "MacBook Air (15-inch, M4, 2025)",
        "Mac17,3": "MacBook Air (13-inch, M5)", "Mac17,4": "MacBook Air (15-inch, M5)",
        "MacBookPro17,1": "MacBook Pro (13-inch, M1, 2020)",
        "MacBookPro18,1": "MacBook Pro (16-inch, 2021)", "MacBookPro18,2": "MacBook Pro (16-inch, 2021)",
        "MacBookPro18,3": "MacBook Pro (14-inch, 2021)", "MacBookPro18,4": "MacBook Pro (14-inch, 2021)",
        "Mac14,7": "MacBook Pro (13-inch, M2, 2022)",
        "Mac14,5": "MacBook Pro (14-inch, 2023)", "Mac14,9": "MacBook Pro (14-inch, 2023)",
        "Mac14,6": "MacBook Pro (16-inch, 2023)", "Mac14,10": "MacBook Pro (16-inch, 2023)",
        "Mac15,3": "MacBook Pro (14-inch, Nov 2023)", "Mac15,6": "MacBook Pro (14-inch, Nov 2023)",
        "Mac15,8": "MacBook Pro (14-inch, Nov 2023)", "Mac15,10": "MacBook Pro (14-inch, Nov 2023)",
        "Mac15,7": "MacBook Pro (16-inch, Nov 2023)", "Mac15,9": "MacBook Pro (16-inch, Nov 2023)", "Mac15,11": "MacBook Pro (16-inch, Nov 2023)",
        "Mac16,1": "MacBook Pro (14-inch, 2024)", "Mac16,6": "MacBook Pro (14-inch, 2024)", "Mac16,8": "MacBook Pro (14-inch, 2024)",
        "Mac16,5": "MacBook Pro (16-inch, 2024)", "Mac16,7": "MacBook Pro (16-inch, 2024)",
        "Mac17,2": "MacBook Pro (14-inch, M5)",
        "Mac17,7": "MacBook Pro (14-inch, M5 Pro or M5 Max)", "Mac17,9": "MacBook Pro (14-inch, M5 Pro or M5 Max)",
        "Mac17,6": "MacBook Pro (16-inch, M5 Pro or M5 Max)", "Mac17,8": "MacBook Pro (16-inch, M5 Pro or M5 Max)",
        "Mac17,11": "MacBook Pro (14-inch PROLED XDR, M5 Pro or M5 Max)", "Mac17,13": "MacBook Pro (14-inch PROLED XDR, M5 Pro or M5 Max)",
        "Mac17,10": "MacBook Pro (16-inch PROLED XDR, M5 Pro or M5 Max)", "Mac17,12": "MacBook Pro (16-inch PROLED XDR, M5 Pro or M5 Max)",
        "Mac18,1": "MacBook Pro (14-inch, M6)",
        "iMac21,1": "iMac (24-inch, M1, 2021)", "iMac21,2": "iMac (24-inch, M1, 2021)",
        "Mac15,4": "iMac (24-inch, 2023, Two ports)", "Mac15,5": "iMac (24-inch, 2023, Four ports)",
        "Mac16,2": "iMac (24-inch, 2024, Two ports)", "Mac16,3": "iMac (24-inch, 2024, Four ports)",
        "Mac18,3": "iMac (24-inch, M6, Two ports)", "Mac18,4": "iMac (24-inch, M6, Four ports)",
        "Mac13,1": "Mac Studio (2022)", "Mac13,2": "Mac Studio (2022)", "Mac14,13": "Mac Studio (2023)", "Mac14,14": "Mac Studio (2023)",
        "Mac15,14": "Mac Studio (2025)", "Mac16,9": "Mac Studio (2025)",
        "Mac17,14": "Mac Studio (M5 Max)", "Mac17,15": "Mac Studio (M5 Ultra)",
        "Mac14,8": "Mac Pro (2023)",
    ]

    /// The device's name: the Mac's own `product-name` when it has one, else the name of its model `identifier`
    /// (``knownModels``), else its kind with the identifier ("iPad (iPad17,4)") so a new model still says what it is.
    static func deviceName(identifier: String?, productName: String? = nil, kind: String) -> String {
        if let productName = shown(productName) { return productName }
        guard let identifier = shown(identifier) else { return kind }
        if let known = knownModels[identifier] { return known }
        return "\(kind) (\(identifier))"
    }

    /// The chip's name: the CPU's own (the Mac's `machdep.cpu.brand_string`, "Apple M4"), else the GPU's without "GPU" (iPhone, iPad
    /// and Apple TV name their chip only there: "Apple A18 Pro GPU" is the "Apple A18 Pro").
    static func processorName(brand: String?, gpu: String?) -> String? {
        if let brand = shown(brand) { return brand }
        guard let gpu = shown(gpu) else { return nil }
        return gpu.hasSuffix(" GPU") ? String(gpu.dropLast(4)) : gpu
    }

    /// The Metal version and the GPU family: "Metal 4 · Apple9"; either alone when only that one is known.
    static func graphicsDriver(metal: Int?, family: String?) -> String? {
        let text = [metal.map { "Metal \($0)" }, shown(family)].compactMap { $0 }.joined(separator: separator) // l10n-ignore: an API's name
        return text.isEmpty ? nil : text
    }

    /// The memory sizes devices are sold with, in GB (DeviceDetails.kt `MEMORY_SIZES`, with the Mac's 36, 192, 256 and 512).
    private static let memorySizes = [1, 2, 3, 4, 6, 8, 10, 12, 16, 18, 20, 24, 32, 36, 48, 64, 96, 128, 192, 256, 512]

    /// The sold memory size for the `totalBytes` the system reports: an iPhone or iPad keeps part of it for itself, so its total is a
    /// little under the size sold; it is the smallest sold size (GiB, as memory is sold) at least as large. Beyond 512 GB in steps of
    /// 64. Nil for no memory (DeviceDetails.kt `memoryGb`).
    static func memoryGb(_ totalBytes: UInt64) -> Int? {
        guard totalBytes > 0 else { return nil }
        let gib = Double(totalBytes) / (1024 * 1024 * 1024)
        return memorySizes.first { Double($0) >= gib } ?? Int((gib / 64).rounded(.up)) * 64
    }

    // MARK: This device

    /// This device's facts, read once (the GPU, the system and the model do not change while the app runs; the display does, so
    /// it is read each time).
    @MainActor static func read() -> DeviceDetails {
        var details = fixed
        let device = StreamDevice.current
        details.display = GpuDisplay(width: device.pixelWidth, height: device.pixelHeight, refreshHz: Double(device.maxFramesPerSecond),
                                     hdr: device.hdrDisplay)
        return details
    }

    @MainActor private static let fixed: DeviceDetails = {
        let gpu = MTLCreateSystemDefaultDevice()
        return DeviceDetails(
            device: deviceName(identifier: DeviceFacts.model, productName: macProductName, kind: DeviceFacts.kind),
            platform: DeviceFacts.system,
            processor: processorName(brand: DeviceFacts.sysctl("machdep.cpu.brand_string"), gpu: gpu?.name),
            cores: ProcessInfo.processInfo.processorCount,
            graphicsChip: gpu?.name,
            graphicsDriver: gpu.flatMap { graphicsDriver(metal: metalVersion($0), family: family($0)) },
            memoryGb: memoryGb(ProcessInfo.processInfo.physicalMemory))
    }()

    /// The Mac's name as System Information shows it ("Mac mini (M4, 2024)"): the device tree's `product-name`; nil elsewhere
    /// and in the simulator.
    private static var macProductName: String? {
        #if os(macOS)
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data else { return nil }
        return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        #else
        return nil
        #endif
    }

    /// `MTLGPUFamily.metal4` (MTLDevice.h, 5002): not in every SDK the app builds with (the iOS simulator's), and an older
    /// system answers false for it.
    private static let metal4 = MTLGPUFamily(rawValue: 5002)

    /// The newest Metal version the GPU supports.
    private static func metalVersion(_ device: any MTLDevice) -> Int? {
        if let metal4, device.supportsFamily(metal4) { return 4 }
        return device.supportsFamily(.metal3) ? 3 : nil
    }

    /// The newest GPU family of Metal's feature tables the GPU belongs to: "Apple9", else "Mac2".
    private static func family(_ device: any MTLDevice) -> String? {
        let apple: [(MTLGPUFamily, Int)] = [(.apple11, 11), (.apple10, 10), (.apple9, 9), (.apple8, 8), (.apple7, 7), (.apple6, 6), (.apple5, 5)]
        if let (_, number) = apple.first(where: { device.supportsFamily($0.0) }) { return "Apple\(number)" } // l10n-ignore: a GPU family
        return device.supportsFamily(.mac2) ? "Mac2" : nil // l10n-ignore: a GPU family
    }
}
