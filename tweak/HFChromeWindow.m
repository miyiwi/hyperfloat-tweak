#import "HFChromeWindow.h"

@implementation HFChromeWindow

/// Only real controls (bars/arc/menu) take touches; the empty overlay and the
/// window itself never do, so the hosted app keeps receiving all other input.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    // Plain window-level hit testing with a clear background; the window is not
    // opaque, so points outside any control return nil from UIKit's traversal
    // only if our root view says NO. We enforce it here explicitly.
    for (UIView *sub in [self.subviews reverseObjectEnumerator]) {
        if (sub.hidden || sub.alpha < 0.01 || !sub.userInteractionEnabled) continue;
        if (CGRectContainsPoint(sub.frame, point)) {
            UIView *hit = [sub hitTest:[self convertPoint:point toView:sub] withEvent:event];
            if (hit) return hit;
        }
    }
    return nil;
}

@end
