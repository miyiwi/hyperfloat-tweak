#import "HFResizeHandle.h"
#import "HFConfig.h"
#import "HFLog.h"

@implementation HFResizeCorner {
    CAShapeLayer *_arcLayer;
    CGRect _startCardFrame;   ///< card frame (in its superview) before the drag
    CGPoint _touchStart;      ///< screen-space touch at drag start
    BOOL _dragging;
}

- (instancetype)initWithTargetView:(UIView *)target {
    if ((self = [super initWithFrame:CGRectZero])) {
        _targetView = target;
        self.backgroundColor = UIColor.clearColor;
        self.accessibilityLabel = @"HyperFloat resize corner";
        self.autoresizingMask = UIViewAutoresizingNone;

        _arcLayer = [[CAShapeLayer alloc] init];
        _arcLayer.fillColor = UIColor.clearColor.CGColor;
        _arcLayer.lineCap = kCALineCapRound;
        _arcLayer.lineJoin = kCALineJoinRound;
        _arcLayer.lineWidth = HFResizeArcLineWidth;
        [self.layer addSublayer:_arcLayer];
        [self updateAppearance];

        [self addTarget:self action:@selector(touchDown:event:) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(touchDrag:event:) forControlEvents:UIControlEventTouchDragInside | UIControlEventTouchDragOutside | UIControlEventTouchDragEnter | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(touchUp:event:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    }
    return self;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self updateAppearance];
}

- (void)updateAppearance {
    BOOL dark = NO;
    if (@available(iOS 13.0, *)) dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    // Light grey hairline arc that reads on both light and dark wallpapers.
    UIColor *c = dark
        ? [UIColor colorWithWhite:0.88 alpha:0.92]
        : [UIColor colorWithWhite:0.38 alpha:0.78];
    _arcLayer.strokeColor = c.CGColor;
}

- (void)layoutForCardRect:(CGRect)cardRect {
    if (cardRect.size.width < 1.0 || cardRect.size.height < 1.0) return;

    // The arc sits outside the card's bottom-left corner: the corner of the
    // card is assumed rounded by HFResizeArcCornerInset; the arc is concentric
    // with that rounded corner, HFResizeArcRadius from its centre, and the
    // whole thing is offset outward from the card by HFResizeArcOutset.
    CGFloat r = HFResizeArcRadius;
    CGFloat inset = HFResizeArcCornerInset;
    CGFloat outset = HFResizeArcOutset;
    CGFloat pad = HF_RESIZE_ARC_PAD; // transparent padding that enlarges the hot zone

    // Centre of curvature (in chrome/screen coordinates).
    CGPoint center = CGPointMake(cardRect.origin.x + inset, CGRectGetMaxY(cardRect) - inset);

    // The arc hugs the rounded bottom-left corner from outside: 180deg (left of
    // centre) to 270deg (below centre), sweeping around the corner.
    _arcLayer.lineWidth = HFResizeArcLineWidth;

    // Frame: a padded box around the arc's bounding box.
    CGRect arcBox = CGRectMake(center.x - (r + outset) - HFResizeArcLineWidth * 0.5, center.y,
                               (r + outset) + HFResizeArcLineWidth * 0.5,
                               (r + outset) + HFResizeArcLineWidth * 0.5);
    self.frame = CGRectInset(arcBox, -pad, -pad);
    _arcLayer.frame = self.bounds;

    // Convert the arc path (screen coords) into this view's local coordinates.
    CGFloat ox = self.frame.origin.x, oy = self.frame.origin.y;
    CGPoint localCenter = CGPointMake(center.x - ox, center.y - oy);
    UIBezierPath *local = [UIBezierPath bezierPathWithArcCenter:localCenter radius:r + outset
                                                     startAngle:M_PI endAngle:M_PI * 1.5 clockwise:YES];
    _arcLayer.path = local.CGPath;
    [self.superview bringSubviewToFront:self];
}

/// Everything inside the (already padded) frame is a grab zone for the arc.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled) return nil;
    return [self pointInside:point withEvent:event] ? self : nil;
}

- (void)touchDown:(UIControl *)sender event:(UIEvent *)event {
    UIView *target = _targetView;
    if (!target) return;
    _dragging = YES;
    _startCardFrame = target.frame;
    UITouch *t = event.allTouches.anyObject;
    _touchStart = t ? [t locationInView:nil] : CGPointZero;
    HFLog(@"HFRES down card=%.0f,%.0f %.0fx%.0f", _startCardFrame.origin.x, _startCardFrame.origin.y, _startCardFrame.size.width, _startCardFrame.size.height);
    _arcLayer.strokeColor = UIColor.systemBlueColor.CGColor;
}

- (void)touchDrag:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    UIView *target = _targetView;
    if (!target) return;
    UITouch *t = event.allTouches.anyObject;
    if (!t) return;
    CGPoint p = [t locationInView:nil];
    // Screen-space delta == card's superview-space delta (UIWindow, identity transform).
    CGFloat dx = p.x - _touchStart.x;
    CGFloat dy = p.y - _touchStart.y;
    // Bottom-left corner stays anchored: drag down (+dy) grows height, drag
    // left (-dx) grows width, and the card's right/bottom edges follow.
    CGFloat newW = MAX(HFResizeMinWindowW, _startCardFrame.size.width - dx);
    CGFloat newH = MAX(HFResizeMinWindowH, _startCardFrame.size.height + dy);
    CGFloat newX = _startCardFrame.origin.x + (_startCardFrame.size.width - newW);
    CGFloat newY = _startCardFrame.origin.y;
    target.frame = CGRectMake(newX, newY, newW, newH);
    HFLog(@"HFRES move %.0f,%.0f %.0fx%.0f", newX, newY, newW, newH);
}

- (void)touchUp:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    _dragging = NO;
    [self updateAppearance];
    UIView *target = _targetView;
    HFLog(@"HFRES end %.0f,%.0f %.0fx%.0f", target.frame.origin.x, target.frame.origin.y, target.frame.size.width, target.frame.size.height);
}

@end
