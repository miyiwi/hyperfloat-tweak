#import <UIKit/UIKit.h>

/// A short translucent black pill centred over the top of a floating card.
/// The view itself is a larger transparent hit area; the visible capsule is a
/// subview sized to ~1/4 of the card width. Coordinates are in the coordinate
/// space of its superview (`HFChromeWindow`).
@interface HFTopBar : UIView

@property (nonatomic, weak) id actionTarget;
/// The card view that is moved when this bar is dragged.
@property (nonatomic, weak) UIView *hostView;

- (instancetype)initWithHostWindow:(UIWindow *)window;
/// `cardRect` is the card's rectangle in this view's superview coordinates.
- (void)layoutForCardRect:(CGRect)cardRect;
/// Close the action menu if open.
- (void)dismissMenu;
@end
