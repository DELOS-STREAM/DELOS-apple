// IOKit's user-space calls for Swift on iPhone and iPad. The iOS SDK ships IOKitLib.h without a Swift module; DELOS uses it
// only to open the connection of its own Razer Kishi haptics driver (DelosInput's KishiDriverLink). Empty elsewhere.
#ifndef C_DELOS_IOKIT_H
#define C_DELOS_IOKIT_H

#include <TargetConditionals.h>

#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST
#include <IOKit/IOKitLib.h>
#endif

#endif
