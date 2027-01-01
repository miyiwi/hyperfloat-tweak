#import "HFTopBar.h"
#import "HFConfig.h"
#import "HFLog.h"
#import <objc/message.h>
#import <objc/runtime.h>

static const NSInteger kHFMenuPanelTag = 0x48464D01;
static const NSInteger kHFMenuShadeTag = 0x48464D03;

@implementation HFTopBar {
    __weak UIWindow *_hostWindow;
    UIView *_pillView;
    UIPanGestureRecognizer *_pan;
    UITapGestureRecognizer *_tap;
    CGPoint _startPoint;      ///< touch/card position when drag began, parent coordinates
    CGPoint _startCenter;
    BOOL _menuOpen;
}

- (instancetype)initWithHostWindow:(UIWindow *)window {
    if ((self = [super initWithFrame:CGRectZero])) {
        _hostWindow = window;
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = YES;
        self.accessibilityLabel = @"HyperFloat top bar";

        // Visible pill (the touch target is the larger container).
        _pillView = [[UIView alloc] initWithFrame:CGRectZero];
        _pillView.userInteractionEnabled = NO;
        _pillView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:HFBarAlpha];
        _pillView.layer.cornerRadius = HFBarHeight / 2.0;
        _pillView.layer.masksToBounds = YES;
        [self addSubview:_pillView];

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

- (void)layoutForWindowBounds:(CGRect)bounds {
    CGFloat w = bounds.size.width;
    if (w < 1.0) return;
    CGFloat pillW = MAX(HFBarMinWidth, w * HFBarWidthFraction);
    pillW = MIN(pillW, MAX(HFBarMinWidth, w - 24.0));
    CGFloat hitW = MIN(w, pillW + 2.0 * HFBarHitOutsetX);
    CGFloat hitH = HFBarHitMinHeight;
    CGFloat x = bounds.origin.x + (w - hitW) / 2.0;
    // Keep the enlarged hit area inside the card: spans from the top edge down.
    self.frame = CGRectMake(x, bounds.origin.y, hitW, hitH);
    _pillView.frame = CGRectMake((hitW - pillW) / 2.0, HFBarTopInset, pillW, HFBarHeight);
    _pillView.layer.cornerRadius = HFBarHeight / 2.0;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *target = self.hostView;
    UIView *parent = target.superview;
    if (!target || !parent) return;

    if (pan.state == UIGestureRecognizerStateBegan) {
        _startCenter = target.center;
        _startPoint = [pan locationInView:parent];
        HFLog(@"HBAR drag start center=%.0f,%.0f", _startCenter.x, _startCenter.y);
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint now = [pan locationInView:parent];
        target.center = CGPointMake(_startCenter.x + (now.x - _startPoint.x),
                                    _startCenter.y + (now.y - _startPoint.y));
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        HFLog(@"HBAR drag end center=%.0f,%.0f f=%.0f,%.0f", target.center.x, target.center.y, target.frame.origin.x, target.frame.origin.y);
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
    return nil;
}

- (void)menuTapped:(UIButton *)sender {
    NSString *title = [sender titleForState:UIControlStateNormal] ?: @"";
    HFLog(@"menu tapped: %@", title);
    [self dismissMenu];
    if ([title isEqualToString:@"全屏"]) {
        HFLog(@"fullscreen: still to be wired");
        return;
    }
    SEL sel = [title isEqualToString:@"关闭"] ? NSSelectorFromString(@"close:") : NSSelectorFromString(@"minus:");
    id target = [self firstResponderRespondingTo:sel];
    if (target) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [target performSelector:sel withObject:nil];
#pragma clang diagnostic pop
    }
}

- (void)outsideTapped:(UITapGestureRecognizer *)g { [self dismissMenu]; }

- (void)showMenu {
    UIWindow *win = self.window ?: _hostWindow;
    if (!win) return;
    [self dismissMenu];
    _menuOpen = YES;

    UIWindow *shadeHost = self.window ?: win;
    UIView *shade = [[UIView alloc] initWithFrame:shadeHost.bounds];
    shade.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.12];
    shade.tag = kHFMenuShadeTag;
    UITapGestureRecognizer *outside = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(outsideTapped:)];
    [shade addGestureRecognizer:outside];
    [shadeHost addSubview:shade];

    const CGFloat menuW = 92.0, rowH = 30.0, gap = 4.0, pad = 4.0;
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
    // Position the menu just under the pill, inside the hosting window.
    CGRect barInWindow = [self.superview convertRect:self.frame toView:shadeHost];
    CGFloat px = barInWindow.origin.x + (barInWindow.size.width - menuW) / 2.0;
    px = MAX(6.0, MIN(px, shadeHost.bounds.size.width - menuW - 6.0));
    CGFloat py = barInWindow.origin.y + barInWindow.size.height;
    py = MIN(py, shadeHost.bounds.size.height - panelH - 6.0);
    panel.frame = CGRectMake(px, py, menuW, panelH);
    [shadeHost addSubview:panel];
}

- (void)dismissMenu {
    _menuOpen = NO;
    UIWindow *win = self.window ?: _hostWindow;
    if (!win) return;
    for (UIView *v in [win.subviews copy]) {
        if (v.tag == kHFMenuPanelTag || v.tag == kHFMenuShadeTag) [v removeFromSuperview];
    }
}

@end
