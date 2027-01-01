#import "HFTopBar.h"
#import "HFConfig.h"
#import "HFLog.h"
#import <objc/message.h>
#import <objc/runtime.h>

// Menu views live in the card's window (not inside the card) so they are not
// clipped by the card's rounded corners / masksToBounds.
static const NSInteger kHFMenuPanelTag = 0x48464D01;
static const NSInteger kHFMenuShadeTag = 0x48464D03;

@implementation HFTopBar {
    UIView *_pillView;
    UIPanGestureRecognizer *_pan;
    UITapGestureRecognizer *_tap;
    CGAffineTransform _startTransform;
    BOOL _menuOpen;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = YES;
        self.accessibilityLabel = @"HyperFloat top bar";

        // Visible capsule; the transparent view around it is the enlarged hot zone.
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

/// Lay the bar out inside the card (superview) bounds. Sizes are given in
/// screen points and inverse-scaled by the card's current scale transform so
/// the capsule keeps a constant visual size on any window size.
- (void)layoutForCardBounds:(CGRect)cardBounds {
    CGFloat wDesign = cardBounds.size.width;
    CGFloat hDesign = cardBounds.size.height;
    if (wDesign < 1.0 || hDesign < 1.0) return;
    UIView *card = self.superview;
    CGFloat scale = 1.0;
    if (card) {
        CGRect scr = [card convertRect:card.bounds toView:nil];
        if (scr.size.width > 1.0) scale = scr.size.width / wDesign;
    }
    if (scale < 0.05) scale = 1.0;
    CGFloat k = 1.0 / scale; // screen pt -> design units

    CGFloat w = wDesign;
    CGFloat pillW = MAX(HFBarMinWidth * k, w * HFBarWidthFraction);
    pillW = MIN(pillW, MAX(HFBarMinWidth * k, w - 24.0 * k));
    CGFloat barH = HFBarHeight * k;
    CGFloat inset = HFBarTopInset * k;
    CGFloat hitW = MIN(w, pillW + 2.0 * HFBarHitOutsetX * k);
    CGFloat hitH = MIN(hDesign, MAX(HFBarHitMinHeight * k, barH + 2.0 * inset + 8.0 * k));

    self.frame = CGRectMake(cardBounds.origin.x + (w - hitW) / 2.0, cardBounds.origin.y, hitW, hitH);
    _pillView.frame = CGRectMake((hitW - pillW) / 2.0, inset, pillW, barH);
    _pillView.layer.cornerRadius = barH / 2.0;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -6.0, -4.0), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    return [self pointInside:point withEvent:event] ? self : nil;
}

#pragma mark - Drag (move the card via its transform, keeping Auto Layout intact)

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *card = self.cardView;
    if (!card) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        _startTransform = card.transform;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat sx = sqrt(_startTransform.a * _startTransform.a + _startTransform.c * _startTransform.c);
        CGFloat sy = sqrt(_startTransform.b * _startTransform.b + _startTransform.d * _startTransform.d);
        if (sx < 0.05) sx = 1.0;
        if (sy < 0.05) sy = 1.0;
        CGPoint tv = [pan translationInView:nil]; // screen-space delta
        // CGAffineTransformTranslate multiplies the offset by the existing
        // linear part, so divide by the card's scale to get screen-true motion.
        card.transform = CGAffineTransformTranslate(_startTransform, tv.x / sx, tv.y / sy);
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        HFLog(@"HBAR drag end tx=%.0f ty=%.0f", card.transform.tx, card.transform.ty);
    }
}

#pragma mark - Tap / menu

- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (_menuOpen) { [self dismissMenu]; return; }
    [self showMenu];
}

- (id)firstResponderRespondingTo:(SEL)selector {
    if (_actionTarget && [_actionTarget respondsToSelector:selector]) return _actionTarget;
    UIResponder *start = self.window ? self.window.nextResponder : nil;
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
        HFLog(@"fullscreen: not wired yet");
        return;
    }
    SEL sel = [title isEqualToString:@"关闭"] ? NSSelectorFromString(@"close:") : NSSelectorFromString(@"minus:");
    id target = [self firstResponderRespondingTo:sel];
    if (target) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [target performSelector:sel withObject:nil];
#pragma clang diagnostic pop
    } else {
        HFLog(@"menu %@: no target for %@", title, NSStringFromSelector(sel));
    }
}

- (void)outsideTapped:(UITapGestureRecognizer *)g { [self dismissMenu]; }

- (void)showMenu {
    UIWindow *win = self.window;
    if (!win) return;
    [self dismissMenu];
    _menuOpen = YES;

    UIView *shade = [[UIView alloc] initWithFrame:win.bounds];
    shade.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.10];
    shade.tag = kHFMenuShadeTag;
    shade.userInteractionEnabled = YES;
    [shade addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(outsideTapped:)]];
    [win addSubview:shade];

    const CGFloat menuW = 96.0, rowH = 32.0, gap = 4.0, pad = 4.0;
    NSArray<NSString *> *titles = @[@"关闭", @"最小化", @"全屏"];
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.tag = kHFMenuPanelTag;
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
    // Put the menu under the capsule, in window coordinates.
    CGRect barInWindow = [self.superview convertRect:self.frame toView:win];
    CGFloat px = barInWindow.origin.x + (barInWindow.size.width - menuW) / 2.0;
    px = MAX(6.0, MIN(px, win.bounds.size.width - menuW - 6.0));
    CGFloat py = barInWindow.origin.y + barInWindow.size.height;
    py = MIN(py, win.bounds.size.height - panelH - 6.0);
    panel.frame = CGRectMake(px, py, menuW, panelH);
    [win addSubview:panel];
    [win bringSubviewToFront:panel];
}

- (void)dismissMenu {
    _menuOpen = NO;
    UIWindow *win = self.window;
    if (!win) return;
    for (UIView *v in [win.subviews copy]) {
        if (v.tag == kHFMenuPanelTag || v.tag == kHFMenuShadeTag) [v removeFromSuperview];
    }
}

- (void)removeFromSuperview {
    [self dismissMenu];
    [super removeFromSuperview];
}

@end
