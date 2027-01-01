#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HFConfig.h"
#import "HFLog.h"
#import "HFTopBar.h"
#import "HFResizeHandle.h"
#import "HFChromeWindow.h"

extern void HFInstallCrashHandler(void);

@interface HFEntry : NSObject
@property (nonatomic, weak) UIViewController *hud;
@property (nonatomic, weak) id model;          ///< ApplicationModel bound to this HUD
@property (nonatomic, weak) UIView *pv;        ///< model.presentationView: real app surface
@property (nonatomic, strong) HFTopBar *bar;
@property (nonatomic, strong) HFResizeCorner *corner;
@property (nonatomic, weak) id actionTarget;
@property (nonatomic, assign) BOOL visible;
@property (nonatomic, assign) BOOL dumpedHud;
@property (nonatomic, assign) BOOL dumpedModel;
@end
@implementation HFEntry
@end

static HFChromeWindow *gChrome;
static NSMutableArray<HFEntry *> *gEntries;
static BOOL gTreeDumped;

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

/// Read an ivar by name directly (KVC throws / returns nil for some private classes).
static id HFIvar(id obj, const char *name) {
    if (!obj) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return nil;
    return object_getIvar(obj, iv);
}

static id HFKV(id obj, NSString *key) {
    if (!obj) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

#pragma mark - Chrome window

static HFChromeWindow *HFEnsureChrome(void) {
    if (gChrome) return gChrome;
    UIWindow *host = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if ([w isKindOfClass:HFChromeWindow.class]) continue;
        if (w.windowScene) { host = w; break; }
    }
    if (!host) return nil;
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

#pragma mark - Describe views

static CGRect HFScreenRect(UIView *v) {
    if (!v) return CGRectZero;
    return [v convertRect:v.bounds toView:nil];
}

static NSString *HFVDesc(UIView *v) {
    if (!v) return @"nil";
    CGRect r = HFScreenRect(v);
    return [NSString stringWithFormat:@"%@ f=%.0f,%.0f %.0fx%.0f scr=%.0f,%.0f %.0fx%.0f a=%.2f h=%d", NSStringFromClass(v.class), v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height, r.origin.x, r.origin.y, r.size.width, r.size.height, v.alpha, v.hidden];
}

static BOOL HFIsViewShown(UIView *v) {
    if (!v || !v.window) return NO;
    UIWindow *w = v.window;
    if (w.hidden || w.alpha < 0.05) return NO;
    for (UIView *x = v; x && x != w; x = x.superview) {
        if (x.hidden || x.alpha < 0.05) return NO;
    }
    CGRect r = HFScreenRect(v);
    CGRect scr = w.windowScene ? w.windowScene.coordinateSpace.bounds : UIScreen.mainScreen.bounds;
    if (r.size.width < 20 || r.size.height < 20) return NO;
    if (!CGRectIntersectsRect(r, scr)) return NO;
    if (r.size.width >= scr.size.width - 1 && r.size.height >= scr.size.height - 1) return NO;
    return YES;
}

/// Walk the host window tree looking for candidate app-surface views.
static void HFScanTree(UIView *v, int depth, int maxDepth, int *budget) {
    if (!v || depth > maxDepth || *budget <= 0) return;
    (*budget)--;
    if (depth > 0 && depth <= 4) {
        NSString *cls = NSStringFromClass(v.class);
        BOOL interesting = [cls containsString:@"FB"] || [cls containsString:@"Scene"] || [cls containsString:@"Presentation"] || [cls containsString:@"Hud"] || [cls containsString:@"Host"] || v.subviews.count == 0;
        if (interesting) HFLog(@" tree %@", HFVDesc(v));
    }
    for (UIView *s in v.subviews) HFScanTree(s, depth + 1, maxDepth, budget);
}

static void HFOneTimeTreeDump(void) {
    if (gTreeDumped) return;
    gTreeDumped = YES;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if ([w isKindOfClass:HFChromeWindow.class]) continue;
        HFLog(@"win %@", HFVDesc(w));
        if (w.subviews.count == 0) continue;
        int budget = 60;
        HFScanTree(w, 1, 8, &budget);
    }
}

#pragma mark - Shadow

static void HFApplyShadow(UIView *card) {
    if (!card) return;
    CALayer *l = card.layer;
    l.masksToBounds = NO;
    l.shadowColor = UIColor.blackColor.CGColor;
    l.shadowOpacity = HFShadowOpacity;
    l.shadowRadius = HFShadowRadius;
    l.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
    l.shadowPath = [UIBezierPath bezierPathWithRoundedRect:card.bounds cornerRadius:HFResizeArcCornerInset].CGPath;
    UIWindow *win = card.window;
    if (win) {
        CALayer *wl = win.layer;
        wl.masksToBounds = NO;
        wl.shadowColor = UIColor.blackColor.CGColor;
        wl.shadowOpacity = HFShadowOpacity;
        wl.shadowRadius = HFShadowRadius;
        wl.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
        wl.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(HFScreenRect(card), -2, -2) cornerRadius:HFResizeArcCornerInset + 2].CGPath;
    }
}

#pragma mark - Entries

static HFEntry *HFEntryForHud(UIViewController *hud) {
    if (!gEntries) gEntries = [NSMutableArray array];
    for (HFEntry *e in gEntries) if (e.hud == hud) return e;
    HFEntry *e = [[HFEntry alloc] init];
    e.hud = hud;
    e.actionTarget = hud;
    [gEntries addObject:e];
    return e;
}

static void HFRefreshEntry(HFEntry *e) {
    UIViewController *hud = e.hud;
    if (!hud) return;

    // Bind the model as soon as the HUD gets one (it is nil for pre-created HUDs).
    id model = e.model;
    if (!model) {
        model = HFIvar(hud, "_appModel");
        if (!model) model = HFKV(hud, @"appModel");
        if (model) e.model = model;
    }
    if (model && !e.dumpedModel) {
        e.dumpedModel = YES;
        HFLog(@"MODEL %@ hud=%p", NSStringFromClass([model class]), hud);
        id mpv = HFIvar(model, "_presentationView");
        HFLog(@" m.pv %@", HFVDesc(mpv));
        HFLog(@" m.presenter %@", HFIvar(model, "_presenter") ? NSStringFromClass([HFIvar(model, "_presenter") class]) : @"nil");
        HFLog(@" m.hud %@", HFVDesc(HFIvar(model, "_hudViewController")));
    }
    // presentationView may be created after the model appears; read it live.
    UIView *pv = nil;
    if (model) {
        id raw = HFIvar(model, "_presentationView");
        if (![raw isKindOfClass:UIView.class]) raw = HFKV(model, @"presentationView");
        if ([raw isKindOfClass:UIView.class]) pv = raw;
    }
    e.pv = pv;

    HFChromeWindow *cw = gChrome;
    BOOL vis = HFIsViewShown(pv) && cw != nil;

    if (vis) {
        CGRect rect = HFScreenRect(pv);
        if (!e.bar) {
            e.bar = [[HFTopBar alloc] initWithHostWindow:pv.window];
            [cw addSubview:e.bar];
        }
        if (!e.corner) {
            e.corner = [[HFResizeCorner alloc] initWithTargetView:pv];
            [cw addSubview:e.corner];
        }
        e.bar.actionTarget = e.actionTarget;
        e.bar.hostView = pv;
        e.corner.targetView = pv;
        e.bar.hidden = NO;
        e.corner.hidden = NO;
        e.corner.userInteractionEnabled = YES;
        [e.bar layoutForCardRect:rect];
        [e.corner layoutForCardRect:rect];
        if (!e.visible) {
            HFApplyShadow(pv);
            HFLog(@"SHOW %@ r=%.0f,%.0f %.0fx%.0f", NSStringFromClass(pv.class), rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
            HFLog(@"  pill=%.0f,%.0f %.0fx%.0f arc=%.0f,%.0f %.0fx%.0f", e.bar.frame.origin.x, e.bar.frame.origin.y, e.bar.frame.size.width, e.bar.frame.size.height, e.corner.frame.origin.x, e.corner.frame.origin.y, e.corner.frame.size.width, e.corner.frame.size.height);
            UIWindow *w = pv.window;
            HFLog(@"  pv.parent=%@ pv.win=%@ hid=%d a=%.1f lv=%.0f", NSStringFromClass(pv.superview.class), NSStringFromClass(w.class), w.hidden, w.alpha, w.windowLevel);
        }
        e.visible = YES;
    } else {
        if (e.bar) { e.bar.hidden = YES; [e.bar dismissMenu]; }
        if (e.corner) { e.corner.hidden = YES; e.corner.userInteractionEnabled = NO; }
        if (e.visible) {
            HFLog(@"HIDE %@", NSStringFromClass(pv.class));
            e.visible = NO;
        }
    }
}

static void HFRefreshAll(void) {
    if (!gEntries.count) return;
    // Dump the host view tree only when a HUD has a bound model but no usable
    // presentationView (i.e. when we actually need to locate the app surface),
    // or as a last resort after 6 seconds. This keeps the overlay readable
    // during normal operation.
    static CFAbsoluteTime t0;
    if (!t0) t0 = CFAbsoluteTimeGetCurrent();
    if (!gTreeDumped) {
        BOOL need = NO;
        for (HFEntry *e in gEntries) {
            if (e.visible) { need = NO; break; }
            if (e.model && !e.pv) need = YES;
        }
        if (need || CFAbsoluteTimeGetCurrent() - t0 > 6.0) HFOneTimeTreeDump();
    }
    for (HFEntry *e in [gEntries copy]) {
        if (!e.hud) {
            if (e.bar) { [e.bar dismissMenu]; [e.bar removeFromSuperview]; }
            if (e.corner) [e.corner removeFromSuperview];
            [gEntries removeObject:e];
            continue;
        }
        HFRefreshEntry(e);
    }
}

static void HFAttach(UIViewController *hud) {
    if (!hud) return;
    HFEnsureChrome();
    HFEntry *e = HFEntryForHud(hud);
    if (!e.dumpedHud && !gEntries.count) {}
    HFRefreshEntry(e);
}

#pragma mark - HudViewController hooks

static void hf_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    static dispatch_once_t once;
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, BOOL))o)(self, _cmd, animated);
    dispatch_once(&once, ^{ HFLogOverlaySetup(); });
    HFAttach((UIViewController *)self);
}

static void hf_layoutSubviews(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    HFRefreshAll();
}

static void hf_creatGestures(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    HFAttach((UIViewController *)self);
}

static void hf_moveTouchView(id self, SEL _cmd, id gesture) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, gesture);
    HFRefreshAll();
}

static void hf_updateAppTouchViewFor(id self, SEL _cmd, id arg) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, arg);
    static __weak id lastArg;
    if (arg && arg != lastArg) {
        lastArg = arg;
        HFLog(@"updateTouch arg=%@ hud=%p", NSStringFromClass([arg class]), (__bridge void *)self);
    }
    HFRefreshAll();
}

static void hf_minus(id self, SEL _cmd, id sender) {
    HFLog(@"minus");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
    HFRefreshAll();
}

static void hf_close(id self, SEL _cmd, id sender) {
    HFLog(@"close");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
    HFRefreshAll();
}

#pragma mark - ApplicationHomeController hooks (logging only)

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
        static NSTimer *timer;
        timer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *t) { HFRefreshAll(); }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    });
}
