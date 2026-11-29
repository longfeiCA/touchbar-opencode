#import "Shim.h"
#import <AppKit/AppKit.h>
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
