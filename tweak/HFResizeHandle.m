#import "HFResizeHandle.h"
#import "HFConfig.h"
#import "HFLog.h"

@implementation HFResizeCorner {
    CAShapeLayer *_arcLayer;
    CGPoint _touchStart;      ///< screen-space touch at drag start
    BOOL _dragging;
    CGRect _cardRect;         ///< last known card rect in chrome coordinates
    BOOL _cardVisible;
    CGRect _startBounds;
    CGPoint _startCenter;
    CGFloat _startScreenW, _startScreenH;
    CGRect _startRect;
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
        _arcLayer.lineJoin = kCALineJoinRound;
        _arcLayer.lineWidth = HFResizeArcLineWidth;
        [self.layer addSublayer:_arcLayer];
        [self updateAppearance];

        [self addTarget:self action:@selector(touchDown:event:) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(touchDrag:event:) forControlEvents:UIControlEventTouchDragInside | UIControlEventTouchDragOutside | UIControlEventTouchDragEnter | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(touchUp:event:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        self.hidden = YES;
        self.userInteractionEnabled = NO;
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
    UIColor *c = dark
        ? [UIColor colorWithWhite:0.90 alpha:0.95]
        : [UIColor colorWithWhite:0.36 alpha:0.82];
    _arcLayer.strokeColor = c.CGColor;
}

- (void)setCardVisible:(BOOL)visible {
    _cardVisible = visible;
    self.hidden = !visible;
    self.userInteractionEnabled = visible;
}

- (void)layoutForCardRect:(CGRect)cardRect {
    _cardRect = cardRect;
    if (cardRect.size.width < 1.0 || cardRect.size.height < 1.0) return;

    // HyperOS-style corner arc sitting just OUTSIDE the card's bottom-left
    // rounded corner. The corner's centre of curvature is (x+inset, maxY-inset);
    // the arc is concentric with the corner at radius (cornerInset + gap) and
    // sweeps 180deg -> 90deg (decreasing angle): from the left of the centre,
    // around the outside of the corner, down to below the centre. It bulges
    // toward the bottom-left, hugging the exterior of the corner.
    CGFloat inset = HFResizeArcCornerInset;
    CGFloat gap = HFResizeArcOutset;
    CGFloat r = inset + gap;
    CGFloat lw = HFResizeArcLineWidth;
    CGPoint center = CGPointMake(cardRect.origin.x + inset, CGRectGetMaxY(cardRect) - inset);

    // Padded control frame around the arc's bounding box (bottom-left quadrant).
    CGFloat pad = HF_RESIZE_ARC_PAD;
    CGRect arcBounds = CGRectMake(center.x - r - lw * 0.5, center.y - lw * 0.5, r + lw, r + lw);
    self.frame = CGRectInset(arcBounds, -pad, -pad);

    CGFloat ox = self.frame.origin.x, oy = self.frame.origin.y;
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(center.x - ox, center.y - oy)
                                                        radius:r startAngle:M_PI endAngle:M_PI_2 clockwise:NO];
    _arcLayer.frame = self.bounds;
    _arcLayer.lineWidth = lw;
    _arcLayer.path = path.CGPath;
}

/// Only the arc's small area is touchable, padded for a comfortable hot zone.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (_cardRect.size.width < 1.0) return NO;
    CGFloat lw = HFResizeArcLineWidth;
    CGFloat r = HFResizeArcCornerInset + HFResizeArcOutset;
    CGPoint center = CGPointMake(_cardRect.origin.x + HFResizeArcCornerInset, CGRectGetMaxY(_cardRect) - HFResizeArcCornerInset);
    CGRect arcBox = CGRectMake(center.x - r - lw, center.y - lw, r + lw * 2.0, r + lw * 2.0);
    CGRect local = CGRectOffset(arcBox, -self.frame.origin.x, -self.frame.origin.y);
    return CGRectContainsPoint(CGRectInset(local, -HF_RESIZE_ARC_PAD, -HF_RESIZE_ARC_PAD), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled) return nil;
    return [self pointInside:point withEvent:event] ? self : nil;
}

static CGFloat hf_minScreenW(void) { return HFResizeMinWindowW; }
static CGFloat hf_minScreenH(void) { return HFResizeMinWindowH; }

- (void)touchDown:(UIControl *)sender event:(UIEvent *)event {
    UIView *target = _targetView;
    if (!target) return;
    _dragging = YES;
    _startBounds = target.bounds;
    _startCenter = target.center;
    _startRect = _cardRect;
    _startScreenW = _cardRect.size.width;
    _startScreenH = _cardRect.size.height;
    UITouch *t = event.allTouches.anyObject;
    _touchStart = t ? [t locationInView:nil] : CGPointZero;
    HFLog(@"HFRES down %.0f,%.0f %.0fx%.0f", _cardRect.origin.x, _cardRect.origin.y, _startScreenW, _startScreenH);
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
    // Bottom-left corner stays put; the top-right follows the finger. Work in
    // screen space then convert the delta to the target's own coordinate scale
    // (the host scales hudView with a transform, so bounds != screen size).
    CGFloat w0 = MAX(_startScreenW, 1.0), h0 = MAX(_startScreenH, 1.0);
    CGFloat newScreenW = MAX(hf_minScreenW(), w0 - dx);
    CGFloat newScreenH = MAX(hf_minScreenH(), h0 + dy);
    CGFloat scaleX = _startBounds.size.width / w0;
    CGFloat scaleY = _startBounds.size.height / h0;
    CGFloat newBoundsW = newScreenW * scaleX;
    CGFloat newBoundsH = newScreenH * scaleY;
    CGRect b = target.bounds;
    b.size = CGSizeMake(newBoundsW, newBoundsH);
    target.bounds = b;
    // Keep the top-right corner fixed on screen: recompute centre from the
    // original bottom-left screen point plus half the new screen size.
    CGFloat blX = _startRect.origin.x;
    CGFloat blY = CGRectGetMaxY(_startRect);
    CGPoint newCenter = CGPointMake(blX + newScreenW / 2.0, blY - newScreenH / 2.0);
    UIView *parent = target.superview;
    if (parent) {
        CGPoint pc = [parent convertPoint:newCenter fromView:nil];
        target.center = pc;
    }
    HFLog(@"HFRES move w=%.0f h=%.0f (b %.0fx%.0f)", newScreenW, newScreenH, newBoundsW, newBoundsH);
}

- (void)touchUp:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    _dragging = NO;
    [self updateAppearance];
    UIView *target = _targetView;
    HFLog(@"HFRES end bounds=%.0fx%.0f", target.bounds.size.width, target.bounds.size.height);
}

@end
