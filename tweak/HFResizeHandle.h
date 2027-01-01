#import <UIKit/UIKit.h>

/// HyperOS-like quarter arc in the bottom-left corner of a floating window.
/// The visible arc is small; the control itself is a padded touch hot zone.
@interface HFResizeCorner : UIControl
@property (nonatomic, weak) UIWindow *hostWindow;
- (instancetype)initWithHostWindow:(UIWindow *)window;
- (void)layoutInHostBounds:(CGRect)bounds;

@end
