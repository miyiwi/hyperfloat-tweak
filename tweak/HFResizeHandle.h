#import <UIKit/UIKit.h>

/// HyperOS-style corner handle: a thin quarter-round arc drawn *outside* the
/// card's bottom-left corner, with a comfortable transparent hot zone around
/// it. Drag it to resize the card; the bottom-left corner of the card stays
/// anchored while the top-right corner follows the finger.
///
/// The control lives in `HFChromeWindow` (an overlay above the host windows),
/// so `superview` coordinates are screen coordinates.
@interface HFResizeCorner : UIControl

/// The card view whose frame is resized while dragging.
@property (nonatomic, weak) UIView *targetView;
- (instancetype)initWithTargetView:(UIView *)target;
/// `cardRect` is the card's rectangle in the chrome window's coordinates.
- (void)layoutForCardRect:(CGRect)cardRect;
/// YES while the card is actually visible; the handle hides itself otherwise.
- (void)setCardVisible:(BOOL)visible;

@end
