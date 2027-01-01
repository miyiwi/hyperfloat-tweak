#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HFConfig.h"
#import "HFLog.h"
#import "HFTopBar.h"
#import "HFResizeHandle.h"
#import "HFChromeWindow.h"

extern void HFInstallCrashHandler(void);

/// Per-HudViewController state. The host keeps several HUD controllers alive
/// (main / group / arrow candidates), so each one gets its own chrome that is
/// shown only while its `hudView` is actually on screen and scaled.
@interface HFEntry : NSObject
@property (nonatomic, weak) UIViewController *hud;
@property (nonatomic, weak) UIView *hudView;     ///< HudViewController.hudView (scaled card canvas)
@property (nonatomic, weak) UIView *pv;          ///< model.presentationView when available
@property (nonatomic, strong) HFTopBar *bar;
@property (nonatomic, strong) HFResizeCorner *corner;
@property (nonatomic, weak) id actionTarget;
@property (nonatomic, assign) BOOL visible;
@property (nonatomic, assign) BOOL logged;
@property (nonatomic, assign) BOOL hookedSet;
@end
@implementation HFEntry
@end

static HFChromeWindow *gChrome;
static NSMutableArray<HFEntry *> *gEntries;
static BOOL gDumped;
static int gTreeDumps, gHudSets, gPVSets;
static CFAbsoluteTime gStartTime;

/// Dump live windows + all entries' hudView/model.presentationView state once.
static void HFDumpState(const char *why);

static void HFRefreshAll(void);

typedef struct { Class cls; SEL sel; IMP orig; BOOL own; } HFHookRec;
static HFHookRec gHooks[48];
static int gHookCount;
static IMP HFOrig(id obj, SEL sel);
static id HFVal(id obj, NSString *key);
static CGRect HFScreenRect(UIView *v);

static void hf_afterSetHudView(id self, SEL _cmd, id v) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, v);
    HFLog(@"setHudView %@", [v isKindOfClass:UIView.class] ? NSStringFromClass([v class]) : @"nil");
    HFRefreshAll();
    HFDumpState("setHudView");
}

static void hf_afterSetPV(id self, SEL _cmd, id v) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, v);
    HFLog(@"setPresentationView %@", [v isKindOfClass:UIView.class] ? NSStringFromClass([v class]) : @"nil");
    HFRefreshAll();
    HFDumpState("setPV");
}

static void hf_afterSetAppModel(id self, SEL _cmd, id m) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, m);
    HFLog(@"setAppModel %@", [m isKindOfClass:NSObject.class] ? NSStringFromClass([m class]) : @"nil");
    HFRefreshAll();
    HFDumpState("setAppModel");
}

static void hf_beforeCreatConstraints(id self, SEL _cmd) {
    HFLog(@"creatConstraints enter");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    HFDumpState("creatConstraints");
}

static void hf_showAnimation(id self, SEL _cmd, id completion) {
    HFLog(@"group showAnimation");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, completion);
    HFDumpState("showAnimation");
}

static void hf_dismissAnimation(id self, SEL _cmd, id completion) {
    HFLog(@"group dismissAnimation");
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, completion);
    HFDumpState("dismissAnimation");
}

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
        if (class_addMethod(cls, sel, replacement, types)) {
            gHooks[gHookCount++] = (HFHookRec){ cls, sel, superImp, NO };
            HFLog(@"hook(inherited) -[%s %s]", class_getName(cls), selName);
        }
    } else {
        HFLog(@"hook skip: -[%s %s]", class_getName(cls), selName);
    }
}

static IMP HFOrig(id obj, SEL sel) {
    for (int i = 0; i < gHookCount; i++)
        if (gHooks[i].sel == sel && object_getClass(obj) == gHooks[i].cls) return gHooks[i].orig;
    for (int i = 0; i < gHookCount; i++)
        if (gHooks[i].sel == sel && [obj isKindOfClass:gHooks[i].cls]) return gHooks[i].orig;
    return NULL;
}

static id HFVal(id obj, NSString *key) {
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
    HFLog(@"chrome win created level=%.0f", cw.windowLevel);
    return cw;
}

#pragma mark - Geometry

static CGRect HFScreenRect(UIView *v) {
    if (!v) return CGRectZero;
    // convertRect:toView:nil yields window coordinates (the screen for a
    // full-screen window) and includes the view's transform (host scales hudView).
    return [v convertRect:v.bounds toView:nil];
}

static BOOL HFIsShown(UIView *v) {
    if (!v || !v.window) return NO;
    UIWindow *w = v.window;
    if (w.hidden || w.alpha < 0.05) return NO;
    for (UIView *x = v; x && x != w; x = x.superview) {
        if (x.hidden || x.alpha < 0.05) return NO;
    }
    CGRect scr = w.windowScene ? w.windowScene.coordinateSpace.bounds : UIScreen.mainScreen.bounds;
    CGRect r = HFScreenRect(v);
    if (r.size.width < 40 || r.size.height < 40) return NO;
    if (!CGRectIntersectsRect(r, scr)) return NO;
    // Must be visibly smaller than the full screen (a floating window).
    if (r.size.width >= scr.size.width - 4 && r.size.height >= scr.size.height - 4) return NO;
    return YES;
}

static void HFApplyShadow(UIView *v) {
    if (!v) return;
    CALayer *l = v.layer;
    l.masksToBounds = NO;
    l.shadowColor = UIColor.blackColor.CGColor;
    l.shadowOpacity = HFShadowOpacity;
    l.shadowRadius = HFShadowRadius;
    l.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
    l.shadowPath = [UIBezierPath bezierPathWithRoundedRect:v.bounds cornerRadius:HFResizeArcCornerInset].CGPath;
    UIWindow *win = v.window;
    if (win) {
        CALayer *wl = win.layer;
        wl.masksToBounds = NO;
        wl.shadowColor = UIColor.blackColor.CGColor;
        wl.shadowOpacity = HFShadowOpacity;
        wl.shadowRadius = HFShadowRadius;
        wl.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
        wl.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(HFScreenRect(v), -2, -2) cornerRadius:HFResizeArcCornerInset + 2].CGPath;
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

static void HFDumpState(const char *why) {
    if (gTreeDumps >= 6) return;
    gTreeDumps++;
    HFLog(@"DUMP#%d %s", gTreeDumps, why);
    int n = 0;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if ([w isKindOfClass:HFChromeWindow.class]) continue;
        if (n++ > 4) break;
        HFLog(@" w %@ lv=%.0f f=%.0f,%.0f %.0fx%.0f", NSStringFromClass(w.class), w.windowLevel, w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height);
        int k = 0;
        for (UIView *s in w.subviews) {
            CGRect r = HFScreenRect(s);
            HFLog(@"   - %@ f=%.0f,%.0f %.0fx%.0f scr=%.0f,%.0f %.0fx%.0f", NSStringFromClass(s.class), s.frame.origin.x, s.frame.origin.y, s.frame.size.width, s.frame.size.height, r.origin.x, r.origin.y, r.size.width, r.size.height);
            if (++k >= 12) break;
        }
    }
    for (HFEntry *e in gEntries) {
        UIViewController *hud = e.hud;
        if (!hud) continue;
        UIView *hv = HFVal(hud, @"hudView");
        id model = HFVal(hud, @"appModel");
        id pv = model ? HFVal(model, @"presentationView") : nil;
        HFLog(@" e %p hv=%p(%@) m=%p pv=%p(%@)", hud, hv, [hv isKindOfClass:UIView.class] ? NSStringFromClass([hv class]) : @"-", model, pv, [pv isKindOfClass:UIView.class] ? NSStringFromClass([pv class]) : @"-");
        if ([hv isKindOfClass:UIView.class] && [pv isKindOfClass:UIView.class]) {
            UIView *h = hv, *p = pv;
            CGRect hr = HFScreenRect(h), pr = HFScreenRect(p);
            HFLog(@"    hv scr=%.0f,%.0f %.0fx%.0f tr=%@ a=%.2f hid=%d sup=%@", hr.origin.x, hr.origin.y, hr.size.width, hr.size.height, NSStringFromCGAffineTransform(h.transform), h.alpha, h.hidden, NSStringFromClass(h.superview.class));
            HFLog(@"    pv scr=%.0f,%.0f %.0fx%.0f tr=%@ a=%.2f hid=%d sup=%@", pr.origin.x, pr.origin.y, pr.size.width, pr.size.height, NSStringFromCGAffineTransform(p.transform), p.alpha, p.hidden, NSStringFromClass(p.superview.class));
        }
        if (e.bar) HFLog(@"    bar f=%.0f,%.0f %.0fx%.0f hid=%d", e.bar.frame.origin.x, e.bar.frame.origin.y, e.bar.frame.size.width, e.bar.frame.size.height, e.bar.hidden);
    }
}

static void HFCollectShown(UIView *v, int depth, UIView **best, CGFloat *bestArea) {
    if (!v || depth > 3) return;
    if (HFIsShown(v)) {
        CGRect r = HFScreenRect(v);
        CGFloat area = r.size.width * r.size.height;
        if (area > *bestArea) { *bestArea = area; *best = v; }
    }
    for (UIView *s in v.subviews) HFCollectShown(s, depth + 1, best, bestArea);
}

/// Find the view that visibly represents one floating card.
/// Disassembly of -[HudViewController moveApplicationModelToHudViewController:...]
/// shows: presentationView is added as a subview of hudView and transformed by
/// appScaleFor:.  So: prefer model.presentationView (its convertRect includes
/// the scale transform).  Fall back to the largest visible view inside the
/// HUD's view tree (hud.view / hudView descendants), which finds the scaled
/// card canvas even before appModel is bound.
static UIView *HFResolveAnchor(HFEntry *e, BOOL log) {
    UIViewController *hud = e.hud;
    UIView *pv = nil;
    id model = HFVal(hud, @"appModel");
    if (model) {
        id raw = HFVal(model, @"presentationView");
        if (![raw isKindOfClass:UIView.class]) @try { raw = [model valueForKey:@"_presentationView"]; } @catch (NSException *ex) {}
        if ([raw isKindOfClass:UIView.class]) pv = raw;
        if (log) HFLog(@"  model=%@ pv=%@", NSStringFromClass([model class]), pv ? NSStringFromClass(pv.class) : @"nil");
    }
    e.pv = pv;
    if (pv && HFIsShown(pv)) return pv;

    UIView *best = nil; CGFloat bestArea = 0;
    HFCollectShown(hud.view, 0, &best, &bestArea);
    if (best && log) HFLog(@"  anchor by scan=%@", NSStringFromClass(best.class));
    return best;
}

static void HFRefreshEntry(HFEntry *e) {
    UIViewController *hud = e.hud;
    if (!hud) return;
    BOOL firstTime = !e.logged;
    if (firstTime) e.logged = YES;
    UIView *anchor = HFResolveAnchor(e, firstTime && gChrome != nil);
    HFChromeWindow *cw = gChrome;
    BOOL vis = (anchor != nil) && (cw != nil) && HFIsShown(anchor);

    if (vis) {
        CGRect rect = HFScreenRect(anchor);
        if (firstTime) HFLog(@"HUD %p anchor=%@ r=%.0f,%.0f %.0fx%.0f", hud, NSStringFromClass(anchor.class), rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
        if (!e.bar) {
            e.bar = [[HFTopBar alloc] initWithHostWindow:anchor.window];
            [cw addSubview:e.bar];
        }
        if (!e.corner) {
            e.corner = [[HFResizeCorner alloc] initWithTargetView:anchor];
            [cw addSubview:e.corner];
        }
        e.bar.actionTarget = e.actionTarget;
        e.bar.hostView = anchor;
        e.corner.targetView = anchor;
        e.bar.hidden = NO;
        e.corner.hidden = NO;
        e.corner.userInteractionEnabled = YES;
        [e.bar layoutForCardRect:rect];
        [e.corner layoutForCardRect:rect];
        static const char *lastAnchorCls = NULL;
        const char *clsNow = class_getName([anchor class]);
        if (!e.visible || lastAnchorCls != clsNow) {
            HFApplyShadow(anchor);
            HFLog(@"SHOW %@ r=%.0f,%.0f %.0fx%.0f", NSStringFromClass(anchor.class), rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
            HFLog(@"  pill=%.0f,%.0f %.0fx%.0f arc=%.0f,%.0f %.0fx%.0f", e.bar.frame.origin.x, e.bar.frame.origin.y, e.bar.frame.size.width, e.bar.frame.size.height, e.corner.frame.origin.x, e.corner.frame.origin.y, e.corner.frame.size.width, e.corner.frame.size.height);
            if (!e.visible) {
                HFLog(@"  anchor=%@ f=%.0f,%.0f %.0fx%.0f tr=%@ a=%.2f", NSStringFromClass(anchor.class), anchor.frame.origin.x, anchor.frame.origin.y, anchor.frame.size.width, anchor.frame.size.height, NSStringFromCGAffineTransform(anchor.transform), anchor.alpha);
            }
            lastAnchorCls = clsNow;
        }
        e.visible = YES;
    } else {
        if (e.bar) { e.bar.hidden = YES; [e.bar dismissMenu]; }
        if (e.corner) { e.corner.hidden = YES; e.corner.userInteractionEnabled = NO; }
        if (e.visible) {
            HFLog(@"HIDE %@", NSStringFromClass(anchor.class));
            e.visible = NO;
        }
    }
}

static void HFRefreshAll(void) {
    if (!gEntries.count) return;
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
    HFRefreshEntry(HFEntryForHud(hud));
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
        Class grp = NSClassFromString(@"ApplicationGroupHudViewController");
        Class modelCls = NSClassFromString(@"ApplicationModel");
        if (hud) {
            HFHook(hud, "viewDidAppear:", (IMP)hf_viewDidAppear);
            HFHook(hud, "viewDidLayoutSubviews", (IMP)hf_layoutSubviews);
            HFHook(hud, "creatGestures", (IMP)hf_creatGestures);
            HFHook(hud, "moveTouchView:", (IMP)hf_moveTouchView);
            HFHook(hud, "updateAppTouchViewFor:", (IMP)hf_updateAppTouchViewFor);
            HFHook(hud, "minus:", (IMP)hf_minus);
            HFHook(hud, "close:", (IMP)hf_close);
            HFHook(hud, "setHudView:", (IMP)hf_afterSetHudView);
            HFHook(hud, "setAppModel:", (IMP)hf_afterSetAppModel);
        }
        if (grp) {
            HFHook(grp, "creatConstraints", (IMP)hf_beforeCreatConstraints);
            HFHook(grp, "showAnimationForCompletion:", (IMP)hf_showAnimation);
            HFHook(grp, "dismissAnimationForCompletion:", (IMP)hf_dismissAnimation);
        }
        if (modelCls) {
            HFHook(modelCls, "setPresentationView:", (IMP)hf_afterSetPV);
        }
        HFLogOverlaySetup();
        HFLog(@"hooks=%d hud=%d grp=%d model=%d", gHookCount, hud != nil, grp != nil, modelCls != nil);
        static NSTimer *timer;
        timer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *t) { HFRefreshAll(); }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        gStartTime = CFAbsoluteTimeGetCurrent();
    });
}
