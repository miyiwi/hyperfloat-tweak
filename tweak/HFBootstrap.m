#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "HFConfig.h"
#import "HFLog.h"
#import "HFTopBar.h"
#import "HFResizeHandle.h"

extern void HFInstallCrashHandler(void);

static char kHFChromeAttached;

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

#pragma mark - Chrome on the card view

static void HFLogViewTree(UIView *v, int depth, int maxDepth) {
    if (!v || depth > maxDepth) return;
    HFLog(@"[HF] %@ f=%.0f,%.0f %.0fx%.0f tag=%ld", NSStringFromClass(v.class), v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height, (long)v.tag);
    for (UIView *s in v.subviews) {
        if (depth + 1 <= maxDepth) HFLog(@"[HF]  %@ f=%.0f,%.0f %.0fx%.0f", NSStringFromClass(s.class), s.frame.origin.x, s.frame.origin.y, s.frame.size.width, s.frame.size.height);
    }
}

static void HFAttachChromeToCard(UIView *card, id actionTarget, const char *who) {
    if (!card) return;
    if (objc_getAssociatedObject(card, &kHFChromeAttached)) return;
    objc_setAssociatedObject(card, &kHFChromeAttached, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    HFTopBar *bar = [[HFTopBar alloc] initWithHostWindow:nil];
    bar.actionTarget = actionTarget;
    bar.hostView = card;
    bar.tag = 0x48465442;
    bar.userInteractionEnabled = YES;
    [card addSubview:bar];

    HFResizeCorner *corner = [[HFResizeCorner alloc] initWithTargetView:card];
    corner.tag = 0x48464152;
    [card addSubview:corner];

    // Shadow on the card itself.
    card.layer.shadowOpacity = HFShadowOpacity;
    card.layer.shadowRadius = HFShadowRadius;
    card.layer.shadowOffset = CGSizeMake(0, HFShadowOffsetY);
    card.layer.shadowColor = UIColor.blackColor.CGColor;
    card.layer.masksToBounds = NO;

    [bar layoutForWindowBounds:card.bounds];
    [corner layoutInHostBounds:card.bounds];

    HFLog(@"attach(%s) card=%@ f=%.0f,%.0f %.0fx%.0f win=%@", who, NSStringFromClass(card.class), card.frame.origin.x, card.frame.origin.y, card.frame.size.width, card.frame.size.height, NSStringFromClass(card.window.class));
}

static void HFSyncChrome(UIView *card) {
    for (UIView *v in card.subviews) {
        if ([v isKindOfClass:HFTopBar.class]) [(HFTopBar *)v layoutForWindowBounds:card.bounds];
        if ([v isKindOfClass:HFResizeCorner.class]) [(HFResizeCorner *)v layoutInHostBounds:card.bounds];
    }
}

#pragma mark - HudViewController hooks

static void hf_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, BOOL))o)(self, _cmd, animated);
    UIView *card = [self view];
    HFLog(@"didAppear view=%@ f=%.0f,%.0f %.0fx%.0f", NSStringFromClass(card.class), card.frame.origin.x, card.frame.origin.y, card.frame.size.width, card.frame.size.height);
    HFLogViewTree(card, 0, 2);
    HFLogOverlaySetup();
    HFAttachChromeToCard(card, self, "didAppear");
}

static void hf_layoutSubviews(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    UIView *card = [self view];
    HFSyncChrome(card);
    static NSInteger lastKey = -1;
    NSInteger key = (NSInteger)llround(card.bounds.size.width) * 10000 + (NSInteger)llround(card.bounds.size.height);
    if (key != lastKey) {
        lastKey = key;
        HFLog(@"layout view=%@ b=%.0fx%.0f f=%.0f,%.0f", NSStringFromClass(card.class), card.bounds.size.width, card.bounds.size.height, card.frame.origin.x, card.frame.origin.y);
    }
}

static void hf_creatGestures(id self, SEL _cmd) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL))o)(self, _cmd);
    UIView *card = [self view];
    NSMutableString *classes = [NSMutableString string];
    for (UIGestureRecognizer *g in card.gestureRecognizers) [classes appendFormat:@"%@ ", NSStringFromClass(g.class)];
    HFLog(@"gestures=%lu %@", (unsigned long)card.gestureRecognizers.count, classes);
    HFAttachChromeToCard(card, self, "gestures");
}

static void hf_moveTouchView(id self, SEL _cmd, id gesture) {
    IMP o = HFOrig(self, _cmd);
    if (o) ((void(*)(id, SEL, id))o)(self, _cmd, gesture);
    static __weak id lastGesture;
    static NSInteger lastState = -2;
    NSInteger st = [gesture isKindOfClass:UIGestureRecognizer.class] ? [(UIGestureRecognizer *)gesture state] : -1;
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
    HFLog(@"touchView model=%@ view=%@ f=%.0f,%.0f %.0fx%.0f", NSStringFromClass([arg class]), NSStringFromClass(v.class), v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height);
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

#pragma mark - ApplicationHomeController hooks (logging only for now)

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
        HFLogOverlaySetup();
        HFLog(@"hooks=%d hud=%d home=%d", gHookCount, hud != nil, home != nil);
    });
}
