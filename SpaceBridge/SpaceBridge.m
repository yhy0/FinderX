#import "SpaceBridge.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <string.h>
#import <stdlib.h>

static Class FXWindowMoveClass(void) {
    @autoreleasepool {
        // This class is unavailable on some macOS versions. Never fall back
        // to Dock injection, changing SIP, guessing unexported addresses, or
        // altering the workspace itself. Only a user-requested window moves.
        Class operationClass = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
        if (!operationClass) {
            static void *library;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY); });
            if (!library) return Nil;
            operationClass = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
        }
        if (!operationClass) return Nil;
        SEL initializer = NSSelectorFromString(@"initWithWindows:spaceID:");
        SEL performSelector = NSSelectorFromString(@"performWithWMBridgeDelegate");
        Method constructor = class_getInstanceMethod(operationClass, initializer);
        Method action = class_getInstanceMethod(operationClass, performSelector);
        if (!constructor || !action || method_getNumberOfArguments(constructor) != 4 || method_getNumberOfArguments(action) != 2) return Nil;
        char *returnType = method_copyReturnType(constructor);
        char *windowsType = method_copyArgumentType(constructor, 2);
        char *spaceType = method_copyArgumentType(constructor, 3);
        char *actionType = method_copyReturnType(action);
        bool typesMatch = returnType && returnType[0] == '@' && windowsType && windowsType[0] == '@' &&
                          spaceType && strcmp(spaceType, "Q") == 0 && actionType && strcmp(actionType, "v") == 0;
        free(returnType); free(windowsType); free(spaceType); free(actionType);
        return typesMatch ? operationClass : Nil;
    }
}

bool FinderXSupportsWindowSpaceMove(void) { return FXWindowMoveClass() != Nil; }

bool FinderXRequestWindowSpaceMove(uint32_t windowID, uint64_t spaceID) {
    if (!windowID || !spaceID) return false;
    @autoreleasepool {
        Class operationClass = FXWindowMoveClass();
        if (!operationClass) return false;
        SEL initializer = NSSelectorFromString(@"initWithWindows:spaceID:");
        SEL performSelector = NSSelectorFromString(@"performWithWMBridgeDelegate");
        @try {
            id operation = ((id (*)(id, SEL, id, uint64_t))objc_msgSend)([operationClass alloc], initializer, @[@(windowID)], spaceID);
            if (!operation) return false;
            ((void (*)(id, SEL))objc_msgSend)(operation, performSelector);
#if !__has_feature(objc_arc)
            [operation release];
#endif
            return true;
        } @catch (NSException *exception) {
            // A changed Objective-C contract is an unsupported version.
            return false;
        }
    }
}

typedef uint32_t (*FXConnection)(void);
typedef int32_t (*FXAssign)(uint32_t, pid_t, uint64_t);
static FXConnection FXGetConnection;
static FXAssign FXAssignProcess;
static void FXResolveProcessAssignment(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (!library) return;
        FXGetConnection = (FXConnection)dlsym(library, "SLSMainConnectionID");
        FXAssignProcess = (FXAssign)dlsym(library, "SLSProcessAssignToSpace");
    });
}
bool FinderXSupportsProcessSpaceAssignment(void) {
    FXResolveProcessAssignment();
    return FXGetConnection && FXAssignProcess;
}
int32_t FinderXAssignProcessToSpace(pid_t pid, uint64_t spaceID) {
    if (pid <= 0 || !spaceID || !FinderXSupportsProcessSpaceAssignment()) return -1;
    uint32_t connection = FXGetConnection();
    return connection ? FXAssignProcess(connection, pid, spaceID) : -1;
}
