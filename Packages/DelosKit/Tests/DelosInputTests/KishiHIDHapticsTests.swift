#if os(macOS)
@testable import DelosInput
import Testing

/// Which controllers the Mac routes to the Kishi's haptics interface.
struct KishiHIDHapticsTests {
    @Test func aKishiIsKnownByItsName() {
        #expect(KishiHIDHaptics.isKishi(productCategory: "Razer Kishi V3 Pro XL", vendorName: nil))
        #expect(KishiHIDHaptics.isKishi(productCategory: "Controller", vendorName: "Razer Kishi V3 Pro"))
        #expect(!KishiHIDHaptics.isKishi(productCategory: "DualSense Wireless Controller", vendorName: "DualSense"))
        #expect(!KishiHIDHaptics.isKishi(productCategory: "Xbox One", vendorName: "Razer Wolverine V2"))
    }
}
#endif
