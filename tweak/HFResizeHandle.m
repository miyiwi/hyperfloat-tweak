#import "HFResizeHandle.h"
#import "HFConfig.h"
#import "HFLog.h"

@implementation HFResizeCorner {
    CAShapeLayer *_arcLayer;
    CGRect _startFrame;
    CGPoint _touchStart;
    BOOL _dragging;
}

- (instancetype)initWithHostWindow:(UIWindow *)window {
    if ((self = [super initWithFrame:CGRectZero])) {
        _hostWindow = window;
        self.backgroundColor = UIColor.clearColor;
        self.accessibilityLabel = @"HyperFloat resize corner";
        self.autoresizingMask = UIViewAutoresizingNone;

        _arcLayer = [[CAShapeLayer alloc] init];
        _arcLayer.fillColor = UIColor.clearColor.CGColor;
        _arcLayer.lineCap = kCALineCapRound;
        _arcLayer.lineWidth = HFResizeArcLineWidth;
        [self.layer addSublayer:_arcLayer];

        [self addTarget:self action:@selector(touchDown:event:) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(touchDrag:event:) forControlEvents:UIControlEventTouchDragInside | UIControlEventTouchDragOutside | UIControlEventTouchDragEnter | UIControlEventTouchDragExit];
        [self addTarget:self action:@selector(touchUp:event:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [self updateAppearance];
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
        ? [UIColor colorWithWhite:0.86 alpha:0.90]
        : [UIColor colorWithWhite:0.34 alpha:0.86];
    _arcLayer.strokeColor = c.CGColor;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (object == _hostWindow && [keyPath isEqualToString:@"bounds"]) {
        [self layoutInHostBounds:_hostWindow.bounds];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (void)layoutInHostBounds:(CGRect)bounds {
    // First layout happens before the view has its final size; skip until valid.
    if (bounds.size.width < 1.0 || bounds.size.height < 1.0) return;
    CGFloat side = HFResizeHandleSize + HFResizeHitOutset * 2.0;
    self.frame = CGRectMake(bounds.origin.x - HFResizeHitOutset * 0.4,
                            bounds.origin.y + bounds.size.height - side + HFResizeHitOutset * 0.4,
                            side, side);
    // Quarter circle that hugs the bottom-left corner and bulges inward
    // (from "up" to "right" around a centre just inside the corner).
    CGFloat r = HFResizeArcRadius;
    CGFloat pad = HFResizeHitOutset * 0.4 + 2.0;
    CGPoint center = CGPointMake(pad, self.bounds.size.height - pad);
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:center radius:r startAngle:-M_PI_2 endAngle:0.0 clockwise:YES];
    _arcLayer.frame = self.bounds;
    _arcLayer.path = path.CGPath;
}

/// Expand the touch target well beyond the tiny arc.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -HFResizeHitOutset * 0.5, -HFResizeHitOutset * 0.5), point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01) return nil;
    return [self pointInside:point withEvent:event] ? self : nil;
}

- (void)touchDown:(UIControl *)sender event:(UIEvent *)event {
    UIWindow *win = _hostWindow;
    if (!win) return;
    _dragging = YES;
    _startFrame = win.frame;
    if (_startFrame.size.width <= 0 || _startFrame.size.height <= 0) {
        _startFrame = win.bounds;
    }
    UITouch *t = event.allTouches.anyObject;
    // Screen-space coordinates: the window is moved/resized while dragging,
    // so any window-relative coordinates would feed back on us.
    _touchStart = t ? [t locationInView:nil] : CGPointZero;
    HFLog(@"HFRES down host=%@ frame=%@", NSStringFromClass(win.class), NSStringFromCGRect(_startFrame));
    if (@available(iOS 13.0, *)) {
        _arcLayer.strokeColor = UIColor.systemBlueColor.CGColor;
    }
}

- (void)touchDrag:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    UIWindow *win = _hostWindow;
    if (!win) return;
    UITouch *t = event.allTouches.anyObject;
    if (!t) return;
    CGPoint p = [t locationInView:nil];
    CGFloat dx = p.x - _touchStart.x;
    CGFloat dy = p.y - _touchStart.y;
    // Dragging the bottom-left corner down (+dy) or left (-dx) grows the window.
    CGFloat newW = MAX(HFResizeMinWindowW, _startFrame.size.width - dx);
    CGFloat newH = MAX(HFResizeMinWindowH, _startFrame.size.height + dy);
    CGFloat newX = _startFrame.origin.x + (_startFrame.size.width - newW);
    win.frame = CGRectMake(newX, _startFrame.origin.y, newW, newH);
    [self layoutInHostBounds:win.bounds];
    HFLog(@"HFRES move frame=%.0f,%.0f %.0fx%.0f", newX, _startFrame.origin.y, newW, newH);
}

- (void)touchUp:(UIControl *)sender event:(UIEvent *)event {
    if (!_dragging) return;
    _dragging = NO;
    [self updateAppearance];
    UIWindow *win = _hostWindow;
    HFLog(@"HFRES end frame=%@", win ? NSStringFromCGRect(win.frame) : @"nil");
}

@end
