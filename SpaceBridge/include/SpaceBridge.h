#ifndef FINDERX_SPACE_BRIDGE_H
#define FINDERX_SPACE_BRIDGE_H
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Requests a single WindowServer window move through the optional native
/// asynchronous bridge. True means dispatched, not that the move completed.
/// The caller must validate identity/source/destination and verify membership.
bool FinderXSupportsWindowSpaceMove(void);
bool FinderXRequestWindowSpaceMove(uint32_t windowID, uint64_t spaceID);
/// The process-wide API is older than the single-window bridge and is
/// resolved at runtime. A zero result means accepted, not yet verified.
bool FinderXSupportsProcessSpaceAssignment(void);
int32_t FinderXAssignProcessToSpace(pid_t pid, uint64_t spaceID);
#ifdef __cplusplus
}
#endif
#endif
