// DELOS's connection to the Kishi haptics driver (KishiUserClient.iig).

#include <os/log.h>
#include <string.h>

#include <DriverKit/IOLib.h>
#include <DriverKit/OSData.h>

#include "KishiUserClient.h"
#include "KishiDriver.h"

namespace {

enum Selector : uint64_t {
    kSelectorInfo = 0,
    kSelectorSend = 1,
    kSelectorCounters = 2,
};

constexpr size_t kInfoCapacity = 4096;

} // namespace

struct KishiUserClient_IVars {
    KishiDriver *driver;
    /// The last frame this connection queued had an amplitude: its rumble is playing. Touched only on this user client's
    /// queue (ExternalMethod, Stop).
    bool audible;
};

bool KishiUserClient::init() {
    if (!super::init()) return false;
    ivars = IONewZero(KishiUserClient_IVars, 1);
    return ivars != nullptr;
}

void KishiUserClient::free() {
    if (ivars != nullptr) OSSafeReleaseNULL(ivars->driver);
    IOSafeDeleteNULL(ivars, KishiUserClient_IVars, 1);
    super::free();
}

kern_return_t IMPL(KishiUserClient, Start) {
    kern_return_t ret = Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) return ret;
    ivars->driver = OSDynamicCast(KishiDriver, provider);
    if (ivars->driver == nullptr) {
        Stop(provider, SUPERDISPATCH);
        return kIOReturnNoDevice;
    }
    ivars->driver->retain();
    return kIOReturnSuccess;
}

kern_return_t IMPL(KishiUserClient, Stop) {
    // DELOS closed the connection or went away: never leave its rumble on. Another connection's rumble (a Debug info
    // reading while a stream plays) is left alone.
    if (ivars->driver != nullptr && ivars->audible) ivars->driver->Silence();
    ivars->audible = false;
    return Stop(provider, SUPERDISPATCH);
}

kern_return_t KishiUserClient::ExternalMethod(uint64_t selector, IOUserClientMethodArguments *arguments,
                                              const IOUserClientMethodDispatch *, OSObject *, void *) {
    KishiDriver *driver = ivars->driver;
    if (driver == nullptr) return kIOReturnNotAttached;
    switch (selector) {
    case kSelectorInfo: {
        char *text = static_cast<char *>(IOMallocZero(kInfoCapacity));
        if (text == nullptr) return kIOReturnNoMemory;
        size_t capacity = arguments->structureOutputMaximumSize < kInfoCapacity ? arguments->structureOutputMaximumSize : kInfoCapacity;
        size_t length = driver->CopyInfo(text, capacity);
        arguments->structureOutput = OSData::withBytes(text, length);
        IOFree(text, kInfoCapacity);
        return arguments->structureOutput != nullptr ? kIOReturnSuccess : kIOReturnNoMemory;
    }
    case kSelectorSend: {
        // A missing structure still reaches SendReport, so the driver counts it as rejected
        const uint8_t *report = nullptr;
        size_t length = 0;
        if (arguments->structureInput != nullptr) {
            report = static_cast<const uint8_t *>(arguments->structureInput->getBytesNoCopy());
            length = arguments->structureInput->getLength();
        }
        bool audible = false;
        kern_return_t ret = driver->SendReport(report, length, &audible);
        if (ret == kIOReturnSuccess) ivars->audible = audible;
        uint64_t counters[kCounterCount] = {};
        driver->CopyCounters(counters);
        if (arguments->scalarOutput != nullptr && arguments->scalarOutputCount >= 2) {
            arguments->scalarOutput[0] = counters[0];
            arguments->scalarOutput[1] = counters[1];
            arguments->scalarOutputCount = 2;
        }
        return ret;
    }
    case kSelectorCounters: {
        if (arguments->scalarOutput == nullptr || arguments->scalarOutputCount < kCounterCount) return kIOReturnBadArgument;
        uint64_t counters[kCounterCount] = {};
        driver->CopyCounters(counters);
        memcpy(arguments->scalarOutput, counters, sizeof(counters));
        arguments->scalarOutputCount = kCounterCount;
        return kIOReturnSuccess;
    }
    default:
        return kIOReturnBadArgument;
    }
}
