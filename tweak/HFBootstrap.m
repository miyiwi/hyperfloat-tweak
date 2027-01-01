#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HFConfig.h"
#import "HFLog.h"
#import "HFTopBar.h"
#import "HFResizeHandle.h"

extern void HFInstallCrashHandler(void);

static char kHFChromeAttached;

/// Replace a method implementation and keep the original IMP.
typedef struct { Class cls; SEL sel; IMP imp; } HFHookRec;
static HFHookRec gHooks[32];
static int gHookCount;

static void HFHook(Class cls, const char *selName, IMP replacement) {
    SEL sel = sel_registerName(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { HFLog(@"-[%s %s] not found (skipped)", class_getName(cls), selName); return; }
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, replacement);
    gHooks[gHookCount++] = (HFHookRec){ cls, sel, orig };
    HFLog(@"hooked -[%s %s]", class_getName(cls), selName);
}

static IMP HFOrig(id obj, SEL sel) {
    for (int i = 0; i < gHookCount; i++) {
        if (gHooks[i].sel == sel && [obj isKindOfClass:gHooks[i].cls]) return gHooks[i].imp;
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

    [win addObserver:corner forKeyPath:@"bounds" options:NSKeyValueObservingOptionNew context:NULL];
    [win addObserver:bar forKeyPath:@"bounds" options:NSKeyValueObservingOptionNew context:NULL];

    HFLog(@"attach win=%@ frame=%@", NSStringFromClass(win.class), NSStringFromCGRect(win.frame));
}

#pragma mark - HudViewController hooks

static void hf_viewDidLoad(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL))o)(self, _cmd);
}

static void hf_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, BOOL))o)(self, _cmd, animated);
    UIView *v = [self view];
    UIWindow *w = v.window;
    HFLog(@"HudVC didAppear win=%@ frame=%@", NSStringFromClass(w.class), NSStringFromCGRect(w.frame));
    HFLogOverlaySetup();
    if (w) HFAttachChrome(w, self);
}

static void hf_layoutSubviews(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL))o)(self, _cmd);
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
        HFLog(@"layout win=%@ bounds=%.0fx%.0f center=%.0f,%.0f", NSStringFromClass(w.class), w.bounds.size.width, w.bounds.size.height, w.center.x, w.center.y);
    }
}

static void hf_creatGestures(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL))o)(self, _cmd);
    UIView *v = [self view];
    NSMutableString *classes = [NSMutableString string];
    for (UIGestureRecognizer *g in v.gestureRecognizers) {
        [classes appendFormat:@"%@ ", NSStringFromClass(g.class)];
    }
    HFLog(@"gestures=%lu %@", (unsigned long)v.gestureRecognizers.count, classes);
    // The view may not be in a window yet; try the key window as fallback.
    UIWindow *w = v.window ?: UIApplication.sharedApplication.keyWindow;
    if (w) HFAttachChrome(w, self);
}

static void hf_moveTouchView(id self, SEL _cmd, id gesture) {
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, gesture);
    static NSInteger lastState = -2;
    static __weak id lastGesture;
    NSInteger st = -1;
    if ([gesture isKindOfClass:UIGestureRecognizer.class]) st = [(UIGestureRecognizer *)gesture state];
    if (gesture != lastGesture || st != lastState) {
        lastGesture = gesture;
        lastState = st;
        HFLog(@"moveTouch %@ state=%ld", NSStringFromClass([gesture class]), (long)st);
    }
}

static void hf_updateAppTouchViewFor(id self, SEL _cmd, id arg) {
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, arg);
    static __weak id lastArg;
    if (arg == lastArg) return;
    lastArg = arg;
    UIView *v = nil;
    @try { v = [self valueForKey:@"appTouchView"]; } @catch (NSException *e) {}
    HFLog(@"updateTouch model=%@ view=%@ frame=%@ win=%@", NSStringFromClass([arg class]), NSStringFromClass(v.class), NSStringFromCGRect(v.frame), NSStringFromClass(v.window.class));
}

static void hf_minus(id self, SEL _cmd, id sender) {
    HFLog(@"HudVC minus sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_close(id self, SEL _cmd, id sender) {
    HFLog(@"HudVC close sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

#pragma mark - ApplicationHomeController hooks

static void hf_openMinusTableView(id self, SEL _cmd, id sender) {
    HFLog(@"Home openMinusTableView sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_closeMinusTableView(id self, SEL _cmd, id sender) {
    HFLog(@"Home closeMinusTableView");
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_openMinusEffectView(id self, SEL _cmd, id sender) {
    HFLog(@"Home openMinusEffectView sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

static void hf_closeMinusEffectView(id self, SEL _cmd, id sender) {
    HFLog(@"Home closeMinusEffectView");
    IMP o = HFOrig(self, _cmd);
    ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}

#pragma mark - entry

__attribute__((constructor)) static void HFInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        HFInstallCrashHandler();
        NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"";
        BOOL insideHost = [bid isEqualToString:@"com.thefool.TrollDualView"];
        HFLog(@"loaded bid=%@ inHost=%d", bid, insideHost);
        // Also loaded in other apps TrollFools may inject into; only act in host.
        if (!insideHost) return;
        HFLogOverlaySetup();

        Class hud = NSClassFromString(@"HudViewController");
        Class home = NSClassFromString(@"ApplicationHomeController");
        HFLog(@"classes hud=%d home=%d", hud != nil, home != nil);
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
    });
}
