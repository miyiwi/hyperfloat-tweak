#import <UIKit/UIKit.h>

/// A short translucent black capsule inside the floating window, centred at
/// its top edge (about 1/4 of the card width). The view itself is a larger
/// transparent touch area around the visible capsule.
///   * drag  -> move the card
///   * tap   -> close / minimize / full screen menu
@interface HFTopBar : UIView

/// The card view this bar is attached to and moves while dragged.
@property (nonatomic, weak) UIView *cardView;
/// Controller receiving close:/minus: actions.
@property (nonatomic, weak) id actionTarget;

/// `cardBounds` = cardView.bounds (the bar lives inside cardView).
- (void)layoutForCardBounds:(CGRect)cardBounds;

@end
