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
@property (nonatomic, weak) UIView *card;
@property (nonatomic, strong) HFTopBar *bar;
@property (nonatomic, strong) HFResizeCorner *corner;
@property (nonatomic, assign) BOOL visible;
@property (nonatomic, assign) BOOL logged;
@property (nonatomic, assign) BOOL hideReasonLogged;
@end
@implementation HFEntry
@end

static HFChromeWindow *gChrome;
static NSMutableArray<HFEntry *> *gEntries;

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

#pragma mark - Card resolution

/// Pick the view that actually shows the floating card.
/// `hud.view` is the positioned container the host moves around (it reports
/// the real on-screen rect such as 276,448 138x298).  The KVC subviews
/// (`hudView`, `appTouchView`) are laid out in the card's unscaled 430x932
/// design space before presentation, so they are NOT reliable for placement.
static UIView *HFResolveCard(UIViewController *hud, BOOL log) {
    UIView *root = nil;
    @try { root = hud.view; } @catch (NSException *e) { root = nil; }
    if (root) {
        if (log) {
            CGRect s = [root convertRect:root.bounds toView:nil];
            HFLog(@"card=hud.view f=%.0f,%.0f %.0fx%.0f scr=%.0f,%.0f %.0fx%.0f hid=%d clip=%d", root.frame.origin.x, root.frame.origin.y, root.frame.size.width, root.frame.size.height, s.origin.x, s.origin.y, s.size.width, s.size.height, root.hidden, root.clipsToBounds);
        }
        return root;
    }
    return nil;
}

/// Gate chrome on the card's real on-screen state.  Returns NO while the host
/// is still constructing the HUD (window nil / off-screen / layout not ready).
static BOOL HFIsCardVisible(UIView *card) {
    if (!card || !card.window) return NO;
    UIWindow *w = card.window;
    if (w.hidden || w.alpha < 0.05) return NO;
    for (UIView *v = card; v && v != w; v = v.superview) {
        if (v.hidden || v.alpha < 0.05) return NO;
    }
    // Use screen coordinates (toView:nil), the same space the host reports the
    // card in (e.g. 276,448 138x298 on a 414x896 screen).
    CGRect r = [card convertRect:card.bounds toView:nil];
    CGRect scr = w.windowScene ? w.windowScene.coordinateSpace.bounds : UIScreen.mainScreen.bounds;
    if (r.size.width < 20 || r.size.height < 20) return NO;
    if (!CGRectIntersectsRect(r, scr)) return NO;
    // A card that covers the whole screen is the launcher itself, not a popup.
    if (r.size.width >= scr.size.width - 1 && r.size.height >= scr.size.height - 1) return NO;
    return YES;
}

/// One-line description of why the visibility gate rejected the card.
static NSString *HFVisibilityReason(UIView *card) {
    if (!card) return @"no card";
    UIWindow *w = card.window;
    if (!w) return @"window=nil";
    if (w.hidden) return @"win.hidden";
    if (w.alpha < 0.05) return [NSString stringWithFormat:@"win.alpha=%.2f", w.alpha];
    for (UIView *v = card; v && v != w; v = v.superview) {
        if (v.hidden) return [NSString stringWithFormat:@"%@ hidden", NSStringFromClass(v.class)];
        if (v.alpha < 0.05) return [NSString stringWithFormat:@"%@ alpha=%.2f", NSStringFromClass(v.class), v.alpha];
    }
    CGRect r = [card convertRect:card.bounds toView:nil];
    return [NSString stringWithFormat:@"rect=%.0f,%.0f %.0fx%.0f", r.origin.x, r.origin.y, r.size.width, r.size.height];
}

static void HFApplyShadow(UIView *card) {
    if (!card) return;
    // 1) The card's own layer: harmless when the host clips, visible when not.
    CALayer *l = card.layer;
    l.shadowColor = UIColor.blackColor.CGColor;
    l.shadowOpacity = HFShadowOpacity;
    l.shadowRadius = HFShadowRadius;
    l.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
    l.shadowPath = [UIBezierPath bezierPathWithRoundedRect:card.bounds cornerRadius:HFResizeArcCornerInset].CGPath;
    // 2) The window that composites the floating cards: this is what gave a
    //    visible drop shadow in the first builds.
    UIWindow *win = card.window;
    if (win) {
        CALayer *wl = win.layer;
        wl.shadowColor = UIColor.blackColor.CGColor;
        wl.shadowOpacity = HFShadowOpacity;
        wl.shadowRadius = HFShadowRadius;
        wl.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
        wl.masksToBounds = NO;
        // A blurred soft shadow under the card rect (window coordinates).
        CGRect r = [card convertRect:card.bounds toView:nil];
        wl.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(r, -2, -2) cornerRadius:HFResizeArcCornerInset + 2].CGPath;
    }
}

#pragma mark - Entries

static HFEntry *HFEntryForHud(UIViewController *hud) {
    if (!gEntries) gEntries = [NSMutableArray array];
    for (HFEntry *e in gEntries) if (e.hud == hud) return e;
    HFEntry *e = [[HFEntry alloc] init];
    e.hud = hud;
    [gEntries addObject:e];
    return e;
}

static void HFRefreshEntry(HFEntry *e) {
    UIViewController *hud = e.hud;
    if (!hud) return;
    if (!e.card) {
        e.card = HFResolveCard(hud, !e.logged);
        e.logged = YES;
    }
    UIView *card = e.card;
    HFChromeWindow *cw = gChrome;
    BOOL vis = HFIsCardVisible(card);

    if (vis && cw) {
        // Screen coordinates == chrome window coordinates (both full-screen, origin 0,0).
        CGRect rect = [card convertRect:card.bounds toView:nil];
        if (!e.bar) {
            e.bar = [[HFTopBar alloc] initWithHostWindow:card.window];
            e.bar.actionTarget = hud;
            [cw addSubview:e.bar];
        }
        if (!e.corner) {
            e.corner = [[HFResizeCorner alloc] initWithTargetView:card];
            [cw addSubview:e.corner];
        }
        e.bar.hidden = NO;
        e.corner.hidden = NO;
        e.corner.userInteractionEnabled = YES;
        e.bar.hostView = card;
        e.corner.targetView = card;
        [e.bar layoutForCardRect:rect];
        [e.corner layoutForCardRect:rect];
        if (!e.visible) {
            HFApplyShadow(card);
            HFLog(@"SHOW %@ card=%.0f,%.0f %.0fx%.0f pill=%.0f,%.0f %.0fx%.0f arc=%.0f,%.0f %.0fx%.0f",
                   NSStringFromClass(card.class), rect.origin.x, rect.origin.y, rect.size.width, rect.size.height,
                   e.bar.frame.origin.x, e.bar.frame.origin.y, e.bar.frame.size.width, e.bar.frame.size.height,
                   e.corner.frame.origin.x, e.corner.frame.origin.y, e.corner.frame.size.width, e.corner.frame.size.height);
            UIWindow *w = card.window;
            HFLog(@"  win=%@ wh=%d wa=%.1f lvl=%.0f key=%d scene=%ld", NSStringFromClass(w.class), w.hidden, w.alpha, w.windowLevel, w.isKeyWindow, (long)(w.windowScene.activationState));
        }
        e.visible = YES;
    } else {
        if (e.bar) { e.bar.hidden = YES; [e.bar dismissMenu]; }
        if (e.corner) { e.corner.hidden = YES; e.corner.userInteractionEnabled = NO; }
        if (e.visible) {
            HFLog(@"HIDE %@", NSStringFromClass(card.class));
            e.visible = NO;
        }
        // Explain once why the gate is closed, so a black-box run is diagnosable.
        if (!e.hideReasonLogged) {
            e.hideReasonLogged = YES;
            HFLog(@"gate(%p): %@", hud, HFVisibilityReason(card));
        }
        return;
    }
    e.hideReasonLogged = NO;
}

static void HFRefreshAll(BOOL logInitial) {
    if (!gEntries.count) return;
    for (HFEntry *e in [gEntries copy]) {
        if (!e.hud) {
            // The floating window controller went away: drop its chrome.
            if (e.bar) { [e.bar dismissMenu]; [e.bar removeFromSuperview]; }
            if (e.corner) [e.corner removeFromSuperview];
            [gEntries removeObject:e];
            continue;
        }
        HFRefreshEntry(e);
    }
}

static void HFAttach(UIViewController *hud, const char *who) {
    if (!hud) return;
    HFEnsureChrome();
    HFEntry *e = HFEntryForHud(hud);
    HFRefreshEntry(e);
}

#pragma mark - HudViewController hooks

static void hf_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    static dispatch_once_t once;
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, BOOL))o)(self, _cmd, animated);
    dispatch_once(&once, ^{ HFLogOverlaySetup(); });
    HFLog(@"didAppear hud=%p", self);
    HFAttach((UIViewController *)self, "didAppear");
}

static void hf_layoutSubviews(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    HFRefreshAll(NO);
}

static void hf_creatGestures(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    HFAttach((UIViewController *)self, "gestures");
}

static void hf_moveTouchView(id self, SEL _cmd, id gesture) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, gesture);
    HFRefreshAll(NO);
}

static void hf_updateAppTouchViewFor(id self, SEL _cmd, id arg) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, arg);
    HFRefreshAll(NO);
}

static void hf_minus(id self, SEL _cmd, id sender) {
    HFLog(@"minus sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
    HFRefreshAll(NO);
}

static void hf_close(id self, SEL _cmd, id sender) {
    HFLog(@"close sender=%@", NSStringFromClass([sender class]));
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, sender);
    HFRefreshAll(NO);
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
        // Follow every live HUD card; hide chrome whenever a card is not on screen.
        static NSTimer *timer;
        timer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *t) { HFRefreshAll(NO); }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    });
}
