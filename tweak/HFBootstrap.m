#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HFConfig.h"
#import "HFLog.h"
#import "HFTopBar.h"
#import "HFResizeHandle.h"

extern void HFInstallCrashHandler(void);

static char kHFChromeAttached;

/// One hook record: the class we patched, the selector, and the IMP to call
/// for the "original" behaviour.
typedef struct {
    Class cls;          ///< class the replacement was installed on
    SEL sel;
    IMP orig;           ///< original implementation (own, or inherited super IMP)
    BOOL own;           ///< YES when we replaced an existing own method
} HFHookRec;

static HFHookRec gHooks[48];
static int gHookCount;

/// Install a replacement for `selName` on `cls`.
///  * If `cls` implements the method itself, swap IMPs and remember the old IMP.
///  * If the method is only inherited, ADD an override to `cls` (never touching
///    the superclass!) and remember the superclass IMP as the original.
static void HFHook(Class cls, const char *selName, IMP replacement) {
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    Method own = class_getInstanceMethod(cls, sel);

    // Determine whether cls itself implements sel.
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    BOOL isOwn = NO;
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(list[i]) == sel) { isOwn = YES; break; }
    }
    free(list);

    if (isOwn) {
        IMP old = method_getImplementation(own);
        if (old == replacement) return;
        method_setImplementation(own, replacement);
        gHooks[gHookCount++] = (HFHookRec){ cls, sel, old, YES };
        HFLog(@"hook(own) -[%s %s]", class_getName(cls), selName);
    } else if (own) {
        // Inherited: add an override on cls only; super implementation is the original.
        IMP superImp = method_getImplementation(own);
        const char *types = method_getTypeEncoding(own);
        if (class_addMethod(cls, sel, replacement, types)) {
            gHooks[gHookCount++] = (HFHookRec){ cls, sel, superImp, NO };
            HFLog(@"hook(inherited) -[%s %s]", class_getName(cls), selName);
        }
    } else {
        HFLog(@"hook skip: -[%s %s] not found", class_getName(cls), selName);
    }
}

/// Original implementation for `sel` on the exact class of `obj`.
static IMP HFOrig(id obj, SEL sel) {
    for (int i = 0; i < gHookCount; i++) {
        if (gHooks[i].sel == sel && object_getClass(obj) == gHooks[i].cls) return gHooks[i].orig;
    }
    // fall back: any record for this sel where obj is a kind of the patched class
    for (int i = 0; i < gHookCount; i++) {
        if (gHooks[i].sel == sel && [obj isKindOfClass:gHooks[i].cls]) return gHooks[i].orig;
    }
    return NULL;
}

#pragma mark - Chrome attachment

static void HFAttachChrome(UIWindow *win, id actionTarget) {
    if (!win) return;
    if (objc_getAssociatedObject(win, &kHFChromeAttached)) return;
    objc_setAssociatedObject(win, &kHFChromeAttached, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    HFResizeCorner *corner = [[HFResizeCorner alloc] initWithHostWindow:win];
    corner.tag = 0x48464152;
    [win addSubview:corner];
    [corner layoutInHostBounds:win.bounds];

    HFTopBar *bar = [[HFTopBar alloc] initWithHostWindow:win];
    bar.actionTarget = actionTarget;
    bar.tag = 0x48465442;
    [win addSubview:bar];
    [bar layoutForWindowBounds:win.bounds];

    win.layer.shadowOpacity = HFShadowOpacity;
    win.layer.shadowRadius = HFShadowRadius;
    win.layer.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
    win.layer.shadowColor = UIColor.blackColor.CGColor;
    win.layer.masksToBounds = NO;

    HFLog(@"attach win=%@ frame=%@", NSStringFromClass(win.class), NSStringFromCGRect(win.frame));
}

#pragma mark - HudViewController hooks

static void hf_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, BOOL))o)(self, _cmd, animated);
    UIView *v = [self view];
    UIWindow *w = v.window;
    HFLog(@"didAppear win=%@ frame=%.0f,%.0f %.0fx%.0f", NSStringFromClass(w.class), w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height);
    HFLogOverlaySetup();
    if (w) HFAttachChrome(w, self);
}

static void hf_layoutSubviews(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    UIWindow *w = [self view].window;
    if (!w) return;
    for (UIView *v in w.subviews) {
        if ([v isKindOfClass:HFTopBar.class]) [(HFTopBar *)v layoutForWindowBounds:w.bounds];
        if ([v isKindOfClass:HFResizeCorner.class]) [(HFResizeCorner *)v layoutInHostBounds:w.bounds];
    }
    static NSInteger lastKey = -1;
    NSInteger key = (NSInteger)llround(w.bounds.size.width) * 10000 + (NSInteger)llround(w.bounds.size.height);
    if (key != lastKey) {
        lastKey = key;
        HFLog(@"layout win=%.0fx%.0f center=%.0f,%.0f", w.bounds.size.width, w.bounds.size.height, w.center.x, w.center.y);
    }
}

static void hf_creatGestures(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    UIView *v = [self view];
    NSMutableString *classes = [NSMutableString string];
    for (UIGestureRecognizer *g in v.gestureRecognizers) [classes appendFormat:@"%@ ", NSStringFromClass(g.class)];
    HFLog(@"gestures=%lu %@", (unsigned long)v.gestureRecognizers.count, classes);
    UIWindow *w = v.window ?: UIApplication.sharedApplication.keyWindow;
    if (w) HFAttachChrome(w, self);
}

static void hf_moveTouchView(id self, SEL _cmd, id gesture) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, gesture);
    static __weak id lastGesture;
    static NSInteger lastState = -2;
    NSInteger st = -1;
    if ([gesture isKindOfClass:UIGestureRecognizer.class]) st = [(UIGestureRecognizer *)gesture state];
    if (gesture != lastGesture || st != lastState) {
        lastGesture = gesture; lastState = st;
        HFLog(@"moveTouch %@ state=%ld", NSStringFromClass([gesture class]), (long)st);
    }
}

static void hf_updateAppTouchViewFor(id self, SEL _cmd, id arg) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, arg);
    static __weak id lastArg;
    if (arg == lastArg) return;
    lastArg = arg;
    UIView *v = nil;
    @try { v = [self valueForKey:@"appTouchView"]; } @catch (NSException *e) {}
    HFLog(@"updateTouch model=%@ view=%@ frame=%.0f,%.0f %.0fx%.0f", NSStringFromClass([arg class]), NSStringFromClass(v.class), v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height);
}

static void hf_minus(id self, SEL _cmd, id sender) {
    HFLog(@"minus sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_close(id self, SEL _cmd, id sender) {
    HFLog(@"close sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

#pragma mark - ApplicationHomeController hooks

static void hf_openMinusTableView(id self, SEL _cmd, id sender) {
    HFLog(@"Home openMinusTableView sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_closeMinusTableView(id self, SEL _cmd, id sender) {
    HFLog(@"Home closeMinusTableView");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_openMinusEffectView(id self, SEL _cmd, id sender) {
    HFLog(@"Home openMinusEffectView sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_closeMinusEffectView(id self, SEL _cmd, id sender) {
    HFLog(@"Home closeMinusEffectView");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

#pragma mark - entry

__attribute__((constructor)) static void HFInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        HFInstallCrashHandler();
        NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"";
        BOOL insideHost = [bid isEqualToString:@"com.thefool.TrollDualView"];
        NSLog(@"[HyperFloat] loaded bid=%@ inHost=%d", bid, insideHost);
        if (!insideHost) return;

        Class hud = NSClassFromString(@"HudViewController");
        Class home = NSClassFromString(@"ApplicationHomeController");
        if (hud) {
            HFHook(hud, "viewDidAppear:", (IMP)hf_viewDidAppear);
            HFHook(hud, "viewDidLayoutSubviews", (IMP)hf_layoutSubviews);
            HFHook(hud, "creatGestures", (IMP)hf_creatGestures);
            HFHook(hud, "moveTouchView:", (IMP)hf_moveTouchView);
            HFHook(hud, "updateAppTouchViewFor:", (IMP)hf_updateAppTouchViewFor);
            HFHook(hud, "minus:", (IMP)hf_minus);
            HFHook(hud, "close:", (IMP)hf_close);
        }
        if (home) {
            HFHook(home, "openMinusTableView:", (IMP)hf_openMinusTableView);
            HFHook(home, "closeMinusTableView:", (IMP)hf_closeMinusTableView);
            HFHook(home, "openMinusEffectView:", (IMP)hf_openMinusEffectView);
            HFHook(home, "closeMinusEffectView:", (IMP)hf_closeMinusEffectView);
        }
        // Log what we did (overlay becomes visible once the first log is queued).
        HFLogOverlaySetup();
        HFLog(@"hooks installed=%d hud=%d home=%d", gHookCount, hud != nil, home != nil);
    });
}
