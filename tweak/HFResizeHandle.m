#import "HFResizeHandle.h"
#import "HFConfig.h"
#import "HFLog.h"

@implementation HFResizeCorner {
    CAShapeLayer *_arcLayer;
    CGPoint _touchStart;
    CGRect _startBounds;
    CGPoint _startCenter;
    CGSize _startCardSizeOnScreen;
    CGRect _startCardScreenRect;
    BOOL _dragging;
}

- (instancetype)init {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.backgroundColor = UIColor.clearColor;
        self.accessibilityLabel = @"HyperFloat resize corner";
        self.autoresizingMask = UIViewAutoresizingNone;

        _arcLayer = [[CAShapeLayer alloc] init];
        _arcLayer.fillColor = UIColor.clearColor.CGColor;
        _arcLayer.lineCap = kCALineCapRound;
        _arcLayer.lineWidth = HFResizeArcLineWidth;
        [self.layer addSublayer:_arcLayer];
        [self updateAppearance];

        [self addTarget:self action:@selector(touchDown:event:) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(touchDrag:event:) forControlEvents:UIControlEventTouchDragInside | UIControlEventTouchDragOutside | UIControlEventTouchDragEnter | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(touchUp:event:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        self.hidden = NO;
        self.userInteractionEnabled = YES;
    }
    return self;
}

- (void)setCardView:(UIView *)cardView {
    _cardView = cardView;
    self.hidden = (cardView == nil);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self updateAppearance];
}

- (void)updateAppearance {
    BOOL dark = NO;
    if (@available(iOS 13.0, *)) dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    // A subtle light stroke that reads on both light and dark cards (like the
    // host's own bottom handle colour).
    UIColor *c = dark
        ? [UIColor colorWithWhite:0.72 alpha:0.90]
        : [UIColor colorWithWhite:0.42 alpha:0.70];
    _arcLayer.strokeColor = c.CGColor;
}

/// Draw a quarter arc inscribed inside the card's bottom-left corner:
/// centre at (r + margin, height - margin) in card coordinates, radius r,
/// sweeping 180deg -> 270deg (from the left point down to the bottom point),
/// so the arc touches neither the outer edge nor overlaps content: it reads as
/// a rounded inner corner decoration in the bottom-left, mirroring the host's
/// thin bottom pill.
- (void)layoutForCardBounds:(CGRect)cardBounds {
    if (cardBounds.size.width < 1.0 || cardBounds.size.height < 1.0) return;

    CGFloat lw = HFResizeArcLineWidth;
    CGFloat r = HFResizeArcRadius;              // arc radius (e.g. 22pt style)
    CGFloat gap = HFResizeArcCornerInset;       // distance of arc from card edges
    CGFloat pad = HFResizeArcOutset;            // transparent hot-zone padding

    // Bounds of the arc's visible box in card coords:
    // arc occupies [gap .. gap+r] horizontally and [H-gap-r .. H-gap] vertically.
    CGRect arcBoxCard = CGRectMake(gap, cardBounds.size.height - gap - r,
                                   r + lw, r + lw);
    self.frame = CGRectInset(arcBoxCard, -pad, -pad);

    // Convert arc centre into this view's local coordinates.
    CGPoint centerCard = CGPointMake(gap + r, cardBounds.size.height - gap - r);
    CGPoint centerLocal = CGPointMake(centerCard.x - self.frame.origin.x,
                                      centerCard.y - self.frame.origin.y);
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:centerLocal
                                                        radius:r
                                                    startAngle:M_PI
                                                      endAngle:M_PI * 1.5
                                                     clockwise:YES];
    _arcLayer.frame = self.bounds;
    _arcLayer.lineWidth = lw;
    _arcLayer.path = path.CGPath;
    // Only reorder when we are not already on top: an unconditional
    // bringSubviewToFront: inside layout dirties the host card every time.
    UIView *sv = self.superview;
    if (sv.subviews.lastObject != self) [sv bringSubviewToFront:self];
}

/// The whole padded box is the touch hot zone (larger than the tiny arc).
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -HFResizeHitOutset * 0.5, -HFResizeHitOutset * 0.5), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled) return nil;
    return [self pointInside:point withEvent:event] ? self : nil;
}

- (void)touchDown:(UIControl *)sender event:(UIEvent *)event {
    UIView *card = self.cardView;
    if (!card) return;
    _dragging = YES;
    _startBounds = card.bounds;
    _startCenter = card.center;
    UITouch *t = event.allTouches.anyObject;
    _touchStart = t ? [t locationInView:nil] : CGPointZero;
    // Capture the visual card rect once; it should equal the host-scaled rect.
    _startCardScreenRect = [card convertRect:card.bounds toView:nil];
    _startCardSizeOnScreen = _startCardScreenRect.size;
    HFLog(@"HFRES down card=%.0f,%.0f %.0fx%.0f b=%.0fx%.0f tr=%@", _startCardScreenRect.origin.x, _startCardScreenRect.origin.y, _startCardScreenRect.size.width, _startCardScreenRect.size.height, _startBounds.size.width, _startBounds.size.height, NSStringFromCGAffineTransform(card.transform));
    _arcLayer.strokeColor = UIColor.systemBlueColor.CGColor;
}

- (void)touchDrag:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    UIView *card = self.cardView;
    if (!card) return;
    UITouch *t = event.allTouches.anyObject;
    if (!t) return;
    CGPoint p = [t locationInView:nil];
    CGFloat dx = p.x - _touchStart.x;
    CGFloat dy = p.y - _touchStart.y;

    // Work in screen space, then convert the delta back to card bounds units so
    // the resize is correct even when the host has scaled the card (transform).
    CGFloat w0 = MAX(_startCardSizeOnScreen.width, 1.0);
    CGFloat h0 = MAX(_startCardSizeOnScreen.height, 1.0);
    CGFloat newScreenW = MAX(HFResizeMinWindowW, w0 - dx);
    CGFloat newScreenH = MAX(HFResizeMinWindowH, h0 + dy);
    CGFloat sx = _startBounds.size.width / w0;
    CGFloat sy = _startBounds.size.height / h0;
    CGRect b = _startBounds;
    b.size = CGSizeMake(newScreenW * sx, newScreenH * sy);
    // Keep the top-right corner fixed: bottom-left in card coords is the anchor.
    card.bounds = b;
    // Keep the opposite (top-right) corner fixed on screen: the left edge
    // follows the finger horizontally, the bottom edge follows it vertically.
    CGFloat right = CGRectGetMaxX(_startCardScreenRect);
    CGFloat top = _startCardScreenRect.origin.y;
    CGPoint newScreenCentre = CGPointMake(right - newScreenW / 2.0, top + newScreenH / 2.0);
    UIView *parent = card.superview;
    if (parent) card.center = [parent convertPoint:newScreenCentre fromView:nil];

    if (![card isKindOfClass:UIWindow.class]) [self layoutForCardBounds:card.bounds];
    HFLog(@"HFRES move %.0fx%.0f b=%.0fx%.0f", newScreenW, newScreenH, b.size.width, b.size.height);
}

- (void)touchUp:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    _dragging = NO;
    [self updateAppearance];
    UIView *card = self.cardView;
    HFLog(@"HFRES end b=%.0fx%.0f tr=%@", card.bounds.size.width, card.bounds.size.height, NSStringFromCGAffineTransform(card.transform));
}

@end
