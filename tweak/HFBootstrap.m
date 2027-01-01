#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HFConfig.h"
#import "HFLog.h"
#import "HFTopBar.h"
#import "HFResizeHandle.h"
#import "HFChromeWindow.h"

extern void HFInstallCrashHandler(void);

static HFChromeWindow *gChrome;
static __weak UIView *gCard;       ///< the visual floating card used for geometry
/// Strong references: these views are owned by the chrome window once added,
/// but must stay alive across creation statements too.
static HFTopBar *gBar;
static HFResizeCorner *gCorner;
static __weak UIViewController *gHud;

typedef struct { Class cls; SEL sel; IMP orig; BOOL own; } HFHookRec;
static HFHookRec gHooks[48];
static int gHookCount;

/// Add or replace `selName` on `cls` only. Inherited methods are overridden on
/// `cls` via class_addMethod; the superclass is never modified.
static void HFHook(Class cls, const char *selName, IMP replacement) {
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    Method own = class_getInstanceMethod(cls, sel);
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    BOOL isOwn = NO;
    for (unsigned int i = 0; i < n; i++) if (method_getName(list[i]) == sel) { isOwn = YES; break; }
    free(list);
    if (isOwn) {
        IMP old = method_getImplementation(own);
        if (old == replacement) return;
        method_setImplementation(own, replacement);
        gHooks[gHookCount++] = (HFHookRec){ cls, sel, old, YES };
        HFLog(@"hook(own) -[%s %s]", class_getName(cls), selName);
    } else if (own) {
        IMP superImp = method_getImplementation(own);
        const char *types = method_getTypeEncoding(own);
        if (class_addMethod(cls, sel, replacement, types))
            gHooks[gHookCount++] = (HFHookRec){ cls, sel, superImp, NO };
    } else {
        HFLog(@"hook skip: -[%s %s] not found", class_getName(cls), selName);
    }
}

static IMP HFOrig(id obj, SEL sel) {
    for (int i = 0; i < gHookCount; i++)
        if (gHooks[i].sel == sel && object_getClass(obj) == gHooks[i].cls) return gHooks[i].orig;
    for (int i = 0; i < gHookCount; i++)
        if (gHooks[i].sel == sel && [obj isKindOfClass:gHooks[i].cls]) return gHooks[i].orig;
    return NULL;
}

#pragma mark - Scene detection / logging

static UIWindow *HFHostWindow(void) {
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if ([w isKindOfClass:HFChromeWindow.class]) continue;
        if (w.windowScene && !w.hidden) return w;
    }
    return nil;
}

static HFChromeWindow *HFEnsureChrome(void) {
    if (gChrome) return gChrome;
    UIWindow *host = HFHostWindow();
    if (!host) { HFLog(@"no host window yet"); return nil; }
    HFChromeWindow *cw = [[HFChromeWindow alloc] initWithWindowScene:host.windowScene];
    cw.rootViewController = [[UIViewController alloc] init];
    cw.rootViewController.view.backgroundColor = UIColor.clearColor;
    cw.rootViewController.view.userInteractionEnabled = NO;
    cw.backgroundColor = UIColor.clearColor;
    cw.opaque = NO;
    cw.hidden = NO;
    cw.windowLevel = UIWindowLevelAlert + 10.0;
    cw.frame = host.windowScene.coordinateSpace.bounds;
    gChrome = cw;
    HFLog(@"chrome win created level=%.0f size=%.0fx%.0f", cw.windowLevel, cw.frame.size.width, cw.frame.size.height);
    return cw;
}

static void HFLogWindows(void) {
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if ([w isKindOfClass:HFChromeWindow.class]) continue;
        HFLog(@"win %@ lvl=%.0f f=%.0f,%.0f %.0fx%.0f hidden=%d alpha=%.1f root=%@", NSStringFromClass(w.class), w.windowLevel, w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height, w.isHidden, w.alpha, NSStringFromClass(w.rootViewController.class));
    }
}

static void HFLogView(NSString *prefix, UIView *v) {
    if (!v) { HFLog(@"%@ nil", prefix); return; }
    CGRect s = [v convertRect:v.bounds toView:nil];
    HFLog(@"%@ %@ f=%.0f,%.0f %.0fx%.0f scr=%.0f,%.0f %.0fx%.0f hid=%d a=%.2f clip=%d", prefix, NSStringFromClass(v.class),
          v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height,
          s.origin.x, s.origin.y, s.size.width, s.size.height, v.hidden, v.alpha, v.clipsToBounds);
}

/// Pick the visually meaningful card view out of the HudViewController.
static UIView *HFResolveCard(UIViewController *hud, BOOL log) {
    NSArray<NSString *> *keys = @[@"hudView", @"appTouchView", @"effectView"];
    UIView *best = nil;
    for (NSString *k in keys) {
        SEL getter = NSSelectorFromString(k);
        if (![hud respondsToSelector:getter]) { if (log) HFLog(@"kvc %@: no getter", k); continue; }
        UIView *v = nil;
        @try { v = [hud performSelector:getter]; } @catch (NSException *e) { v = nil; }
        if (![v isKindOfClass:UIView.class]) { if (log) HFLog(@"kvc %@: not a view", k); continue; }
        if (log) HFLogView([NSString stringWithFormat:@"kvc %@", k], v);
        if (!best) {
            CGRect s = [v convertRect:v.bounds toView:nil];
            if (s.size.width > 1 && s.size.height > 1) best = v;
        }
    }
    if (!best) {
        UIView *root = hud.view;
        if (log) HFLogView(@"fallback hud.view", root);
        best = root;
    }
    return best;
}

#pragma mark - Shadow

static void HFApplyShadow(UIView *card) {
    if (!card) return;
    // Put the shadow on the card's own layer with an explicit rounded path; if
    // the card clips, also try its superview so something gets the depth.
    CALayer *l = card.layer;
    CGFloat radius = HFResizeArcCornerInset;
    l.masksToBounds = NO;
    l.shadowColor = UIColor.blackColor.CGColor;
    l.shadowOpacity = HFShadowOpacity;
    l.shadowRadius = HFShadowRadius;
    l.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:card.bounds cornerRadius:radius];
    l.shadowPath = p.CGPath;
    UIView *sup = card.superview;
    if (sup && sup != card.window) {
        sup.layer.shadowOpacity = HFShadowOpacity;
        sup.layer.shadowRadius = HFShadowRadius;
        sup.layer.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
        sup.layer.shadowColor = UIColor.blackColor.CGColor;
        sup.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:sup.bounds cornerRadius:radius].CGPath;
    }
    UIWindow *win = card.window;
    if (win) {
        win.layer.shadowOpacity = HFShadowOpacity;
        win.layer.shadowRadius = HFShadowRadius;
        win.layer.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
        win.layer.shadowColor = UIColor.blackColor.CGColor;
        win.layer.masksToBounds = NO;
    }
    HFLog(@"shadow card=%@ op=%.2f r=%.0f mask=%d sup=%@", NSStringFromClass(card.class), l.shadowOpacity, l.shadowRadius, l.masksToBounds, NSStringFromClass(sup.class));
}

#pragma mark - Layout

static void HFLayoutChrome(BOOL verbose) {
    UIView *card = gCard;
    HFChromeWindow *cw = gChrome;
    if (!cw || !card || !card.window) return;
    CGRect rect = [card convertRect:card.bounds toView:nil];
    if (rect.size.width < 1.0 || rect.size.height < 1.0) return;

    if (!gBar) {
        gBar = [[HFTopBar alloc] initWithHostWindow:card.window];
        [cw addSubview:gBar];
    }
    if (!gCorner) {
        gCorner = [[HFResizeCorner alloc] initWithTargetView:card];
        [cw addSubview:gCorner];
    }
    gBar.hostView = card;
    gCorner.targetView = card;
    [gBar layoutForCardRect:rect];
    [gCorner layoutForCardRect:rect];

    if (verbose) {
        HFLog(@"layout card=%.0f,%.0f %.0fx%.0f cls=%@", rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, NSStringFromClass(card.class));
        HFLog(@"  pill=%.0f,%.0f %.0fx%.0f arc=%.0f,%.0f %.0fx%.0f", gBar.frame.origin.x, gBar.frame.origin.y, gBar.frame.size.width, gBar.frame.size.height, gCorner.frame.origin.x, gCorner.frame.origin.y, gCorner.frame.size.width, gCorner.frame.size.height);
        HFLog(@"  barSuper=%@ arcSuper=%@ cwSuper=%d", NSStringFromClass(gBar.superview.class), NSStringFromClass(gCorner.superview.class), gBar.superview == cw && gCorner.superview == cw);
    }
}

static void HFAttach(UIViewController *hud, const char *who, BOOL logTree) {
    if (!hud) return;
    gHud = hud;
    if (logTree) {
        HFLog(@"--- windows ---");
        HFLogWindows();
        HFLog(@"--- hud.view ---");
        HFLogView(@"view", hud.view);
        if (logTree && hud.view.subviews.count) {
            NSMutableString *s = [NSMutableString string];
            for (UIView *sub in hud.view.subviews) [s appendFormat:@"%@(%.0f,%.0f %.0fx%.0f) ", NSStringFromClass(sub.class), sub.frame.origin.x, sub.frame.origin.y, sub.frame.size.width, sub.frame.size.height];
            HFLog(@"view.subviews: %@", s);
        }
    }
    UIView *card = HFResolveCard(hud, logTree);
    if (!card) return;
    // same card: just refresh; different card: repoint controls
    gCard = card;
    if (!HFEnsureChrome()) return;
    HFApplyShadow(card);
    HFLayoutChrome(YES);
    HFLog(@"attach(%s) card=%@", who, NSStringFromClass(card.class));
}

#pragma mark - HudViewController hooks

static void hf_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    static dispatch_once_t once;
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, BOOL))o)(self, _cmd, animated);
    dispatch_once(&once, ^{ HFLogOverlaySetup(); });
    HFLog(@"didAppear");
    HFAttach((UIViewController *)self, "didAppear", YES);
}

static void hf_layoutSubviews(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    HFLayoutChrome(NO);
}

static void hf_creatGestures(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    HFLog(@"creatGestures");
    HFAttach((UIViewController *)self, "gestures", NO);
}

static void hf_moveTouchView(id self, SEL _cmd, id gesture) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, gesture);
    HFLayoutChrome(NO);
}

static void hf_updateAppTouchViewFor(id self, SEL _cmd, id arg) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, arg);
    static __weak id lastArg;
    if (arg != lastArg) { lastArg = arg; HFLog(@"updateAppTouchViewFor arg=%@", NSStringFromClass([arg class])); }
    HFLayoutChrome(NO);
}

static void hf_minus(id self, SEL _cmd, id sender) {
    HFLog(@"minus sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
    HFLayoutChrome(NO);
}

static void hf_close(id self, SEL _cmd, id sender) {
    HFLog(@"close sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
    HFLayoutChrome(YES);
}

#pragma mark - ApplicationHomeController hooks (logging only for now)

static void hf_openMinusTableView(id self, SEL _cmd, id sender) {
    HFLog(@"Home openMinusTableView");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}
static void hf_closeMinusTableView(id self, SEL _cmd, id sender) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}
static void hf_openMinusEffectView(id self, SEL _cmd, id sender) {
    HFLog(@"Home openMinusEffectView");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
}
static void hf_closeMinusEffectView(id self, SEL _cmd, id sender) {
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
        HFLogOverlaySetup();
        HFLog(@"hooks=%d hud=%d home=%d", gHookCount, hud != nil, home != nil);
        // Follow the card while the host moves/resizes it on its own.
        static NSTimer *timer;
        timer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *t) { HFLayoutChrome(NO); }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    });
}
