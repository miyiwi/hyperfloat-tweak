#import <UIKit/UIKit.h>

/// HyperOS-style resize grip drawn inside the floating card at its bottom-left
/// corner: a small quarter-round arc whose ends touch the card's left edge and
/// bottom edge (a "rounded corner" accent, like the Xiaomi bottom bar).
/// The control is a larger transparent hit area around the arc; dragging it
/// resizes the card, keeping the top-right corner fixed.
@interface HFResizeCorner : UIControl

/// Card view whose bounds are resized while dragging.
@property (nonatomic, weak) UIView *cardView;
- (instancetype)init;
/// `cardBounds` = cardView.bounds; the corner lives inside the card.
- (void)layoutForCardBounds:(CGRect)cardBounds;

@end
