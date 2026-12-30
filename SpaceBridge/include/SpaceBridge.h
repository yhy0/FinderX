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
/// 使用 Objective-C @try/@catch 隔离私有 KVC 属性写入，防止系统行为变更抛出未捕获 NSException。
bool FinderXSafeSetKVCInt(const void *object, const char *key, int64_t value);
bool FinderXSafeSetKVCObject(const void *object, const char *key, const void *value);
/// 校验方法签名并通过 Objective-C @try/@catch 维持非激活窗口液态玻璃的活跃渲染外观，替代 Swift 裸函数指针强转。
void FinderXKeepActiveGlassAppearance(const void *window);
#ifdef __cplusplus
}
#endif
#endif
