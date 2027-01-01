#import <UIKit/UIKit.h>

/// A short translucent black pill at the top-centre of a floating window.
/// Drag it to move the window; tap it to toggle a small action menu.
@interface HFTopBar : UIView

- (instancetype)initWithHostWindow:(UIWindow *)window;
- (void)layoutForWindowBounds:(CGRect)bounds;
/// Controller to receive menu actions (HudViewController, captured at attach).
@property (nonatomic, weak) id actionTarget;

@end
