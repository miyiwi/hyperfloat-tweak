#import "HFTopBar.h"
#import "HFConfig.h"
#import "HFLog.h"
#import <objc/message.h>
#import <objc/runtime.h>

static const NSInteger kHFMenuPanelTag = 0x48464D01;
static const NSInteger kHFMenuShadeTag = 0x48464D03;

/// Convert a point from the given window's coordinate space to screen space.
static inline CGPoint HFConvertToScreen(UIWindow *win, CGPoint p) {
    return [win convertPoint:p toWindow:nil];
}

@implementation HFTopBar {
    __weak UIWindow *_hostWindow;
    UIPanGestureRecognizer *_pan;
    UITapGestureRecognizer *_tap;
    CGPoint _grabCenter;      ///< window center before the drag, screen space
    CGPoint _panStartScreen;  ///< finger position before the drag, screen space
    BOOL _menuOpen;
}

- (instancetype)initWithHostWindow:(UIWindow *)window {
    if ((self = [super initWithFrame:CGRectZero])) {
        _hostWindow = window;
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:HFBarAlpha];
        self.layer.cornerRadius = HFBarHeight / 2.0;
        self.layer.masksToBounds = YES;
        self.userInteractionEnabled = YES;
        self.accessibilityLabel = @"HyperFloat top bar";

        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        _pan.maximumNumberOfTouches = 1;
        _pan.minimumNumberOfTouches = 1;
        [self addGestureRecognizer:_pan];

        _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        _tap.numberOfTapsRequired = 1;
        [_tap requireGestureRecognizerToFail:_pan];
        [self addGestureRecognizer:_tap];
    }
    return self;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (object == _hostWindow && [keyPath isEqualToString:@"bounds"]) {
        [self layoutForWindowBounds:_hostWindow.bounds];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (void)layoutForWindowBounds:(CGRect)bounds {
    CGFloat w = bounds.size.width;
    CGFloat pillW = MAX(HFBarMinWidth, w * HFBarWidthFraction);
    pillW = MIN(pillW, MAX(HFBarMinWidth, w - 24.0));
    CGFloat x = bounds.origin.x + (w - pillW) / 2.0;
    CGFloat y = bounds.origin.y + HFBarTopInset;
    self.frame = CGRectMake(x, y, pillW, HFBarHeight);
    self.layer.cornerRadius = HFBarHeight / 2.0;
}

/// The touch target is much larger than the visible pill: padded
/// horizontally and vertically so it is easy to grab without looking.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat extraH = MAX(0.0, (HFBarHitMinHeight - self.bounds.size.height) / 2.0);
    return CGRectContainsPoint(CGRectInset(self.bounds, -HFBarHitOutsetX, -extraH), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    return [self pointInside:point withEvent:event] ? self : nil;
}

#pragma mark - Drag

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIWindow *win = _hostWindow;
    if (!win) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        _grabCenter = win.center;
        _panStartScreen = HFConvertToScreen(win, [pan locationInView:win]);
        [self.superview bringSubviewToFront:self];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        // Screen-space delta, so moving the window does not alter the input.
        CGPoint now = HFConvertToScreen(win, [pan locationInView:win]);
        CGPoint c = CGPointMake(_grabCenter.x + (now.x - _panStartScreen.x),
                                _grabCenter.y + (now.y - _panStartScreen.y));
        CGFloat halfBar = MAX(HFBarMinWidth / 2.0, win.bounds.size.width * HFBarWidthFraction / 2.0);
        CGRect host = win.superview ? win.superview.bounds : UIScreen.mainScreen.bounds;
        c.x = MAX(host.origin.x + halfBar, MIN(CGRectGetMaxX(host) - halfBar, c.x));
        c.y = MAX(host.origin.y + HFBarTopInset + HFBarHeight, MIN(CGRectGetMaxY(host), c.y));
        win.center = c;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        HFLog(@"HBAR drag end win.center=%.0f,%.0f win.frame=%@", win.center.x, win.center.y, NSStringFromCGRect(win.frame));
        [self layoutForWindowBounds:win.bounds];
    }
}

#pragma mark - Tap / menu

- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (_menuOpen) { [self dismissMenu]; return; }
    [self showMenu];
}

- (id)firstResponderRespondingTo:(SEL)selector {
    if (_actionTarget && [_actionTarget respondsToSelector:selector]) return _actionTarget;
    UIResponder *start = _hostWindow ? _hostWindow.nextResponder : nil;
    for (UIResponder *r = start; r; r = r.nextResponder) {
        if ([r respondsToSelector:selector]) return r;
    }
    // Also try the hosted root controller, if any.
    UIViewController *root = _hostWindow.rootViewController;
    if ([root respondsToSelector:selector]) return root;
    return nil;
}

- (void)menuTapped:(UIButton *)sender {
    NSString *title = [sender titleForState:UIControlStateNormal] ?: @"";
    HFLog(@"[HF] menu tapped: %@", title);
    [self dismissMenu];
    if ([title isEqualToString:@"关闭"]) {
        id target = [self firstResponderRespondingTo:NSSelectorFromString(@"close:")];
        HFLog(@"[HF] close target=%@", NSStringFromClass([target class]));
        if (target) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [target performSelector:NSSelectorFromString(@"close:") withObject:nil];
#pragma clang diagnostic pop
        }
    } else if ([title isEqualToString:@"最小化"]) {
        id target = [self firstResponderRespondingTo:NSSelectorFromString(@"minus:")];
        HFLog(@"[HF] minus target=%@", NSStringFromClass([target class]));
        if (target) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [target performSelector:NSSelectorFromString(@"minus:") withObject:nil];
#pragma clang diagnostic pop
        }
    } else if ([title isEqualToString:@"全屏"]) {
        HFLog(@"[HF] fullscreen: selector not located in v0.1");
        // TODO(v0.2): call the verified maximize/full-screen implementation.
    }
}

- (void)outsideTapped:(UITapGestureRecognizer *)g {
    [self dismissMenu];
}

- (void)showMenu {
    UIWindow *win = _hostWindow;
    if (!win) return;
    [self dismissMenu];
    _menuOpen = YES;

    UIView *shade = [[UIView alloc] initWithFrame:win.bounds];
    shade.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.16];
    shade.tag = kHFMenuShadeTag;
    UITapGestureRecognizer *outside = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(outsideTapped:)];
    [shade addGestureRecognizer:outside];
    [win addSubview:shade];

    const CGFloat menuW = 92.0;
    const CGFloat rowH = 30.0;
    const CGFloat gap = 4.0;
    const CGFloat pad = 4.0;
    NSArray<NSString *> *titles = @[@"关闭", @"最小化", @"全屏"];

    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.tag = kHFMenuPanelTag;
    panel.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
    panel.layer.cornerRadius = 10;
    panel.layer.masksToBounds = YES;

    CGFloat y = pad;
    for (NSString *title in titles) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
        b.frame = CGRectMake(pad, y, menuW - pad * 2.0, rowH);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [b addTarget:self action:@selector(menuTapped:) forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:b];
        y += rowH + gap;
    }
    CGFloat panelH = y - gap + pad;
    CGFloat x = win.bounds.origin.x + (win.bounds.size.width - menuW) / 2.0;
    x = MAX(win.bounds.origin.x + 6.0, x);
    CGFloat top = win.bounds.origin.y + HFBarTopInset + HFBarHeight + 6.0;
    panel.frame = CGRectMake(x, top, menuW, panelH);
    [win addSubview:panel];
    [win bringSubviewToFront:self];
}

- (void)dismissMenu {
    _menuOpen = NO;
    UIWindow *win = _hostWindow;
    if (!win) return;
    for (UIView *v in [win.subviews copy]) {
        if (v.tag == kHFMenuPanelTag || v.tag == kHFMenuShadeTag) [v removeFromSuperview];
    }
}

@end
