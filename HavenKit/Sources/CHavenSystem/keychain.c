#include "CHavenSystem.h"

#include <TargetConditionals.h>

#if TARGET_OS_OSX

#include <Security/Security.h>

// Apple marks this function as deprecated and gives no other function that does the same for the
// keychain of the user.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

int haven_keychain_never_asks(void) {
    return (int)SecKeychainSetUserInteractionAllowed(false);
}

#pragma clang diagnostic pop

#endif
