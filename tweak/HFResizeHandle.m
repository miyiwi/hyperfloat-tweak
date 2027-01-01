#import "HFResizeHandle.h"
#import "HFConfig.h"
#import "HFLog.h"

@implementation HFResizeCorner {
    CAShapeLayer *_arcLayer;
    CGRect _startFrame;      ///< target frame in its parent when drag began
    CGPoint _touchStart;     ///< first touch location in screen space
    BOOL _dragging;
}

@synthesize targetView = _targetView;

- (instancetype)initWithTargetView:(UIView *)target {
    if ((self = [super initWithFrame:CGRectZero])) {
        _targetView = target;
        self.backgroundColor = UIColor.clearColor;
        self.accessibilityLabel = @"HyperFloat resize corner";
        self.autoresizingMask = UIViewAutoresizingNone;

        _arcLayer = [[CAShapeLayer alloc] init];
        _arcLayer.fillColor = UIColor.clearColor.CGColor;
        _arcLayer.lineCap = kCALineCapRound;
        [self.layer addSublayer:_arcLayer];
        [self updateAppearance];

        [self addTarget:self action:@selector(touchDown:event:) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(touchDrag:event:) forControlEvents:UIControlEventTouchDragInside | UIControlEventTouchDragOutside | UIControlEventTouchDragEnter | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(touchUp:event:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    }
    return self;
}

- (void)updateAppearance {
    BOOL dark = NO;
    if (@available(iOS 13.0, *)) dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    // Light grey arc for both; slightly brighter in dark mode.
    UIColor *c = dark
        ? [UIColor colorWithWhite:0.92 alpha:0.95]
        : [UIColor colorWithWhite:0.76 alpha:0.95];
    _arcLayer.strokeColor = c.CGColor;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self updateAppearance];
}

- (void)layoutInHostBounds:(CGRect)bounds {
    if (bounds.size.width < 1.0 || bounds.size.height < 1.0) return;
    // The view covers a generous area around the card's bottom-left corner,
    // starting exactly at the corner and extending inward.
    CGFloat side = HFResizeHandleSize + HFResizeHitOutset;
    self.frame = CGRectMake(bounds.origin.x, CGRectGetMaxY(bounds) - side, side, side);
    _arcLayer.frame = self.bounds;

    // Quarter-round arc hugging the card's bottom-left corner. The control's
    // own frame has the same origin as the card's bottom-left corner, so its
    // local (0, height) is exactly that corner. The arc is the quarter circle
    // centred there, sweeping from "straight up" (-90deg) to "right" (0deg).
    CGFloat r = HFResizeArcRadius;
    CGPoint center = CGPointMake(0.0, self.bounds.size.height);
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:center radius:r startAngle:-M_PI_2 endAngle:0.0 clockwise:YES];
    _arcLayer.lineWidth = HFResizeArcLineWidth;
    _arcLayer.path = path.CGPath;
}

/// Only the visible arc band plus padding is touchable; the rest of the card
/// keeps receiving touches as before.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect expanded = CGRectInset(self.bounds, -HFResizeHitOutset * 0.25, -HFResizeHitOutset * 0.25);
    return CGRectContainsPoint(expanded, point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled) return nil;
    return [self pointInside:point withEvent:event] ? self : nil;
}

- (void)touchDown:(UIControl *)sender event:(UIEvent *)event {
    UIView *target = _targetView;
    if (!target) return;
    _dragging = YES;
    _startFrame = target.frame;
    UITouch *t = event.allTouches.anyObject;
    _touchStart = t ? [t locationInView:nil] : CGPointZero;
    HFLog(@"HFRES down frame=%.0f,%.0f %.0fx%.0f className=%@", _startFrame.origin.x, _startFrame.origin.y, _startFrame.size.width, _startFrame.size.height, NSStringFromClass([target class]));
    _arcLayer.strokeColor = UIColor.systemBlueColor.CGColor;
}

- (void)touchDrag:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    UIView *target = _targetView;
    if (!target) return;
    UITouch *t = event.allTouches.anyObject;
    if (!t) return;
    CGPoint p = [t locationInView:nil];
    CGFloat dx = p.x - _touchStart.x;
    CGFloat dy = p.y - _touchStart.y;
    // Bottom-left anchor is fixed: drag down (+dy) grows height, drag left (-dx) grows width.
    CGFloat newW = MAX(HFResizeMinWindowW, _startFrame.size.width - dx);
    CGFloat newH = MAX(HFResizeMinWindowH, _startFrame.size.height + dy);
    CGFloat newX = _startFrame.origin.x + (_startFrame.size.width - newW);
    target.frame = CGRectMake(newX, _startFrame.origin.y, newW, newH);
    if (self.superview == target) [self layoutInHostBounds:target.bounds];
    HFLog(@"HFRES move f=%.0f,%.0f %.0fx%.0f", newX, _startFrame.origin.y, newW, newH);
}

- (void)touchUp:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    _dragging = NO;
    [self updateAppearance];
    UIView *target = _targetView;
    HFLog(@"HFRES end f=%.0f,%.0f %.0fx%.0f", target.frame.origin.x, target.frame.origin.y, target.frame.size.width, target.frame.size.height);
    // Mark the size as user-set so later host layout can be told apart in logs.
    if (target) target.accessibilityValue = nil;
}

@end
