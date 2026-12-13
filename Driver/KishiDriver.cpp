// The Razer Kishi haptics driver (KishiDriver.iig). One instance per matched haptics interface (Info.plist,
// IOKitPersonalities). The frame layout and device rules are DELOS's (RazerHaptics.swift, RazerHapticsStream.swift); this
// file only checks that a report is a stream frame before it reaches the pad.

#include <stdarg.h>
#include <stdio.h>
#include <os/log.h>
#include <string.h>
#include <time.h>

#include <DriverKit/IOLib.h>
#include <DriverKit/IOUserClient.h>
#include <DriverKit/IOBufferMemoryDescriptor.h>
#include <DriverKit/OSData.h>
#include <DriverKit/OSDictionary.h>
#include <DriverKit/OSString.h>
#include <USBDriverKit/AppleUSBDescriptorParsing.h>
#include <USBDriverKit/USBDriverKitDefs.h>
#include <USBDriverKit/IOUSBHostInterface.h>
#include <USBDriverKit/IOUSBHostDevice.h>
#include <USBDriverKit/IOUSBHostPipe.h>

#include "KishiDriver.h"

#define LOG_PREFIX "DELOS Kishi driver: "

namespace {

constexpr size_t kReportSize = 64;
constexpr size_t kFrameStart = 5;
constexpr size_t kFrameBytes = 15;
constexpr uint8_t kHeader[kFrameStart] = {0x02, 0x13, 0x00, 0x01, 0x0E};
constexpr uint32_t kFrameMilliseconds = 30;
constexpr size_t kInfoCapacity = 4096;
// A frame write still pending after this long is aborted (Android's RazerHapticsOutput WRITE_TIMEOUT_MS): an interrupt
// pipe takes no timeout of its own, so a pad that stops taking frames would hold the write forever
constexpr uint64_t kWriteTimeoutNs = 100ull * 1000 * 1000;

// MSB-first bit reader over the 15-byte frame (the inverse of RazerHaptics.putBits).
struct BitReader {
    const uint8_t *bytes;
    size_t bit;

    uint32_t read(uint32_t count) {
        uint32_t value = 0;
        for (uint32_t i = 0; i < count; i++) {
            value = (value << 1) | ((bytes[bit / 8] >> (7 - bit % 8)) & 1u);
            bit++;
        }
        return value;
    }
};

// The most bands a channel may carry: the detail and the deep body of DualSense haptics (SensaAnalyser), the shape tested
// on the Kishi V3 Pro XL on a Mac (both play at the same time, every frame echoed).
constexpr int kMaxBands = 2;

// Whether [report] is exactly a 30 ms stream frame as RazerHaptics.report builds it: the header, the 7-bit duration, per
// channel one or two bands of four amplitude/frequency pairs, each followed by its "more bands" bit, then the "no
// transients" bit, the length byte counting the frame's bytes, and zeros after it. [audible] is set when any amplitude is
// above zero.
bool isStreamFrame(const uint8_t *report, size_t length, bool *audible) {
    if (length != kReportSize || report[0] != kHeader[0] || memcmp(report + 2, kHeader + 2, kFrameStart - 2) != 0) return false;
    BitReader reader{report + kFrameStart, 0};
    if (reader.read(7) != kFrameMilliseconds) return false;
    bool loud = false;
    for (int channel = 0; channel < 2; channel++) {
        if (reader.read(1) != 1) return false;
        for (int band = 0;; band++) {
            for (int pair = 0; pair < 4; pair++) {
                if (reader.read(6) != 0) loud = true;
                reader.read(7);
            }
            if (reader.read(1) == 0) break;
            if (band + 1 == kMaxBands) return false;
        }
        if (reader.read(1) != 0) return false;
    }
    // The length byte counts the frame's bytes; the bits after the last channel up to the end of the report stay zero
    size_t frameBytes = (reader.bit + 7) / 8;
    if (report[1] != 4 + frameBytes) return false;
    if (reader.read(static_cast<uint32_t>(frameBytes * 8 - reader.bit)) != 0) return false;
    for (size_t i = kFrameStart + frameBytes; i < kReportSize; i++) {
        if (report[i] != 0) return false;
    }
    *audible = loud;
    return true;
}

// The silent frame (RazerHaptics.silentReport), the only report the driver sends on its own.
constexpr uint8_t kSilentFrame[kFrameBytes] = {0x3d, 0x01, 0x18, 0x08, 0xc0, 0x46, 0x02, 0x32, 0x00, 0xa0, 0x05, 0x00, 0x28, 0x01, 0x40};

// The whole 64-byte report of the silent frame.
void fillSilentReport(uint8_t report[kReportSize]) {
    memset(report, 0, kReportSize);
    memcpy(report, kHeader, kFrameStart);
    memcpy(report + kFrameStart, kSilentFrame, kFrameBytes);
}

// Appends printf-style text to a fixed buffer; output past the end is dropped.
struct Text {
    char *buffer;
    size_t capacity;
    size_t length;

    void add(const char *format, ...) __attribute__((format(printf, 2, 3))) {
        if (length + 1 >= capacity) return;
        va_list arguments;
        va_start(arguments, format);
        int written = vsnprintf(buffer + length, capacity - length, format, arguments);
        va_end(arguments);
        if (written > 0) length = (length + static_cast<size_t>(written) < capacity) ? length + static_cast<size_t>(written) : capacity - 1;
    }
};

// The ASCII of a USB string descriptor (UTF-16LE), non-ASCII as '?'.
void addString(Text &text, IOUSBHostInterface *interface, uint8_t index) {
    if (index == 0) { text.add("-"); return; }
    const IOUSBStringDescriptor *descriptor = interface->CopyStringDescriptor(index);
    if (descriptor == nullptr) { text.add("?"); return; }
    text.add("'");
    for (size_t i = 0; i + 1 < descriptor->bLength - 2u; i += 2) {
        uint16_t unit = static_cast<uint16_t>(descriptor->bString[i] | (descriptor->bString[i + 1] << 8));
        char ascii = (unit >= 0x20 && unit < 0x7f) ? static_cast<char>(unit) : '?';
        text.add("%c", ascii);
    }
    text.add("'");
    IOUSBHostFreeDescriptor(descriptor);
}

} // namespace

struct KishiDriver_IVars {
    IOUSBHostInterface *interface;
    IOUSBHostPipe *outPipe;
    IOUSBHostPipe *inPipe;
    IOBufferMemoryDescriptor *outBuffer;
    IOBufferMemoryDescriptor *inBuffer;
    OSAction *readAction;
    OSAction *writeAction;
    IOLock *lock;
    uint16_t inPacketSize;
    bool opened;
    /// Prepare ran (descriptors read, pipes opened).
    bool prepared;
    bool lastAudible;
    /// An echo read is pending on the interrupt-in pipe.
    bool reading;
    /// A frame write is pending on the interrupt-out pipe (the out buffer is in use), since writeStartedNs; aborting: the
    /// pending write was aborted and its completion has not come yet; silentPending: a silent frame came during the write
    /// and goes out when it ends.
    bool writing;
    bool aborting;
    bool silentPending;
    /// The interrupt-out endpoint is halted: a write ended with an error (the pad's STALL handshake, or the abort after the
    /// timeout) or was refused as stalled. It takes no write until ClearStall.
    bool outHalted;
    uint64_t writeStartedNs;
    uint64_t framesSent;
    uint64_t echoes;
    uint64_t failures;
    /// Reports refused because they are not a stream frame, and reports that came before the pipes were open.
    uint64_t rejected;
    uint64_t notOpen;
    /// Send calls that reached the driver, the last non-success IOReturn of a send, and the last report length received.
    uint64_t calls;
    uint32_t lastError;
    uint64_t lastLength;
    char *info;
    size_t infoLength;
};

// Clears the halted interrupt-out endpoint. With the lock held and no write pending. A halted endpoint refuses every write
// (kUSBHostReturnPipeStalled, IOUSBHostPipe.h: any error but a timeout halts a bulk or interrupt endpoint): on an iPad a
// Kishi V3 Pro XL's endpoint stayed halted after the pad paused, and only a replug brought the rumble back (2026-12-13).
// The request (CLEAR_FEATURE ENDPOINT_HALT) also resets the pad's data toggle to the host's.
static kern_return_t clearHalt(KishiDriver_IVars *ivars) {
    kern_return_t ret = ivars->outPipe->ClearStall(true);
    os_log(OS_LOG_DEFAULT, LOG_PREFIX "cleared the halted interrupt-out endpoint 0x%x", ret);
    if (ret == kIOReturnSuccess) ivars->outHalted = false;
    return ret;
}

// Copies [report] into the out buffer and queues it on the interrupt-out pipe, clearing a halt first. With the lock held
// and no write pending.
static kern_return_t queueFrame(KishiDriver_IVars *ivars, const uint8_t *report) {
    kern_return_t ret = ivars->outHalted ? clearHalt(ivars) : kIOReturnSuccess;
    if (ret != kIOReturnSuccess) return ret;
    IOAddressSegment range = {};
    ret = ivars->outBuffer->GetAddressRange(&range);
    if (ret == kIOReturnSuccess && (range.address == 0 || range.length < kReportSize)) ret = kIOReturnNoMemory;
    if (ret != kIOReturnSuccess) return ret;
    memcpy(reinterpret_cast<void *>(range.address), report, kReportSize);
    // Asynchronous: an interrupt pipe takes no timeout (IOUSBHostPipe.h: "Must be 0 for interrupt endpoints"), so a blocking
    // write to a pad that stops taking frames would never return. WriteComplete frees the buffer.
    ret = ivars->outPipe->AsyncIO(ivars->outBuffer, kReportSize, ivars->writeAction, 0);
    // A halt this driver did not see end (before its first write) is cleared and the frame tried once more
    if (ret == kUSBHostReturnPipeStalled && clearHalt(ivars) == kIOReturnSuccess) {
        ret = ivars->outPipe->AsyncIO(ivars->outBuffer, kReportSize, ivars->writeAction, 0);
    }
    if (ret == kIOReturnSuccess) {
        ivars->writing = true;
        ivars->writeStartedNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    } else if (ret == kUSBHostReturnPipeStalled) {
        ivars->outHalted = true;
    }
    return ret;
}

bool KishiDriver::init() {
    if (!super::init()) return false;
    ivars = IONewZero(KishiDriver_IVars, 1);
    if (ivars == nullptr) return false;
    ivars->lock = IOLockAlloc();
    ivars->info = static_cast<char *>(IOMallocZero(kInfoCapacity));
    return ivars->lock != nullptr && ivars->info != nullptr;
}

void KishiDriver::free() {
    if (ivars != nullptr) {
        OSSafeReleaseNULL(ivars->readAction);
        OSSafeReleaseNULL(ivars->writeAction);
        OSSafeReleaseNULL(ivars->inBuffer);
        OSSafeReleaseNULL(ivars->outBuffer);
        OSSafeReleaseNULL(ivars->inPipe);
        OSSafeReleaseNULL(ivars->outPipe);
        OSSafeReleaseNULL(ivars->interface);
        if (ivars->info != nullptr) IOFree(ivars->info, kInfoCapacity);
        IOLockFreeZero(ivars->lock);
    }
    IOSafeDeleteNULL(ivars, KishiDriver_IVars, 1);
    super::free();
}

// Start only claims the interface and publishes the service: the descriptor walk and opening the pipes wait for the
// app's first connection (Prepare), so a fault there cannot stop the driver from loading.
kern_return_t IMPL(KishiDriver, Start) {
    kern_return_t ret = Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) return ret;
    os_log(OS_LOG_DEFAULT, "KishiDriver Start");

    ivars->interface = OSDynamicCast(IOUSBHostInterface, provider);
    if (ivars->interface == nullptr) {
        Stop(provider, SUPERDISPATCH);
        return kIOReturnNoDevice;
    }
    ivars->interface->retain();

    // The app finds the driver by its class name (IOServiceNameMatching("KishiDriver"))
    RegisterService();
    return kIOReturnSuccess;
}

void KishiDriver::Prepare() {
    if (ivars->prepared) return;
    ivars->prepared = true;
    kern_return_t ret;
    Text text{ivars->info, kInfoCapacity, 0};
    IOUSBHostDevice *device = nullptr;
    if (ivars->interface->CopyDevice(&device) == kIOReturnSuccess && device != nullptr) {
        const IOUSBDeviceDescriptor *descriptor = device->CopyDeviceDescriptor();
        if (descriptor != nullptr) {
            text.add("device %04x:%04x bcd %04x, product ", descriptor->idVendor, descriptor->idProduct, descriptor->bcdDevice);
            addString(text, ivars->interface, descriptor->iProduct);
            text.add("\n");
            IOUSBHostFreeDescriptor(descriptor);
        }
        OSSafeReleaseNULL(device);
    }

    const IOUSBConfigurationDescriptor *configuration = ivars->interface->CopyConfigurationDescriptor();
    const IOUSBInterfaceDescriptor *mine = configuration != nullptr ? ivars->interface->GetInterfaceDescriptor(configuration) : nullptr;
    if (configuration == nullptr || mine == nullptr) {
        os_log(OS_LOG_DEFAULT, LOG_PREFIX "no configuration descriptor");
        if (configuration != nullptr) IOUSBHostFreeDescriptor(configuration);
        return;
    }
    text.add("configuration %u, %u interfaces; claimed interface %u\n", configuration->bConfigurationValue,
             configuration->bNumInterfaces, mine->bInterfaceNumber);

    uint8_t outAddress = 0;
    uint8_t inAddress = 0;
    const IOUSBInterfaceDescriptor *entry = IOUSBGetNextInterfaceDescriptor(configuration, nullptr);
    while (entry != nullptr) {
        text.add("if %u alt %u class %02x/%02x/%02x ", entry->bInterfaceNumber, entry->bAlternateSetting, entry->bInterfaceClass,
                 entry->bInterfaceSubClass, entry->bInterfaceProtocol);
        addString(text, ivars->interface, entry->iInterface);
        const IOUSBEndpointDescriptor *endpoint = IOUSBGetNextEndpointDescriptor(configuration, entry, nullptr);
        while (endpoint != nullptr) {
            uint8_t address = IOUSBGetEndpointAddress(endpoint);
            uint8_t type = IOUSBGetEndpointType(endpoint);
            uint16_t packet = static_cast<uint16_t>(endpoint->wMaxPacketSize & 0x7FF);
            text.add(" ep %02x type %u mps %u", address, type, packet);
            if (entry == mine && entry->bAlternateSetting == 0 && type == kIOUSBEndpointTypeInterrupt) {
                if (IOUSBGetEndpointDirection(endpoint) == kIOUSBEndpointDirectionOut) {
                    if (outAddress == 0) outAddress = address;
                } else if (inAddress == 0) {
                    inAddress = address;
                    ivars->inPacketSize = packet;
                }
            }
            endpoint = IOUSBGetNextEndpointDescriptor(configuration, entry, reinterpret_cast<const IOUSBDescriptorHeader *>(endpoint));
        }
        text.add("\n");
        entry = IOUSBGetNextInterfaceDescriptor(configuration, reinterpret_cast<const IOUSBDescriptorHeader *>(entry));
    }
    bool hid = mine->bInterfaceClass == 3;
    IOUSBHostFreeDescriptor(configuration);

    if (!hid) {
        // Not the HID haptics interface this driver was written for: leave it alone
        text.add("claimed interface is not HID: not used\n");
        os_log(OS_LOG_DEFAULT, LOG_PREFIX "%{public}s", ivars->info);
        ivars->infoLength = text.length;
        return;
    }

    ret = ivars->interface->Open(this, 0, nullptr);
    if (ret != kIOReturnSuccess) {
        text.add("open failed 0x%x\n", ret);
    } else {
        ivars->opened = true;
        if (outAddress != 0 && ivars->interface->CopyPipe(outAddress, &ivars->outPipe) != kIOReturnSuccess) ivars->outPipe = nullptr;
        if (inAddress != 0 && ivars->interface->CopyPipe(inAddress, &ivars->inPipe) != kIOReturnSuccess) ivars->inPipe = nullptr;
        // The driver's own memory: a buffer the interface creates (CreateIOBuffer) is mapped read-only here on iPadOS, out or
        // in-out, and writing the report into it faults
        ret = IOBufferMemoryDescriptor::Create(kIOMemoryDirectionInOut, kReportSize, 0, &ivars->outBuffer);
        if (ret != kIOReturnSuccess) {
            ivars->outBuffer = nullptr;
            text.add("out buffer failed 0x%x\n", ret);
        }
        if (ivars->outPipe != nullptr && CreateActionWriteComplete(0, &ivars->writeAction) != kIOReturnSuccess) ivars->writeAction = nullptr;
        // Frames go only to the interrupt-out endpoint, as on Android: an interface without one is not used
        if (ivars->outPipe != nullptr && ivars->writeAction != nullptr) text.add("writes via interrupt-out %02x (async, clears a halt, two bands)", outAddress);
        else text.add("no interrupt-out endpoint: not used");
        text.add("; echoes via ");
        if (ivars->inPipe != nullptr && ivars->inPacketSize > 0
            && ivars->interface->CreateIOBuffer(kIOMemoryDirectionIn, ivars->inPacketSize, &ivars->inBuffer) == kIOReturnSuccess
            && CreateActionReadComplete(0, &ivars->readAction) == kIOReturnSuccess) {
            ret = ivars->inPipe->AsyncIO(ivars->inBuffer, ivars->inPacketSize, ivars->readAction, 0);
            ivars->reading = ret == kIOReturnSuccess;
            text.add("interrupt-in %02x (%s)\n", inAddress, ivars->reading ? "reading" : "read failed");
        } else {
            text.add("none\n");
        }
    }
    ivars->infoLength = text.length;
    os_log(OS_LOG_DEFAULT, LOG_PREFIX "%{public}s", ivars->info);
}

// The interface goes away (unplugged, or the pad's own sleep): there is nothing left to silence.
kern_return_t IMPL(KishiDriver, Stop) {
    os_log(OS_LOG_DEFAULT, LOG_PREFIX "stop");
    // Only a control endpoint takes a client to abort for (IOUSBHostPipe.h)
    if (ivars->inPipe != nullptr) ivars->inPipe->Abort(0, kIOReturnAborted, nullptr);
    if (ivars->outPipe != nullptr) ivars->outPipe->Abort(0, kIOReturnAborted, nullptr);
    if (ivars->opened) {
        ivars->interface->Close(this, 0);
        ivars->opened = false;
    }
    return Stop(provider, SUPERDISPATCH);
}

kern_return_t IMPL(KishiDriver, NewUserClient) {
    Prepare();
    IOService *client = nullptr;
    kern_return_t ret = Create(this, "UserClientProperties", &client);
    if (ret != kIOReturnSuccess) {
        os_log(OS_LOG_DEFAULT, LOG_PREFIX "user client failed 0x%x", ret);
        return ret;
    }
    *userClient = OSDynamicCast(IOUserClient, client);
    if (*userClient == nullptr) {
        client->release();
        return kIOReturnError;
    }
    return kIOReturnSuccess;
}

size_t KishiDriver::CopyInfo(char *buffer, size_t capacity) {
    size_t length = ivars->infoLength < capacity ? ivars->infoLength : capacity;
    memcpy(buffer, ivars->info, length);
    return length;
}

kern_return_t KishiDriver::SendReport(const uint8_t *report, size_t length, bool *audible) {
    bool loud = false;
    kern_return_t ret;
    IOLockLock(ivars->lock);
    ivars->calls++;
    ivars->lastLength = length;
    if (report == nullptr || !isStreamFrame(report, length, &loud)) {
        ret = kIOReturnBadArgument;
        ivars->rejected++;
    } else if (!ivars->opened || ivars->outPipe == nullptr || ivars->outBuffer == nullptr || ivars->writeAction == nullptr) {
        ret = kIOReturnNotOpen;
        ivars->notOpen++;
    } else if (ivars->writing) {
        // The last frame is still being written (a write takes about 1 ms, frames come every 30 ms). A write pending past
        // the timeout means the pad stopped taking frames: it is aborted and the next frame clears the halted endpoint first
        // (the app's echo watchdog tells the user when the pad stays silent).
        if (!ivars->aborting && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - ivars->writeStartedNs > kWriteTimeoutNs) {
            ivars->aborting = true;
            ivars->outPipe->Abort(0, kIOReturnAborted, nullptr);
        }
        if (loud) {
            // A rumbling frame is dropped: the next one comes 30 ms later
            ret = kIOReturnBusy;
            ivars->failures++;
        } else {
            // The silent frame is never lost: it goes out as soon as the pending write ends
            ivars->silentPending = true;
            ret = kIOReturnSuccess;
        }
    } else {
        ret = queueFrame(ivars, report);
        if (ret != kIOReturnSuccess) ivars->failures++;
    }
    if (ret == kIOReturnSuccess) {
        ivars->lastAudible = loud;
        if (audible != nullptr) *audible = loud;
    }
    if (ret != kIOReturnSuccess) ivars->lastError = static_cast<uint32_t>(ret);
    IOLockUnlock(ivars->lock);
    return ret;
}

void IMPL(KishiDriver, WriteComplete) {
    IOLockLock(ivars->lock);
    ivars->writing = false;
    ivars->aborting = false;
    if (status == kIOReturnSuccess) {
        ivars->framesSent++;
        // Without an echo read (no input endpoint, or its read ended) there is no echo to watch: a write that went through
        // counts as the answer (RazerHapticsOutput.kt on Android)
        if (!ivars->reading) ivars->echoes++;
    } else {
        ivars->failures++;
        ivars->lastError = static_cast<uint32_t>(status);
        // The endpoint halted with this error; the next frame clears it (queueFrame)
        ivars->outHalted = true;
    }
    if (ivars->silentPending) {
        ivars->silentPending = false;
        uint8_t silent[kReportSize];
        fillSilentReport(silent);
        if (queueFrame(ivars, silent) != kIOReturnSuccess) ivars->failures++;
    }
    IOLockUnlock(ivars->lock);
    if (status != kIOReturnSuccess) os_log(OS_LOG_DEFAULT, LOG_PREFIX "frame write ended 0x%x", status);
}

void KishiDriver::CopyCounters(uint64_t counters[kCounterCount]) {
    IOLockLock(ivars->lock);
    counters[0] = ivars->framesSent;
    counters[1] = ivars->echoes;
    counters[2] = ivars->failures;
    counters[3] = ivars->lastAudible ? 1 : 0;
    counters[4] = ivars->rejected;
    counters[5] = ivars->notOpen;
    counters[6] = ivars->lastError;
    counters[7] = ivars->lastLength;
    counters[8] = ivars->calls;
    IOLockUnlock(ivars->lock);
}

void KishiDriver::Silence() {
    uint8_t silent[kReportSize];
    fillSilentReport(silent);
    kern_return_t ret = SendReport(silent, kReportSize, nullptr);
    os_log(OS_LOG_DEFAULT, LOG_PREFIX "client gone mid-rumble, silent frame 0x%x", ret);
}

void IMPL(KishiDriver, ReadComplete) {
    if (status != kIOReturnSuccess) os_log(OS_LOG_DEFAULT, LOG_PREFIX "echo read ended 0x%x", status);
    if (status == kIOReturnSuccess && actualByteCount >= kFrameStart) {
        uint64_t address = 0;
        uint64_t size = 0;
        ivars->inBuffer->Map(0, 0, 0, 0, &address, &size);
        const uint8_t *answer = reinterpret_cast<const uint8_t *>(address);
        // Input report 1 echoing a stream frame (RazerHaptics.isEcho)
        if (answer != nullptr && answer[0] == 0x01 && answer[4] == 0x0E) {
            IOLockLock(ivars->lock);
            ivars->echoes++;
            IOLockUnlock(ivars->lock);
        }
    }
    // Re-armed only after a good read: a pipe that fails (stall, unplug) is left alone instead of spinning
    bool rearmed = status == kIOReturnSuccess && ivars->inPipe != nullptr
        && ivars->inPipe->AsyncIO(ivars->inBuffer, ivars->inPacketSize, ivars->readAction, 0) == kIOReturnSuccess;
    IOLockLock(ivars->lock);
    ivars->reading = rearmed;
    IOLockUnlock(ivars->lock);
}
