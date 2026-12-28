#include "CHavenSystem.h"

#if TARGET_OS_OSX

bool haven_message_is_from(xpc_object_t message, const char *signing_identifier) {
    xpc_peer_requirement_t requirement = xpc_peer_requirement_create_team_identity(signing_identifier, NULL);
    if (requirement == NULL) {
        return false;
    }
    bool matches = xpc_peer_requirement_match_received_message(requirement, message, NULL);
    xpc_release(requirement);
    return matches;
}

#endif
