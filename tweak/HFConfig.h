#import <UIKit/UIKit.h>

/// Shared geometry / appearance knobs for the floating-window chrome.
/// All values are in points unless noted.

/// --- top grabber bar (HyperOS-like) ---
extern const CGFloat HFBarHeight;          ///< visual height (default 5pt pill)
extern const CGFloat HFBarWidthFraction;   ///< fraction of the window width (0.25)
extern const CGFloat HFBarMinWidth;        ///< lower bound when window is tiny
extern const CGFloat HFBarTopInset;        ///< gap from window top
extern const CGFloat HFBarHitOutsetX;      ///< extra horizontal hit area each side
extern const CGFloat HFBarHitMinHeight;    ///< minimum hit height (vertical)
extern const CGFloat HFBarAlpha;           ///< black pill alpha (0.60)

/// --- resize corner (bottom-left) ---
extern const CGFloat HFResizeHandleSize;   ///< visual arc bounding box
extern const CGFloat HFResizeHitOutset;    ///< extra hit slop around the arc
extern const CGFloat HFResizeArcRadius;
extern const CGFloat HFResizeArcLineWidth;
extern const CGFloat HFResizeArcOutset;       ///< transparent padding around arc (hot zone)
extern const CGFloat HFResizeArcCornerInset;  ///< distance of the arc from the card edges
extern const CGFloat HFResizeMinWindowW;
extern const CGFloat HFResizeMinWindowH;

/// --- shadow ---
extern const CGFloat HFShadowOpacity;
extern const CGFloat HFShadowRadius;
extern CGFloat HFShadowOffsetY;

/// --- sidebar ---
extern const CGFloat HFSidebarWidth;
extern const CGFloat HFSidebarEdgeGap;     ///< gap between sidebar and screen edge
extern const CGFloat HFSidebarInsetTop;    ///< gap from top safe area (fraction of usable height)
extern const CGFloat HFSidebarAlpha;       ///< glass tint alpha (0.90 for dark)
extern const CGFloat HFSidebarCornerRadius;
extern const CGFloat HFAnimationDuration;
extern const CGFloat HFSpringDamping;

/// Class names in the host app that we observe / hook (kept as C strings so we
/// never need headers from the closed-source app).
extern NSString *const HFHomeControllerClass;
extern NSString *const HFHudControllerClass;
extern NSString *const HFGroupHudControllerClass;
extern NSString *const HFGroupWindowClass;
extern NSString *const HFAnimationWindowClass;
