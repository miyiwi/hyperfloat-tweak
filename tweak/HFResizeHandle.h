#import <UIKit/UIKit.h>

/// HyperOS-like corner handle for a floating card: a small quarter-round arc
/// fused into the bottom-left corner of the card. The control is a larger
/// transparent hit area around the arc. Dragging it resizes the card.
@interface HFResizeCorner : UIControl

/// The card view whose frame is changed while dragging.
@property (nonatomic, weak) UIView *targetView;
- (instancetype)initWithTargetView:(UIView *)target;
- (void)layoutInHostBounds:(CGRect)bounds;

@end
