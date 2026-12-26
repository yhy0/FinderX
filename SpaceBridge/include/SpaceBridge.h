#ifndef FINDERX_SPACE_BRIDGE_H
#define FINDERX_SPACE_BRIDGE_H
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Requests a single WindowServer window move through the optional native
/// asynchronous bridge. True means dispatched, not that the move completed.
/// The caller must validate identity/source/destination and verify membership.
bool FinderXRequestWindowSpaceMove(uint32_t windowID, uint64_t spaceID);
#ifdef __cplusplus
}
#endif
#endif
