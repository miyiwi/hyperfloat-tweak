#import "HFTopBar.h"
#import "HFConfig.h"
#import "HFLog.h"
#import <objc/message.h>
#import <objc/runtime.h>

@implementation HFTopBar {
    __weak UIWindow *_hostWindow;
    UIView *_pillView;
    UIPanGestureRecognizer *_pan;
    UITapGestureRecognizer *_tap;
    CGPoint _startCenter;
    CGPoint _startPoint;
    BOOL _menuOpen;
}

- (instancetype)initWithHostWindow:(UIWindow *)window {
    if ((self = [super initWithFrame:CGRectZero])) {
        _hostWindow = window;
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = YES;
        self.accessibilityLabel = @"HyperFloat top bar";

        // Visible capsule; the enlarged transparent view around it is the hot zone.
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

- (void)layoutForCardRect:(CGRect)cardRect {
    CGFloat w = cardRect.size.width;
    if (w < 1.0) return;
    CGFloat pillW = MAX(HFBarMinWidth, w * HFBarWidthFraction);
    pillW = MIN(pillW, MAX(HFBarMinWidth, w - 24.0));
    CGFloat hitW = MIN(w, pillW + 2.0 * HFBarHitOutsetX);
    CGFloat hitH = HFBarHitMinHeight;
    CGFloat x = cardRect.origin.x + (w - hitW) / 2.0;
    // Hit area starts at the card's top edge and extends downward into the card.
    self.frame = CGRectMake(x, cardRect.origin.y, hitW, hitH);
    _pillView.frame = CGRectMake((hitW - pillW) / 2.0, HFBarTopInset, pillW, HFBarHeight);
    _pillView.layer.cornerRadius = HFBarHeight / 2.0;
    [self.superview bringSubviewToFront:self];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *target = self.hostView;
    UIView *parent = target.superview;
    if (!target || !parent) return;
    // Touches land on the chrome window, so work in that window's space.
    UIView *chrome = self.superview;
    if (pan.state == UIGestureRecognizerStateBegan) {
        _startCenter = target.center;
        _startPoint = [pan locationInView:chrome];
        HFLog(@"HBAR drag start center=%.0f,%.0f", _startCenter.x, _startCenter.y);
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint now = [pan locationInView:chrome];
        CGPoint inParent = [chrome convertPoint:now toView:parent];
        CGPoint startInParent = [chrome convertPoint:_startPoint toView:parent];
        target.center = CGPointMake(_startCenter.x + (inParent.x - startInParent.x),
                                    _startCenter.y + (inParent.y - startInParent.y));
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        HFLog(@"HBAR drag end center=%.0f,%.0f", target.center.x, target.center.y);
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
    UIView *chrome = self.superview;
    if (!chrome) return;
    [self dismissMenu];
    _menuOpen = YES;

    // Tapping outside only closes the menu; it must not reach the hosted app.
    UIView *shade = [[UIView alloc] initWithFrame:chrome.bounds];
    shade.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.10];
    shade.tag = HF_MENU_SHADE_TAG;
    shade.userInteractionEnabled = YES;
    [shade addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(outsideTapped:)]];
    [chrome addSubview:shade];

    const CGFloat menuW = 96.0, rowH = 32.0, gap = 4.0, pad = 4.0;
    NSArray<NSString *> *titles = @[@"关闭", @"最小化", @"全屏"];
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.tag = HF_MENU_PANEL_TAG;
    panel.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.94];
    panel.layer.cornerRadius = 11;
    panel.layer.masksToBounds = YES;
    CGFloat y = pad;
    for (NSString *title in titles) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        b.frame = CGRectMake(pad, y, menuW - pad * 2.0, rowH);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [b addTarget:self action:@selector(menuTapped:) forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:b];
        y += rowH + gap;
    }
    CGFloat panelH = y - gap + pad;
    // The pill sits just below the card's top edge; the menu drops under the pill.
    CGFloat px = self.center.x - menuW / 2.0;
    px = MAX(6.0, MIN(px, chrome.bounds.size.width - menuW - 6.0));
    CGFloat py = CGRectGetMaxY(self.frame);
    py = MIN(py, chrome.bounds.size.height - panelH - 6.0);
    panel.frame = CGRectMake(px, py, menuW, panelH);
    [chrome addSubview:panel];
    [chrome bringSubviewToFront:self];
}

- (void)dismissMenu {
    _menuOpen = NO;
    UIView *chrome = self.superview;
    if (!chrome) return;
    for (UIView *v in [chrome.subviews copy]) {
        if (v.tag == HF_MENU_PANEL_TAG || v.tag == HF_MENU_SHADE_TAG) [v removeFromSuperview];
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    return [super hitTest:point withEvent:event];
}

@end
