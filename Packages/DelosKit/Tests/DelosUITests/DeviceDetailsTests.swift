import DelosData
import Testing
@testable import DelosUI

/// What Settings → About → Device details and the benchmark's device slide show (Android `DeviceDetailsTest`).
@Suite struct DeviceDetailsTests {
    private let units = DeviceDetails.Units(cores: { "\($0) cores" }, gigabytes: { "\($0) GB" }, hertz: { "\($0) Hz" }, hdr: "HDR")

    @Test func aMacNamesItselfAndAModelIdentifierGetsItsSoldName() {
        #expect(DeviceDetails.deviceName(identifier: "Mac18,5", productName: "Mac mini (M6)", kind: "Mac") == "Mac mini (M6)")
        #expect(DeviceDetails.deviceName(identifier: "Mac16,10", productName: nil, kind: "Mac") == "Mac mini (2024)")
        #expect(DeviceDetails.deviceName(identifier: "iPad16,6", kind: "iPad") == "iPad Pro 13-inch (M4)")
        #expect(DeviceDetails.deviceName(identifier: "iPad17,4", kind: "iPad") == "iPad Pro 13-inch (M5)")
        #expect(DeviceDetails.deviceName(identifier: "iPhone18,4", kind: "iPhone") == "iPhone Air")
        #expect(DeviceDetails.deviceName(identifier: "Mac18,5", productName: nil, kind: "Mac") == "Mac mini (M6)")
        #expect(DeviceDetails.deviceName(identifier: "iPhone17,1", kind: "iPhone") == "iPhone 16 Pro")
        #expect(DeviceDetails.deviceName(identifier: "AppleTV14,1", kind: "Apple TV") == "Apple TV 4K (3rd generation)")
        // A blank product name is no name
        #expect(DeviceDetails.deviceName(identifier: "Mac16,10", productName: " ", kind: "Mac") == "Mac mini (2024)")
    }

    @Test func aModelNotInTheTableStillSaysWhatItIs() {
        #expect(DeviceDetails.deviceName(identifier: "iPad99,1", kind: "iPad") == "iPad (iPad99,1)")
        #expect(DeviceDetails.deviceName(identifier: nil, kind: "Apple TV") == "Apple TV")
    }

    @Test func theProcessorIsTheCpusNameElseTheGpusWithoutGpu() {
        #expect(DeviceDetails.processorName(brand: "Apple M4", gpu: "Apple M4") == "Apple M4")
        #expect(DeviceDetails.processorName(brand: nil, gpu: "Apple A18 Pro GPU") == "Apple A18 Pro")
        #expect(DeviceDetails.processorName(brand: "", gpu: "Apple M5") == "Apple M5")
        #expect(DeviceDetails.processorName(brand: nil, gpu: nil) == nil)
    }

    @Test func theDriverIsTheMetalVersionAndTheGpuFamily() {
        #expect(DeviceDetails.graphicsDriver(metal: 4, family: "Apple9") == "Metal 4 · Apple9")
        #expect(DeviceDetails.graphicsDriver(metal: nil, family: "Mac2") == "Mac2")
        #expect(DeviceDetails.graphicsDriver(metal: 3, family: nil) == "Metal 3")
        #expect(DeviceDetails.graphicsDriver(metal: nil, family: nil) == nil)
    }

    @Test func memoryIsTheSoldSizeAboveWhatTheSystemReports() {
        let gib = 1024.0 * 1024 * 1024
        #expect(DeviceDetails.memoryGb(UInt64(7.5 * gib)) == 8)
        #expect(DeviceDetails.memoryGb(UInt64(32 * gib)) == 32)
        #expect(DeviceDetails.memoryGb(UInt64(36 * gib)) == 36)
        #expect(DeviceDetails.memoryGb(UInt64(11.2 * gib)) == 12)
        #expect(DeviceDetails.memoryGb(UInt64(600 * gib)) == 640)
        #expect(DeviceDetails.memoryGb(0) == nil)
    }

    @Test func rowsWithoutAValueAreLeftOut() {
        let details = DeviceDetails(
            device: "Mac mini (M6)", platform: " ", processor: "Apple M6", cores: 12, graphicsDriver: "Metal 4 · Apple10",
            display: GpuDisplay(width: 2160, height: 3840, refreshHz: 143.9, hdr: true), memoryGb: 32)
        let rows = details.rows(units)
        #expect(rows.map(\.row) == [.device, .processor, .graphicsDriver, .display, .memory])
        #expect(rows.map(\.value) == ["Mac mini (M6)", "Apple M6 · 12 cores", "Metal 4 · Apple10", "3840 × 2160 · 144 Hz · HDR", "32 GB"])
        #expect(DeviceDetails(cores: 4).rows(units).map(\.value) == ["4 cores"])
        #expect(DeviceDetails().rows(units).isEmpty)
    }
}
