#import "Shim.h"
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>

static Class OCTBItemClass(void) {
    return NSClassFromString(@"NSTouchBarItem");
}

static BOOL OCTBCallClassSelector(Class cls, SEL sel, id __unsafe_unretained * _Nullable args, NSUInteger count) {
    if (cls == Nil || ![cls respondsToSelector:sel]) return NO;
    @try {
        NSMethodSignature *sig = [cls methodSignatureForSelector:sel];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = cls;
        inv.selector = sel;
        for (NSUInteger i = 0; i < count; i++) {
            id arg = args[i];
            [inv setArgument:&arg atIndex:(NSInteger)(i + 2)];
        }
        [inv invoke];
        return YES;
    } @catch (NSException *e) {
        NSLog(@"[OpenCodeTouchBar] %@ 失败: %@", NSStringFromSelector(sel), e);
        return NO;
    } @catch (...) {
        return NO;
    }
}

BOOL OCTBHasSystemTrayAPI(void) {
    Class cls = OCTBItemClass();
    return cls != Nil && [cls respondsToSelector:NSSelectorFromString(@"addSystemTrayItem:")];
}

BOOL OCTBAddSystemTrayItem(id item) {
    Class cls = OCTBItemClass();
    if (cls == Nil || item == nil) return NO;
    if (![item isKindOfClass:[NSTouchBarItem class]]) return NO;
    id __unsafe_unretained args[1] = { item };
    return OCTBCallClassSelector(cls, NSSelectorFromString(@"addSystemTrayItem:"), args, 1);
}

BOOL OCTBRemoveSystemTrayItem(id item) {
    Class cls = OCTBItemClass();
    if (cls == Nil || item == nil) return NO;
    if (![item isKindOfClass:[NSTouchBarItem class]]) return NO;
    id __unsafe_unretained args[1] = { item };
    return OCTBCallClassSelector(cls, NSSelectorFromString(@"removeSystemTrayItem:"), args, 1);
}

BOOL OCTBSetControlStripPresence(NSString *identifier, BOOL present) {
    if (identifier.length == 0) return NO;
    void *handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
                          RTLD_LAZY | RTLD_LOCAL);
    if (handle == NULL) return NO;
    typedef void (*PresenceFn)(NSString *, BOOL);
    PresenceFn fn = (PresenceFn)dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier");
    if (fn == NULL) return NO;
    BOOL ok = NO;
    @try {
        fn(identifier, present);
        ok = YES;
    } @catch (...) {
        ok = NO;
    }
    return ok;
}

BOOL OCTBPresentSystemModalTouchBar(id touchBar, NSInteger placement, NSString *trayItemIdentifier) {
    Class cls = NSClassFromString(@"NSTouchBar");
    if (cls == Nil || touchBar == nil || trayItemIdentifier.length == 0) return NO;

    SEL sel = NSSelectorFromString(@"presentSystemModalTouchBar:placement:systemTrayItemIdentifier:");
    if (![cls respondsToSelector:sel]) {
        // 老系统回退
        sel = NSSelectorFromString(@"presentSystemModalTouchBar:systemTrayItemIdentifier:");
        if (![cls respondsToSelector:sel]) return NO;
        id __unsafe_unretained args[2] = { touchBar, trayItemIdentifier };
        return OCTBCallClassSelector(cls, sel, args, 2);
    }

    @try {
        NSMethodSignature *sig = [cls methodSignatureForSelector:sel];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = cls;
        inv.selector = sel;
        id bar = touchBar;
        NSInteger place = placement;
        id identifier = trayItemIdentifier;
        [inv setArgument:&bar atIndex:2];
        [inv setArgument:&place atIndex:3];
        [inv setArgument:&identifier atIndex:4];
        [inv invoke];
        return YES;
    } @catch (NSException *e) {
        NSLog(@"[OpenCodeTouchBar] presentSystemModalTouchBar 失败: %@", e);
        return NO;
    } @catch (...) {
        return NO;
    }
}

BOOL OCTBMinimizeSystemModalTouchBar(id touchBar) {
    Class cls = NSClassFromString(@"NSTouchBar");
    if (cls == Nil || touchBar == nil) return NO;
    SEL sel = NSSelectorFromString(@"minimizeSystemModalTouchBar:");
    id __unsafe_unretained args[1] = { touchBar };
    return OCTBCallClassSelector(cls, sel, args, 1);
}

BOOL OCTBSetSystemModalCloseBox(BOOL shows) {
    void *handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
                          RTLD_LAZY | RTLD_LOCAL);
    if (handle == NULL) return NO;
    typedef void (*CloseBoxFn)(BOOL);
    CloseBoxFn fn = (CloseBoxFn)dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost");
    if (fn == NULL) return NO;
    @try {
        fn(shows);
        return YES;
    } @catch (...) {
        return NO;
    }
}

#pragma mark - 屏幕亮度（DisplayServices）

static void *OCTBDisplayServicesHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                        RTLD_LAZY | RTLD_LOCAL);
    });
    return handle;
}

typedef int32_t (*OCTBGetBrightnessFn)(CGDirectDisplayID, float *);
typedef int32_t (*OCTBSetBrightnessFn)(CGDirectDisplayID, float);

BOOL OCTBHasDisplayBrightnessAPI(void) {
    void *handle = OCTBDisplayServicesHandle();
    if (handle == NULL) return NO;
    return dlsym(handle, "DisplayServicesGetBrightness") != NULL
        && dlsym(handle, "DisplayServicesSetBrightness") != NULL;
}

float OCTBGetDisplayBrightness(void) {
    void *handle = OCTBDisplayServicesHandle();
    if (handle == NULL) return -1;
    OCTBGetBrightnessFn fn = (OCTBGetBrightnessFn)dlsym(handle, "DisplayServicesGetBrightness");
    if (fn == NULL) return -1;
    float value = -1;
    @try {
        if (fn(CGMainDisplayID(), &value) != 0) return -1;
    } @catch (...) {
        return -1;
    }
    return value;
}

BOOL OCTBSetDisplayBrightness(float value) {
    void *handle = OCTBDisplayServicesHandle();
    if (handle == NULL) return NO;
    OCTBSetBrightnessFn fn = (OCTBSetBrightnessFn)dlsym(handle, "DisplayServicesSetBrightness");
    if (fn == NULL) return NO;
    float clamped = fmaxf(0.0f, fminf(1.0f, value));
    @try {
        return fn(CGMainDisplayID(), clamped) == 0;
    } @catch (...) {
        return NO;
    }
}

#pragma mark - 键盘背光（CoreBrightness）

/// 私有类 KeyboardBrightnessClient 的编译期声明，只用于让 objc_msgSend 拿到正确 ABI。
@interface OCTBKeyboardBrightnessClientProxy : NSObject
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs;
- (float)brightnessForKeyboard:(unsigned long long)keyboardID;
- (BOOL)setBrightness:(float)brightness forKeyboard:(unsigned long long)keyboardID;
@end

static OCTBKeyboardBrightnessClientProxy *OCTBKeyboardBrightnessClient(void) {
    static OCTBKeyboardBrightnessClientProxy *client = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
               RTLD_LAZY | RTLD_LOCAL);
        Class cls = NSClassFromString(@"KeyboardBrightnessClient");
        if (cls != Nil) {
            client = (OCTBKeyboardBrightnessClientProxy *)[[cls alloc] init];
        }
    });
    return client;
}

static BOOL OCTBKeyboardBacklightID(unsigned long long *outID) {
    OCTBKeyboardBrightnessClientProxy *client = OCTBKeyboardBrightnessClient();
    if (client == nil) return NO;
    if (![client respondsToSelector:NSSelectorFromString(@"copyKeyboardBacklightIDs")]) return NO;
    NSArray<NSNumber *> *ids = nil;
    @try {
        ids = [client copyKeyboardBacklightIDs];
    } @catch (...) {
        return NO;
    }
    if (![ids isKindOfClass:[NSArray class]] || ids.count == 0) return NO;
    id first = ids.firstObject;
    if (![first isKindOfClass:[NSNumber class]]) return NO;
    if (outID != NULL) *outID = [first unsignedLongLongValue];
    return YES;
}

BOOL OCTBHasKeyboardBrightnessAPI(void) {
    OCTBKeyboardBrightnessClientProxy *client = OCTBKeyboardBrightnessClient();
    if (client == nil) return NO;
    if (![client respondsToSelector:NSSelectorFromString(@"brightnessForKeyboard:")]) return NO;
    if (![client respondsToSelector:NSSelectorFromString(@"setBrightness:forKeyboard:")]) return NO;
    return OCTBKeyboardBacklightID(NULL);
}

float OCTBGetKeyboardBrightness(void) {
    OCTBKeyboardBrightnessClientProxy *client = OCTBKeyboardBrightnessClient();
    if (client == nil) return -1;
    unsigned long long keyboardID = 0;
    if (!OCTBKeyboardBacklightID(&keyboardID)) return -1;
    @try {
        return [client brightnessForKeyboard:keyboardID];
    } @catch (...) {
        return -1;
    }
}

BOOL OCTBSetKeyboardBrightness(float value) {
    OCTBKeyboardBrightnessClientProxy *client = OCTBKeyboardBrightnessClient();
    if (client == nil) return NO;
    unsigned long long keyboardID = 0;
    if (!OCTBKeyboardBacklightID(&keyboardID)) return NO;
    float clamped = fmaxf(0.0f, fminf(1.0f, value));
    @try {
        return [client setBrightness:clamped forKeyboard:keyboardID];
    } @catch (...) {
        return NO;
    }
}
