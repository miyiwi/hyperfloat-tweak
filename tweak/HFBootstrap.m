#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HFConfig.h"
#import "HFLog.h"
#import "HFTopBar.h"
#import "HFResizeHandle.h"

extern void HFInstallCrashHandler(void);

/// One hook record: the class we patched, the selector, and the IMP to call
/// for the "original" behaviour.
typedef struct {
    Class cls;
    SEL sel;
    IMP orig;
    BOOL own;
} HFHookRec;
static HFHookRec gHooks[48];
static int gHookCount;

/// Install a replacement for `selName` on `cls` only. If `cls` implements it
/// itself we swap the IMP and keep the old one; if it is only inherited we add
/// an override to `cls` via class_addMethod (super implementation = original).
static void HFHook(Class cls, const char *selName, IMP replacement) {
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    Method own = class_getInstanceMethod(cls, sel);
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

static IMP HFOrig(id obj, SEL sel) {
    for (int i = 0; i < gHookCount; i++) {
        if (gHooks[i].sel == sel && object_getClass(obj) == gHooks[i].cls) return gHooks[i].orig;
    }
    for (int i = 0; i < gHookCount; i++) {
        if (gHooks[i].sel == sel && [obj isKindOfClass:gHooks[i].cls]) return gHooks[i].orig;
    }
    return NULL;
}

#pragma mark - Per-HUD chrome (inside the small window)

static char kHFShadowDone;

/// One attached HudViewController -> its top bar and corner arc, which are
/// subviews of [hud valueForKey:@"hudView"] (the actual small-window card).
@interface HFEntry : NSObject
@property (nonatomic, weak) UIViewController *hud;
@property (nonatomic, strong) HFTopBar *bar;
@property (nonatomic, strong) HFResizeCorner *corner;
@property (nonatomic, assign) CGSize lastSize;
@end
@implementation HFEntry
@end

static NSMutableArray<HFEntry *> *gEntries;

/// Shadow: IDENTICAL to the second build (v0.1.1). Applied once per host
/// window layer, WITHOUT shadowPath, so Core Animation derives the shadow from
/// the composited alpha silhouette (every rounded small window gets its own).
static void hf_applyWindowShadow(UIWindow *win) {
    if (!win) return;
    if (objc_getAssociatedObject(win, &kHFShadowDone)) return;
    objc_setAssociatedObject(win, &kHFShadowDone, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    win.layer.shadowOpacity = HFShadowOpacity;
    win.layer.shadowRadius = HFShadowRadius;
    win.layer.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
    win.layer.shadowColor = UIColor.blackColor.CGColor;
    win.layer.masksToBounds = NO;
}

static UIView *hf_hudViewOf(UIViewController *hud) {
    UIView *v = nil;
    @try { v = [hud valueForKey:@"hudView"]; } @catch (NSException *e) { v = nil; }
    return [v isKindOfClass:UIView.class] ? v : nil;
}

static HFEntry *hf_entryFor(UIViewController *hud) {
    if (!gEntries) gEntries = [NSMutableArray array];
    for (HFEntry *e in gEntries) if (e.hud == hud) return e;
    HFEntry *e = [[HFEntry alloc] init];
    e.hud = hud;
    [gEntries addObject:e];
    return e;
}

static void hf_layoutEntry(HFEntry *e) {
    UIView *card = e.bar.cardView ?: e.corner.cardView;
    if (!card) return;
    [e.bar layoutForCardBounds:card.bounds];
    [e.corner layoutForCardBounds:card.bounds];
    [card bringSubviewToFront:e.bar];
    [card bringSubviewToFront:e.corner];
    e.lastSize = card.bounds.size;
}

/// YES when our two controls are already the top-most subviews of `card`.
/// Reading `subviews` is side-effect free; calling bringSubviewToFront:
/// unconditionally would dirty the card's layout on every tick.
static BOOL hf_chromeOnTop(UIView *card, HFEntry *e) {
    NSArray<UIView *> *subs = card.subviews;
    NSUInteger n = subs.count;
    if (n < 2) return NO;
    UIView *last = subs[n - 1];
    UIView *prev = subs[n - 2];
    return (last == e.bar && prev == e.corner) || (last == e.corner && prev == e.bar);
}

/// Attach (or re-attach) our two controls inside the card's own hudView so
/// they scale/move with the small window and sit above its content.
static void hf_attachHud(UIViewController *hud, id actionTarget) {
    if (!hud) return;
    UIWindow *win = [hud isViewLoaded] ? hud.view.window : nil;
    if (win) hf_applyWindowShadow(win);

    UIView *card = hf_hudViewOf(hud);
    if (!card) return;

    HFEntry *e = hf_entryFor(hud);
    if (e.bar && e.bar.superview == card && e.corner.superview == card) {
        // Already attached. Only touch subviews when the card size changed;
        // re-laying out on every callback would dirty layout and can loop.
        if (!CGSizeEqualToSize(e.lastSize, card.bounds.size)) {
            hf_layoutEntry(e);
        } else if (!hf_chromeOnTop(card, e)) {
            [card bringSubviewToFront:e.bar];
            [card bringSubviewToFront:e.corner];
        }
        return;
    }

    BOOL first = (e.bar == nil);
    if (!e.bar) {
        e.bar = [[HFTopBar alloc] initWithFrame:CGRectZero];
        e.bar.actionTarget = actionTarget ?: hud;
        e.bar.tag = 0x48465442;
    }
    if (!e.corner) {
        e.corner = [[HFResizeCorner alloc] init];
        e.corner.tag = 0x48464152;
    }
    // hudView was recreated (or first attach): move both controls onto the
    // current card.
    [e.bar removeFromSuperview];
    [e.corner removeFromSuperview];
    e.bar.cardView = card;
    e.corner.cardView = card;
    [card addSubview:e.bar];
    [card addSubview:e.corner];
    e.lastSize = CGSizeZero;
    hf_layoutEntry(e);
    if (first) {
        HFLog(@"attach hudView=%@ b=%.0fx%.0f f=%.0f,%.0f tr=%@", NSStringFromClass(card.class), card.bounds.size.width, card.bounds.size.height, card.frame.origin.x, card.frame.origin.y, NSStringFromCGAffineTransform(card.transform));
    }
}

/// 20 Hz housekeeping: follows the card's bounds (host resizes the small
/// window with Auto Layout / transforms) and keeps our controls on top of the
/// hosted presentation view that the host may add later.
static void hf_tick(void) {
    @try {
    for (HFEntry *e in [gEntries copy]) {
        UIViewController *hud = e.hud;
        if (!hud) {
            [e.bar removeFromSuperview];
            [e.corner removeFromSuperview];
            [gEntries removeObject:e];
            continue;
        }
        UIView *card = hf_hudViewOf(hud);
        if (!card) continue;
        if (e.bar.cardView != card || e.bar.superview != card || e.corner.superview != card) {
            // hudView was recreated: attach again to the new card.
            hf_attachHud(hud, hud);
            continue;
        }
        if (!CGSizeEqualToSize(card.bounds.size, e.lastSize)) {
            hf_layoutEntry(e);
        } else if (!hf_chromeOnTop(card, e)) {
            [card bringSubviewToFront:e.bar];
            [card bringSubviewToFront:e.corner];
        }
    }
    } @catch (NSException *ex) {
        NSLog(@"[HyperFloat] hf_tick exception: %@", ex);
    }
}

#pragma mark - HudViewController hooks

static void hf_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, BOOL))o)(self, _cmd, animated);
    // All chrome work is optional; never let an exception escape into the host.
    @try {
        HFLogOverlaySetup();
        hf_attachHud((UIViewController *)self, self);
    } @catch (NSException *e) {
        NSLog(@"[HyperFloat] hf_viewDidAppear exception: %@", e);
    }
}

static void hf_creatGestures(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    @try { hf_attachHud((UIViewController *)self, self); } @catch (NSException *e) { NSLog(@"[HyperFloat] attach exception: %@", e); }
}

static void hf_setHudView(id self, SEL _cmd, id v) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, v);
    @try { hf_attachHud((UIViewController *)self, self); } @catch (NSException *e) { NSLog(@"[HyperFloat] attach exception: %@", e); }
}

static void hf_updateAppTouchViewFor(id self, SEL _cmd, id arg) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, arg);
    @try { hf_attachHud((UIViewController *)self, self); } @catch (NSException *e) { NSLog(@"[HyperFloat] attach exception: %@", e); }
}

static void hf_moveTouchView(id self, SEL _cmd, id gesture) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, gesture);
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
        if (hud) {
            HFHook(hud, "viewDidAppear:", (IMP)hf_viewDidAppear);
            HFHook(hud, "creatGestures", (IMP)hf_creatGestures);
            HFHook(hud, "setHudView:", (IMP)hf_setHudView);
            HFHook(hud, "updateAppTouchViewFor:", (IMP)hf_updateAppTouchViewFor);
            HFHook(hud, "moveTouchView:", (IMP)hf_moveTouchView);
            HFHook(hud, "minus:", (IMP)hf_minus);
            HFHook(hud, "close:", (IMP)hf_close);
        }
        HFLogOverlaySetup();
        HFLog(@"hooks=%d hud=%d", gHookCount, hud != nil);
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *t) { hf_tick(); }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    });
}
