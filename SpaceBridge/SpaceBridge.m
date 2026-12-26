#import "SpaceBridge.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <string.h>
#import <stdlib.h>

bool FinderXRequestWindowSpaceMove(uint32_t windowID, uint64_t spaceID) {
    if (!windowID || !spaceID) return false;
    @autoreleasepool {
        // This class is unavailable on some macOS versions. Never fall back
        // to Dock injection, changing SIP, guessing unexported addresses, or
        // altering the workspace itself. Only a user-requested window moves.
        Class operationClass = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
        if (!operationClass) {
            static void *library;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY); });
            if (!library) return false;
            operationClass = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
        }
        if (!operationClass) return false;
        SEL initializer = NSSelectorFromString(@"initWithWindows:spaceID:");
        SEL performSelector = NSSelectorFromString(@"performWithWMBridgeDelegate");
        Method constructor = class_getInstanceMethod(operationClass, initializer);
        Method action = class_getInstanceMethod(operationClass, performSelector);
        if (!constructor || !action || method_getNumberOfArguments(constructor) != 4 || method_getNumberOfArguments(action) != 2) return false;
        char *returnType = method_copyReturnType(constructor);
        char *windowsType = method_copyArgumentType(constructor, 2);
        char *spaceType = method_copyArgumentType(constructor, 3);
        char *actionType = method_copyReturnType(action);
        bool typesMatch = returnType && returnType[0] == '@' && windowsType && windowsType[0] == '@' &&
                          spaceType && strcmp(spaceType, "Q") == 0 && actionType && strcmp(actionType, "v") == 0;
        free(returnType); free(windowsType); free(spaceType); free(actionType);
        if (!typesMatch) return false;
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
