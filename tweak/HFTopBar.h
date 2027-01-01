#import <UIKit/UIKit.h>

/// A short translucent black pill at the top-centre of the floating app card.
/// The view itself is a larger transparent hit area; the visible pill is a
/// subview sized to ~1/4 of the card width. Drag anywhere in the hit area to
/// move the card; tap to toggle the action menu.
@interface HFTopBar : UIView

@property (nonatomic, weak) id actionTarget;
/// The card view this bar is attached to (used as the move target).
@property (nonatomic, weak) UIView *hostView;

- (instancetype)initWithHostWindow:(UIWindow *)window;
- (void)layoutForWindowBounds:(CGRect)bounds;

@end
