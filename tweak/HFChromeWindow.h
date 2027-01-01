#import <UIKit/UIKit.h>

/// A transparent full-screen window that sits above the host's windows and
/// carries the floating controls (top bar, corner arc, menu). Only its own
/// controls receive touches; everything else falls through to lower windows.
@interface HFChromeWindow : UIWindow
@end
